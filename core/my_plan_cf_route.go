package core

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"runtime"
	"strconv"
	"strings"
	"time"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/component/dialer"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

type cfEndpoint struct {
	address string
	cf      bool
	quic    bool
}

// Keep the subscription's direction contract even when the two transports
// share an adapter. An unrelated direct transport retains its ordinary dialer.
func cfEndpoints(m map[string]any) []cfEndpoint {
	// The preceding hop owns the network path of a chained outbound.
	if cfText(m, "dialer-proxy") != "" {
		return nil
	}
	meta, _ := m["x-horizon-cf"].(map[string]any)
	opts, _ := m["xhttp-opts"].(map[string]any)
	up, uok := meta["upload"].(bool)
	down, dok := meta["download"].(bool)
	split, sok := meta["split"].(bool)
	dl, hasDownload := opts["download-settings"].(map[string]any)
	revision, _ := meta["revision"].(int)
	if m["type"] != "vless" || m["network"] != "xhttp" || meta["version"] != 1 || cfText(meta, "plan") == "" || revision <= 0 || !uok || !dok || !sok || !up && !down || split != hasDownload || !split && up != down {
		return nil
	}
	if up && !cfTLSEndpoint(m, cfText(opts, "host"), nil) || split && down && !cfTLSEndpoint(dl, cfText(dl, "host"), m["reality-opts"]) {
		return nil
	}
	endpoint := func(m map[string]any, cf bool, fallback map[string]any) cfEndpoint {
		port, _ := m["port"].(int)
		alpn, ok := m["alpn"]
		if !ok {
			alpn = fallback["alpn"]
		}
		protocols, _ := alpn.([]any)
		return cfEndpoint{address: net.JoinHostPort(cfText(m, "server"), strconv.Itoa(port)), cf: cf, quic: len(protocols) == 1 && protocols[0] == "h3"}
	}
	targets := []cfEndpoint{endpoint(m, up, nil)}
	if split {
		targets = append(targets, endpoint(dl, down, m))
	}
	return targets
}

func parseCfConfig(raw *config.RawConfig) (*config.Config, error) {
	cfg, err := config.ParseRawConfig(raw)
	if err != nil || runtime.GOOS != "darwin" {
		return cfg, err
	}
	for _, m := range raw.Proxy {
		targets := cfEndpoints(m)
		if len(targets) == 0 {
			continue
		}
		name, _ := m["name"].(string)
		original, ok := cfg.Proxies[name].(*adapter.Proxy)
		if !ok {
			return nil, errors.New("managed CF adapter unavailable")
		}
		replacement, err := cfMacProxy(m, targets, original)
		if err != nil {
			return nil, err
		}
		// Groups and the built-in provider already reference this proxy.
		_ = original.Close()
		original.ProxyAdapter = replacement.Adapter()
	}
	return cfg, nil
}

func cfMacProxy(m map[string]any, targets []cfEndpoint, original C.Proxy) (C.Proxy, error) {
	base, ok := original.Adapter().(outbound.ProxyAdapter)
	if !ok {
		return nil, errors.New("managed CF adapter lacks dial options")
	}
	return adapter.ParseProxy(m, adapter.WithTunnelForAPI(tunnel.Tunnel), adapter.WithDialerForAPI(cfMacDialer{targets: targets, ordinary: dialer.NewDialer(base.DialOptions()...)}))
}

var cfBenchmark = netip.MustParsePrefix("198.18.0.0/15")

func cfPublicIP(ip netip.Addr) bool {
	ip = ip.Unmap()
	return ip.IsGlobalUnicast() && !ip.IsPrivate() && !cfBenchmark.Contains(ip)
}

type cfMacDialer struct {
	targets  []cfEndpoint
	ordinary C.Dialer
}

func (d cfMacDialer) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	for _, e := range d.targets {
		if e.cf && e.address == address {
			return cfPhysicalDial(ctx, network, address)
		}
	}
	return d.ordinary.DialContext(ctx, network, address)
}

