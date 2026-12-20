package core

import (
	"path/filepath"
	"reflect"
	"testing"

	"go.yaml.in/yaml/v3"
)

func TestHandleGetProfileBaseExposesAntiLoopRulesAndProxyMetadata(t *testing.T) {
	profile := `mixed-port: 7000
proxies:
  - name: "JP [CF]"
    type: vless
    server: edge.cf.example.com
    port: 443
    uuid: 2a70e3a9-b4ce-4f20-908d-e99950a0a611
    tls: true
    network: xhttp
    servername: edge.cf.example.com
    xhttp-opts:
      path: /x
      host: edge.cf.example.com
  - name: "HK Direct"
    type: ss
    server: 192.0.2.67
    port: 8443
    cipher: aes-128-gcm
    password: secret
    id: node_hk
rules:
  - IP-CIDR,192.0.2.67/32,DIRECT,no-resolve
  - IP-CIDR6,2001:db8::1/128,DIRECT,no-resolve
  - GEOSITE,private,DIRECT
  - GEOIP,private,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - MATCH,DIRECT
`
	path := writeBaseProfile(t, profile)

	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	if base.Config.Proxy != nil || base.Config.Rule != nil || base.Config.SubRules != nil {
		t.Fatalf("bulk sections were not cleared from Config")
	}
	wantAntiLoop := []string{
		"IP-CIDR,192.0.2.67/32,DIRECT,no-resolve",
		"IP-CIDR6,2001:db8::1/128,DIRECT,no-resolve",
		"GEOSITE,private,DIRECT",
		"GEOIP,private,DIRECT,no-resolve",
	}
	if !reflect.DeepEqual(base.AntiLoopRules, wantAntiLoop) {
		t.Errorf("anti-loop-rules = %v, want %v", base.AntiLoopRules, wantAntiLoop)
	}
	wantMeta := []ProfileProxyMeta{
		{
			Name:       "JP [CF]",
			Type:       "vless",
			Network:    "xhttp",
			ServerName: "edge.cf.example.com",
		},
		{
			Name: "HK Direct",
			Type: "ss",
			ID:   "node_hk",
		},
	}
	if !reflect.DeepEqual(base.ProxyMeta, wantMeta) {
		t.Errorf("proxy-meta = %+v, want %+v", base.ProxyMeta, wantMeta)
	}
}

