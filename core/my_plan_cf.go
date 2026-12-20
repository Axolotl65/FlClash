package core

import (
	"net/netip"
	"strings"

	"go.yaml.in/yaml/v3"
)

type cfAddresses struct {
	Plan     string
	Revision *int
	Upload   string
	Download string
}

func (a cfAddresses) valid() bool {
	if a.Plan == "" || a.Revision == nil || *a.Revision <= 0 || (a.Upload == "" && a.Download == "") {
		return false
	}
	for _, value := range []string{a.Upload, a.Download} {
		if value == "" {
			continue
		}
		ip, err := netip.ParseAddr(value)
		if err != nil || !ip.IsGlobalUnicast() || ip.IsPrivate() {
			return false
		}
	}
	return true
}

func cfText(m map[string]any, key string) string {
	s, _ := m[key].(string)
	return strings.TrimSpace(s)
}

func cfTLSEndpoint(endpoint map[string]any, host string, inheritedReality any) bool {
	port, _ := endpoint["port"].(int)
	if port < 1 || port > 65535 || endpoint["tls"] != true || host == "" || cfText(endpoint, "servername") == "" {
		return false
	}
	reality := endpoint["reality-opts"]
	if reality == nil {
		reality = inheritedReality
	}
	// An explicit empty map clears the upload's REALITY on this transport.
	opts, ok := reality.(map[string]any)
	return reality == nil || (ok && len(opts) == 0)
}

func applyProxyServerOverrides(proxiesNode, overridesNode *yaml.Node) {
	proxies := resolveAlias(proxiesNode)
	if proxies == nil || proxies.Kind != yaml.SequenceNode || overridesNode.Kind != yaml.SequenceNode {
		return
	}
	var requested []cfAddresses
	if err := overridesNode.Decode(&requested); err != nil {
		return
	}
	choices := make(map[string]cfAddresses)
	for _, choice := range requested {
		if choice.valid() {
			choices[choice.Plan] = choice
		}
	}
	if len(choices) == 0 {
		return
	}
	names := make(map[string]int)
	for _, item := range proxies.Content {
		proxy := resolveAlias(item)
		if name := resolveAlias(mappingValue(proxy, "name")); name != nil {
			names[name.Value]++
		}
	}
	for _, item := range proxies.Content {
		proxy := resolveAlias(item)
		if mappingValue(proxy, "x-horizon-cf") == nil {
			continue
		}
		var raw map[string]any
		if err := proxy.Decode(&raw); err != nil || raw["type"] != "vless" || raw["network"] != "xhttp" ||
			cfText(raw, "name") == "" || names[raw["name"].(string)] != 1 || cfText(raw, "server") == "" {
			continue
		}
		meta, _ := raw["x-horizon-cf"].(map[string]any)
		plan, _ := meta["plan"].(string)
		choice, ok := choices[plan]
		if !ok || meta["version"] != 1 || meta["revision"] != *choice.Revision ||
			meta["upload"] != (choice.Upload != "") || meta["download"] != (choice.Download != "") {
			continue
		}
		opts, _ := raw["xhttp-opts"].(map[string]any)
		dl, split := opts["download-settings"]
		if meta["split"] != split || (!split && choice.Upload != choice.Download) {
			continue
		}
		if choice.Upload != "" && !cfTLSEndpoint(raw, cfText(opts, "host"), nil) {
			continue
		}
		if split {
			download, _ := dl.(map[string]any)
			if cfText(download, "server") == "" || (opts["mode"] != "packet-up" && opts["mode"] != "stream-up") ||
				(choice.Download != "" && !cfTLSEndpoint(download, cfText(download, "host"), raw["reality-opts"])) {
				continue
			}
			if choice.Download != "" {
				// Replace the nested maps instead of mutating shared YAML aliases.
				download["server"] = choice.Download
				var updated yaml.Node
				if err := updated.Encode(opts); err != nil {
					continue
				}
				setMappingValue(proxy, "xhttp-opts", &updated)
			}
		}
		if choice.Upload != "" {
			setMappingValue(proxy, "server", &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: choice.Upload})
		}
	}
}