func (d cfMacDialer) ListenPacket(ctx context.Context, network, address string, remote netip.AddrPort) (net.PacketConn, error) {
	// Mihomo's QUIC path resolves before calling ListenPacket. Confirm the
	// result against scoped DNS before binding a UDP socket for a CF leg.
	verifyCF := false
	for _, e := range d.targets {
		if e.cf && e.quic {
			verifyCF = true
			break
		}
	}
	if !verifyCF {
		return d.ordinary.ListenPacket(ctx, network, address, remote)
	}
	path, err := cfPhysicalPath(ctx)
	if err != nil {
		return nil, err
	}
	for _, e := range d.targets {
		host, port, _ := net.SplitHostPort(e.address)
		if !e.cf || !e.quic || port != strconv.Itoa(int(remote.Port())) {
			continue
		}
		ips, err := path.lookup(ctx, host)
		if err != nil {
			return nil, err
		}
		for _, ip := range ips {
			if ip.Unmap() == remote.Addr().Unmap() && cfPublicIP(ip) {
				family := "udp6"
				if ip.Unmap().Is4() {
					family = "udp4"
				}
				return dialer.ListenPacket(ctx, family, address, remote, dialer.WithInterface(path.name))
			}
		}
	}
	for _, e := range d.targets {
		if !e.cf && e.address == remote.String() {
			return d.ordinary.ListenPacket(ctx, network, address, remote)
		}
	}
	return nil, errors.New("no verified physical route for QUIC address")
}

func cfPhysicalDial(ctx context.Context, network, address string) (net.Conn, error) {
	path, err := cfPhysicalPath(ctx)
	if err != nil {
		return nil, err
	}
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return nil, err
	}
	ips, err := path.lookup(ctx, host)
	if err != nil {
		return nil, err
	}
	err = errors.New("no public address on physical interface")
	for _, ip := range ips {
		if !cfPublicIP(ip) {
			continue
		}
		var conn net.Conn
		conn, err = dialer.DialContext(ctx, network, net.JoinHostPort(ip.String(), port), dialer.WithInterface(path.name))
		if err == nil {
			return conn, nil
		}
	}
	return nil, err
}

type cfNetworkPath struct {
	name string
	dns  []string
}

func (p cfNetworkPath) lookup(ctx context.Context, host string) ([]netip.Addr, error) {
	if ip, err := netip.ParseAddr(host); err == nil {
		return []netip.Addr{ip}, nil
	}
	var err error = errors.New("no DNS resolver for physical interface")
	for _, server := range p.dns {
		r := net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
			return dialer.DialContext(ctx, network, net.JoinHostPort(server, "53"), dialer.WithInterface(p.name))
		}}
		var ips []netip.Addr
		ips, err = r.LookupNetIP(ctx, "ip", strings.TrimSuffix(host, ".")+".")
		if err == nil {
			return ips, nil
		}
	}
	return nil, err
}

type cfProbeParams struct {
	IP, SNI, Host, Path  string
	Port, Timeout, Bytes int
}
type cfProbeMetrics struct {
	TCP      int64  `json:"tcp"`
	HTTPS    int64  `json:"https"`
	Bytes    int64  `json:"bytes"`
	Transfer int64  `json:"transfer"`
	Colo     string `json:"colo,omitempty"`
}

func parseCfRayColo(cfRay string) string {
	idx := strings.LastIndexByte(strings.TrimSpace(cfRay), '-')
	if idx < 0 || idx+1 >= len(cfRay) {
		return ""
	}
	colo := strings.ToUpper(strings.TrimSpace(cfRay[idx+1:]))
	if len(colo) < 3 || len(colo) > 5 {
		return ""
	}
	for i := 0; i < len(colo); i++ {
		if colo[i] < 'A' || colo[i] > 'Z' {
			return ""
		}
	}
	return colo
}

func buildCfProbePath(rawPath string, bytes int) (string, string) {
	if bytes <= 0 {
		return "/cdn-cgi/trace", ""
	}
	trimmed := strings.TrimSpace(rawPath)
	if trimmed == "" {
		return "/__down", fmt.Sprintf("bytes=%d", bytes)
	}
	if !strings.HasPrefix(trimmed, "/") {
		trimmed = "/" + trimmed
	}
	if pathPart, rawQuery, found := strings.Cut(trimmed, "?"); found {
		return pathPart, rawQuery
	}
	return trimmed, ""
}