func TestLoadConfigWithBaseKeepsAntiLoopPrefixAheadAndMergesSubRulesAndCfOverrides(t *testing.T) {
	profile := `mixed-port: 7000
proxies:
  - name: "JP [CF]"
    type: vless
    server: edge.cf.example.com
    port: 443
    uuid: 2a70e3a9-b4ce-4f20-908d-e99950a0a611
    tls: true
    network: xhttp
    x-horizon-cf: {version: 1, plan: example/main, revision: 7, upload: true, download: true, split: false}
    servername: edge.cf.example.com
    xhttp-opts:
      path: /x
      host: edge.cf.example.com
  - name: "HK Direct"
    type: socks5
    server: 192.0.2.67
    port: 1080
proxy-groups:
  - {name: PROXY, type: select, proxies: ["JP [CF]", "HK Direct"]}
sub-rules:
  profile-sub:
    - "MATCH,PROXY"
rules:
  - IP-CIDR,192.0.2.67/32,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR6,fc00::/7,DIRECT,no-resolve
  - DOMAIN-SUFFIX,cn.example,DIRECT
  - MATCH,PROXY
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(t, base, []string{
		"IP-CIDR,192.0.2.67/32,DIRECT,no-resolve",
		"DOMAIN-SUFFIX,claude.ai,HK Direct",
		"NOT,((IN-NAME,my-plan-rule)),GLOBAL",
	}, map[string]any{
		"sub-rules": map[string]any{
			"my-plan-global-sub": []string{
				"IP-CIDR,192.0.2.67/32,DIRECT,no-resolve",
				"MATCH,PROXY",
			},
		},
		"listeners": []map[string]any{
			{
				"name":   "my-plan-global",
				"type":   "mixed",
				"port":   17891,
				"listen": "127.0.0.1",
				"rule":   "my-plan-global-sub",
				"udp":    true,
			},
		},
		cfProxyServerOverridesKey: []map[string]any{
			{"plan": "example/main", "revision": 7, "upload": "192.0.2.10", "download": "192.0.2.10"},
		},
	})
	configPath := filepath.Join(t.TempDir(), "config.yaml")

	cfg, err := loadConfigWithBase(&SetupBase{Path: path, Overlay: overlay}, configPath)
	if err != nil {
		t.Fatalf("loadConfigWithBase = %v", err)
	}

	gotRules := ruleStrings(cfg)
	wantRules := []string{
		"IPCIDR,192.0.2.67/32,DIRECT",
		"IPCIDR,192.168.0.0/16,DIRECT",
		"IPCIDR,fc00::/7,DIRECT",
		"DomainSuffix,claude.ai,HK Direct",
		"NOT,(!(InName,my-plan-rule)),GLOBAL",
		"DomainSuffix,cn.example,DIRECT",
		"Match,,PROXY",
	}
	if !reflect.DeepEqual(gotRules, wantRules) {
		t.Errorf("rules = %v, want %v", gotRules, wantRules)
	}
	if len(cfg.SubRules["profile-sub"]) != 1 || len(cfg.SubRules["my-plan-global-sub"]) != 2 {
		t.Errorf("merged sub-rules unexpected: %+v", cfg.SubRules)
	}

	raw, err := readRawConfig(configPath)
	if err != nil {
		t.Fatalf("readRawConfig = %v", err)
	}
	var foundCF map[string]any
	for _, proxy := range raw.Proxy {
		if proxy["name"] == "JP [CF]" {
			foundCF = proxy
			break
		}
	}
	if foundCF == nil {
		t.Fatal("JP [CF] proxy missing from written config")
	}
	if foundCF["server"] != "192.0.2.10" {
		t.Errorf("cf proxy server = %v, want 192.0.2.10", foundCF["server"])
	}
	if foundCF["servername"] != "edge.cf.example.com" {
		t.Errorf("cf proxy servername = %v, want edge.cf.example.com", foundCF["servername"])
	}
	if opts, _ := foundCF["xhttp-opts"].(map[string]any); opts["host"] != "edge.cf.example.com" {
		t.Errorf("cf proxy xhttp-opts.host = %v, want edge.cf.example.com", opts["host"])
	}
	if _, changed := foundCF["skip-cert-verify"]; changed {
		t.Fatal("override changed certificate verification settings")
	}
}

func TestHandleBuildProfilePreservesGeoSiteAndGeoIPPrivatePrefixOrder(t *testing.T) {
	withSpillHome(t, responseSpillThreshold)
	profile := `rules:
  - IP-CIDR,192.0.2.67/32,DIRECT,no-resolve
  - GEOSITE,private,DIRECT
  - GEOIP,private,DIRECT,no-resolve
  - GEOSITE,cn,DIRECT
  - MATCH,DIRECT
`
	path := writeBaseProfile(t, profile)
	base, err := handleGetProfileBase(PathParams{Path: path})
	if err != nil {
		t.Fatalf("handleGetProfileBase = %v", err)
	}
	overlay := overlayOf(t, base, []string{
		"GEOSITE,private,DIRECT",
		"DOMAIN-SUFFIX,openai.com,PROXY",
	}, nil)

	built, err := handleBuildProfile(&SetupBase{Path: path, Overlay: overlay})
	if err != nil {
		t.Fatalf("handleBuildProfile = %v", err)
	}
	raw, err := readRawConfig(built)
	if err != nil {
		t.Fatalf("readRawConfig = %v", err)
	}
	want := []string{
		"IP-CIDR,192.0.2.67/32,DIRECT,no-resolve",
		"GEOSITE,private,DIRECT",
		"GEOIP,private,DIRECT,no-resolve",
		"DOMAIN-SUFFIX,openai.com,PROXY",
		"GEOSITE,cn,DIRECT",
		"MATCH,DIRECT",
	}
	if !reflect.DeepEqual(raw.Rule, want) {
		t.Errorf("built rules = %v, want %v", raw.Rule, want)
	}
}

func TestCFOverrideDirectionMatrix(t *testing.T) {
	const up = "192.0.2.1"
	const down = "192.0.2.2"
	for _, tc := range []struct {
		name                    string
		upload, download, split bool
		wantUp, wantDown        string
	}{
		{"direct", false, false, false, "origin.example", ""},
		{"upload", true, false, true, up, "other.example"},
		{"download", false, true, true, "origin.example", down},
		{"shared", true, true, false, up, ""},
		{"independent", true, true, true, up, down},
		{"other-host", false, true, true, "other.example", down},
		{"stale", true, true, true, "origin.example", "other.example"},
		{"old", true, false, true, "origin.example", "other.example"},
		{"duplicate", true, false, true, "origin.example", "other.example"},
		{"missing-download", true, false, true, "origin.example", ""},
		{"incomplete", true, true, true, "origin.example", "other.example"},
		{"inherited-reality", false, true, true, "origin.example", "other.example"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			opts := map[string]any{"host": "up.example", "mode": "packet-up", "path": "/up"}
			meta := map[string]any{"version": 1, "plan": "node/main", "revision": 7, "upload": tc.upload, "download": tc.download, "split": tc.split}
			proxy := map[string]any{
				"name": "demo [CF]", "network": "xhttp", "type": "vless", "server": "origin.example", "port": 8443,
				"servername": "up.example", "tls": true, "xhttp-opts": opts, "x-horizon-cf": meta, "dialer-proxy": "via",
			}
			if tc.name == "other-host" {
				proxy["server"] = "other.example"
			}
			if tc.name == "old" {
				delete(proxy, "x-horizon-cf")
			}
			if tc.split {
				ds := map[string]any{"server": "other.example", "port": 443, "tls": true, "host": "down.example", "servername": "down.example", "path": "/down"}
				opts["download-settings"] = ds
				if !tc.upload && tc.name != "other-host" {
					proxy["reality-opts"] = map[string]any{"public-key": "example"}
					if tc.name != "inherited-reality" {
						ds["reality-opts"] = map[string]any{}
					}
				}
				if tc.name == "missing-download" {
					delete(ds, "server")
				}
			}
			proxies := []map[string]any{proxy}
			if tc.name == "duplicate" {
				proxies = append(proxies, map[string]any{"name": "demo [CF]", "server": "untouched.example"})
			}
			base, err := yaml.Marshal(map[string]any{"proxies": proxies})
			if err != nil {
				t.Fatal(err)
			}
			choice := map[string]any{"plan": "node/main", "revision": 7}
			if tc.upload || !tc.download {
				choice["upload"] = up
			}
			if tc.download && tc.name != "incomplete" {
				choice["download"] = down
				if !tc.split {
					choice["download"] = up
				}
			}
			if tc.name == "stale" {
				choice["revision"] = 6
			}
			overlay, err := yaml.Marshal(map[string]any{cfProxyServerOverridesKey: []any{choice}})
			if err != nil {
				t.Fatal(err)
			}
			merged, err := mergeProfileBase(&SetupBase{Path: writeBaseProfile(t, string(base)), Overlay: string(overlay)})
			if err != nil {
				t.Fatal(err)
			}
			var got struct{ Proxies []map[string]any }
			if err := merged.Decode(&got); err != nil {
				t.Fatal(err)
			}
			proxy["server"] = tc.wantUp
			if tc.wantDown != "" {
				opts["download-settings"].(map[string]any)["server"] = tc.wantDown
			}
			if !reflect.DeepEqual(got.Proxies, proxies) {
				t.Fatalf("wrong address or unrelated field changed: %#v", got.Proxies)
			}
		})
	}
}
