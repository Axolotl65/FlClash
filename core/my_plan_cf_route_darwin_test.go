package core

import (
	"context"
	"net"
	"net/netip"
	"os"
	"strconv"
	"syscall"
	"testing"
	"time"

	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/log"
	"golang.org/x/sys/unix"
)

func TestCfScopedPhysicalNetwork(t *testing.T) {
	path, err := parseCfPhysicalPath("Network interfaces: utun1 en7 en0", "Device: en0\nDevice: en7", `DNS configuration (for scoped queries)
resolver #1
  nameserver[0] : 198.18.0.2
  nameserver[1] : 192.0.2.53
  if_index : 9 (en7)
resolver #2
  nameserver[0] : 192.0.2.54
  if_index : 8 (en0)`)
	if err != nil || path.name != "en7" || len(path.dns) != 1 || path.dns[0] != "192.0.2.53" {
		t.Fatalf("wrong scoped path: %+v, %v", path, err)
	}
	if _, err := parseCfPhysicalPath("Network interfaces: utun1", "Device: en0", ""); err == nil {
		t.Fatal("accepted tunnel as physical")
	}
	if cfPublicIP(netip.MustParseAddr("::ffff:198.19.255.254")) {
		t.Fatal("accepted a synthetic address")
	}
}

func TestCfProbeRayColoAndPath(t *testing.T) {
	if got := parseCfRayColo("8f9a1b2c3d4e5f6a-HKG"); got != "HKG" {
		t.Fatalf("parseCfRayColo = %q, want HKG", got)
	}
	if got := parseCfRayColo("8f9a1b2c3d4e5f6a-nrt"); got != "NRT" {
		t.Fatalf("parseCfRayColo lowercase = %q, want NRT", got)
	}
	if got := parseCfRayColo("invalid-123"); got != "" {
		t.Fatalf("parseCfRayColo invalid = %q, want empty", got)
	}
	if p, q := buildCfProbePath("", 0); p != "/cdn-cgi/trace" || q != "" {
		t.Fatalf("trace path = (%q, %q)", p, q)
	}
	if p, q := buildCfProbePath("", 524288); p != "/__down" || q != "bytes=524288" {
		t.Fatalf("default download path = (%q, %q)", p, q)
	}
	if p, q := buildCfProbePath("files/test.bin?v=1", 524288); p != "/files/test.bin" || q != "v=1" {
		t.Fatalf("custom download path = (%q, %q)", p, q)
	}
}

// Opt in with the path to a locally cached subscription. Never log its nodes,
// host names, addresses, credentials, file name or raw transport errors.
func TestCfPhysicalRouteLive(t *testing.T) {
	sub := os.Getenv("FLCLASH_CF_PROFILE")
	if sub == "" {
		t.Skip("set FLCLASH_CF_PROFILE for an authorized live test")
	}
	log.SetLevel(log.SILENT)
	raw, err := readRawConfig(sub)
	if err != nil {
		t.Fatal("subscription could not be read")
	}
	var selected map[string]any
	for _, m := range raw.Proxy {
		if len(cfEndpoints(m)) > 0 && (os.Getenv("FLCLASH_CF_NODE") == "" || os.Getenv("FLCLASH_CF_NODE") == m["name"]) {
			selected = m
			break
		}
	}
	if selected == nil {
		t.Fatal("no matching managed CF proxy")
	}
	// Isolate the selected adapter from unrelated subscription providers,
	// scripts, rules, listeners and proxy groups.
	minimal := config.DefaultRawConfig()
	minimal.Proxy = []map[string]any{selected}
	cfg, err := parseCfConfig(minimal)
	if err != nil {
		t.Fatal("could not load selected managed adapter")
	}
	name := selected["name"].(string)
	proxy := cfg.Proxies[name]
	defer proxy.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	path, err := cfPhysicalPath(ctx)
	if err != nil {
		t.Fatal("physical interface unavailable")
	}
	iface, err := net.InterfaceByName(path.name)
	if err != nil {
		t.Fatal("physical interface disappeared")
	}
	for i, target := range cfEndpoints(selected) {
		if !target.cf {
			continue
		}
		conn, err := cfPhysicalDial(ctx, "tcp", target.address)
		if err != nil {
			t.Fatal("bound edge TCP failed")
		}
		rawConn, err := conn.(syscall.Conn).SyscallConn()
		if err != nil {
			conn.Close()
			t.Fatal("could not inspect transport socket")
		}
		idx := 0
		var readErr error
		err = rawConn.Control(func(fd uintptr) {
			v4 := conn.RemoteAddr().(*net.TCPAddr).IP.To4() != nil
			if v4 {
				idx, readErr = unix.GetsockoptInt(int(fd), unix.IPPROTO_IP, unix.IP_BOUND_IF)
			} else {
				idx, readErr = unix.GetsockoptInt(int(fd), unix.IPPROTO_IPV6, unix.IPV6_BOUND_IF)
			}
		})
		ip := conn.RemoteAddr().(*net.TCPAddr).AddrPort().Addr().Unmap().String()
		conn.Close()
		if err != nil || readErr != nil || idx != iface.Index {
			t.Fatal("physical socket binding not confirmed")
		}
		_, port, _ := net.SplitHostPort(target.address)
		portNum, _ := strconv.Atoi(port)
		opts := selected["xhttp-opts"].(map[string]any)
		targetMap := selected
		if i == 1 {
			targetMap = opts["download-settings"].(map[string]any)
			opts = targetMap
		}
		m, err := handleCfProbe(cfProbeParams{IP: ip, SNI: cfText(targetMap, "servername"), Host: cfText(opts, "host"), Port: portNum, Timeout: 5000})
		if err != nil {
			t.Errorf("business edge GET failed (%T)", err)
		} else {
			t.Logf("physical=%s edge_tcp_ms=%d edge_https_ms=%d", path.name, m.TCP, m.HTTPS)
		}
		if os.Getenv("FLCLASH_CF_BANDWIDTH") == "1" {
			m, err := handleCfProbe(cfProbeParams{IP: ip, SNI: "speed.cloudflare.com", Host: "speed.cloudflare.com", Port: 443, Timeout: 5000, Bytes: 1 << 20})
			if err != nil {
				t.Errorf("bandwidth check failed (%T)", err)
			} else {
				t.Logf("bandwidth_bytes=%d transfer_ms=%d", m.Bytes, m.Transfer)
			}
		}
	}
	target := os.Getenv("FLCLASH_CF_TEST_URL")
	if target == "" {
		target = defaultTestURL
	}
	elapsed, err := cfRouteQuality(proxy, target, 12000)
	if err != nil {
		t.Fatalf("full HTTPS route failed (%T)", err)
	}
	t.Logf("physical=%s full_https_ms=%d", path.name, elapsed.Milliseconds())
}