func handleCfProbe(p cfProbeParams) (cfProbeMetrics, error) {
	var result cfProbeMetrics
	ip, err := netip.ParseAddr(p.IP)
	if err != nil || !cfPublicIP(ip) || p.Port < 1 || p.Port > 65535 || p.Bytes < 0 || p.Bytes > 1<<20 || runtime.GOOS != "darwin" {
		return result, errors.New("invalid physical probe")
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeoutFromMillis(int64(p.Timeout), 5*time.Second))
	defer cancel()
	start := time.Now()
	conn, err := cfPhysicalDial(ctx, "tcp", net.JoinHostPort(ip.String(), strconv.Itoa(p.Port)))
	if err != nil {
		return result, err
	}
	defer conn.Close()
	result.TCP = time.Since(start).Milliseconds()
	transport := http.Transport{DisableKeepAlives: true, DisableCompression: true, TLSClientConfig: &tls.Config{ServerName: p.SNI},
		DialContext: func(context.Context, string, string) (net.Conn, error) { return conn, nil }}
	defer transport.CloseIdleConnections()
	probePath, probeQuery := buildCfProbePath(p.Path, p.Bytes)
	u := url.URL{Scheme: "https", Host: net.JoinHostPort(p.SNI, strconv.Itoa(p.Port)), Path: probePath, RawQuery: probeQuery}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.String(), nil)
	if err != nil {
		return result, err
	}
	req.Host = p.Host
	if p.Bytes > 0 {
		req.Header.Set("Range", fmt.Sprintf("bytes=0-%d", p.Bytes-1))
	}
	res, err := transport.RoundTrip(req)
	if err != nil {
		return result, err
	}
	defer res.Body.Close()
	result.HTTPS = time.Since(start).Milliseconds()
	result.Colo = parseCfRayColo(res.Header.Get("CF-Ray"))
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return result, fmt.Errorf("HTTP %d", res.StatusCode)
	}
	if p.Bytes > 0 {
		bodyStart := time.Now()
		result.Bytes, err = io.Copy(io.Discard, io.LimitReader(res.Body, int64(p.Bytes)))
		result.Transfer = max(1, time.Since(bodyStart).Milliseconds())
		if result.Bytes == 0 || err != nil {
			return result, errors.New("incomplete bandwidth probe")
		}
	}
	return result, nil
}

type cfCandidateParams struct {
	Name, Plan            string
	Revision              int
	Upload, Download, URL string
	Timeout               int
}

type cfCandidateCheck struct {
	Accepted        bool `json:"accepted"`
	PreviousHealthy bool `json:"previousHealthy"`
}

func handleCfCandidate(p cfCandidateParams) (cfCandidateCheck, error) {
	definition, err := handleGetProxyDefinition(NameParams{Name: p.Name})
	if err != nil {
		return cfCandidateCheck{}, err
	}
	meta, _ := definition["x-horizon-cf"].(map[string]any)
	targets := cfEndpoints(definition)
	choice := cfAddresses{p.Plan, &p.Revision, p.Upload, p.Download}
	if len(targets) == 0 || !choice.valid() || meta["plan"] != p.Plan || meta["revision"] != p.Revision || meta["upload"] != (p.Upload != "") || meta["download"] != (p.Download != "") || len(targets) == 1 && p.Upload != p.Download {
		return cfCandidateCheck{}, errors.New("candidate does not match running plan")
	}
	if p.Upload != "" {
		definition["server"] = p.Upload
	}
	if len(targets) == 2 && p.Download != "" {
		definition["xhttp-opts"].(map[string]any)["download-settings"].(map[string]any)["server"] = p.Download
	}
	current := lookupProxy(p.Name)
	if current == nil {
		return cfCandidateCheck{}, errors.New("running proxy unavailable")
	}
	var proxy C.Proxy
	if runtime.GOOS == "darwin" {
		proxy, err = cfMacProxy(definition, cfEndpoints(definition), current)
	} else {
		proxy, err = adapter.ParseProxy(definition, adapter.WithTunnelForAPI(tunnel.Tunnel))
	}
	if err != nil {
		return cfCandidateCheck{}, err
	}
	defer proxy.Close()
	// Both routes receive a fresh HTTPS request under the same conditions.
	type measurement struct {
		delay time.Duration
		err   error
	}
	baseline := make(chan measurement, 1)
	go func() {
		elapsed, err := cfRouteQuality(current, p.URL, int64(p.Timeout))
		baseline <- measurement{elapsed, err}
	}()
	candidate, candidateErr := cfRouteQuality(proxy, p.URL, int64(p.Timeout))
	original := <-baseline
	return cfCandidateCheck{Accepted: candidateErr == nil && (original.err != nil || original.delay-candidate >= max(50*time.Millisecond, original.delay/5)), PreviousHealthy: original.err == nil}, nil
}

func cfRouteQuality(proxy C.Proxy, target string, timeout int64) (time.Duration, error) {
	u, err := url.Parse(target)
	if err != nil || u.Scheme != "https" || u.Host == "" {
		return 0, errors.New("HTTPS verification target required")
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeoutFromMillis(timeout, defaultDelayTestTimeout))
	defer cancel()
	transport := http.Transport{DialContext: func(_ context.Context, network, address string) (net.Conn, error) {
		metadata, err := probeMetadata(address)
		if err != nil {
			return nil, err
		}
		return proxy.DialContext(ctx, metadata)
	}, DisableKeepAlives: true}
	defer transport.CloseIdleConnections()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return 0, err
	}
	start := time.Now()
	resp, err := transport.RoundTrip(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return 0, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	_, err = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	return time.Since(start), err
}
