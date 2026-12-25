package core

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"math/rand/v2"
	"net"
	"net/http"
	"net/http/httptrace"
	"net/netip"
	"net/url"
	"runtime"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/metacubex/mihomo/component/dialer"
	"github.com/metacubex/quic-go"
	mtls "github.com/metacubex/tls"
)

var cfOfficialIPv4CIDRs = []string{
	"173.245.48.0/20",
	"103.21.244.0/22",
	"103.22.200.0/22",
	"103.31.4.0/22",
	"141.101.64.0/18",
	"108.162.192.0/18",
	"190.93.240.0/20",
	"188.114.96.0/20",
	"197.234.240.0/22",
	"198.41.128.0/17",
	"162.158.0.0/15",
	"104.16.0.0/12",
	"172.64.0.0/17",
	"172.64.128.0/18",
	"172.64.192.0/19",
	"172.64.224.0/22",
	"172.64.229.0/24",
	"172.64.230.0/23",
	"172.64.232.0/21",
	"172.64.240.0/21",
	"172.64.248.0/21",
	"172.65.0.0/16",
	"172.66.0.0/16",
	"172.67.0.0/16",
	"131.0.72.0/22",
}

var cfOfficialIPv6CIDRs = []string{
	"2606:4700::/32",
	"2803:f800::/32",
	"2405:b500::/32",
	"2405:8100::/32",
	"2a06:98c0::/29",
	"2c0f:f248::/32",
	"2400:cb00::/32",
}

var (
	cfRegionHK = map[string]struct{}{"HKG": {}}
	cfRegionJP = map[string]struct{}{"NRT": {}, "KIX": {}, "FUK": {}, "OKA": {}}
	cfRegionSG = map[string]struct{}{"SIN": {}}
	cfRegionUS = map[string]struct{}{
		"LAX": {}, "SJC": {}, "SEA": {}, "SFO": {}, "PDX": {}, "ORD": {},
		"DFW": {}, "IAD": {}, "EWR": {}, "MIA": {}, "ATL": {}, "DEN": {},
		"PHX": {}, "LAS": {}, "BOS": {}, "IAH": {}, "MSP": {}, "DTW": {},
		"SLC": {}, "SAN": {}, "SMF": {}, "AUS": {}, "RDU": {}, "CLT": {},
		"MCI": {}, "TPA": {}, "MCO": {}, "BNA": {}, "STL": {}, "PIT": {},
		"CMH": {}, "IND": {}, "CLE": {}, "BUF": {}, "HNL": {},
	}
)

func cfSweepRegionForColo(colo string) string {
	code := strings.ToUpper(strings.TrimSpace(colo))
	if code == "" {
		return ""
	}
	if _, ok := cfRegionHK[code]; ok {
		return "HK"
	}
	if _, ok := cfRegionJP[code]; ok {
		return "JP"
	}
	if _, ok := cfRegionSG[code]; ok {
		return "SG"
	}
	if _, ok := cfRegionUS[code]; ok {
		return "US"
	}
	return "OTHER"
}

type cfSweepParams struct {
	IPv6             bool     `json:"ipv6"`
	Concurrency      int      `json:"concurrency"`
	MaxSubnets       int      `json:"maxSubnets"`
	SingleIP         string   `json:"singleIp,omitempty"`
	SNI              string   `json:"sni"`
	Host             string   `json:"host"`
	Port             int      `json:"port"`
	PreferredCnames  []string `json:"preferredCnames"`
	CustomCidrs      []string `json:"customCidrs"`
	PreferredRegions []string `json:"preferredRegions"`
	ExcludeIPs       []string `json:"excludeIps"`
	EnableDownload   bool     `json:"enableDownload"`
	EnableH3Probe    *bool    `json:"enableH3Probe,omitempty"`
	DownloadHost     string   `json:"downloadHost"`
	DownloadPath     string   `json:"downloadPath"`
	DownloadMaxBytes int      `json:"downloadMaxBytes"`
	MinMbps          float64  `json:"minMbps"`
	TargetPerRegion  int      `json:"targetPerRegion"`
	EarlyExitOnCname bool     `json:"earlyExitOnCname"`
}

type cfSweepEntry struct {
	IP             string  `json:"ip"`
	CIDR           string  `json:"cidr"`
	Colo           string  `json:"colo,omitempty"`
	Region         string  `json:"region,omitempty"`
	TCPMs          int64   `json:"tcpMs"`
	TLSMs          int64   `json:"tlsMs,omitempty"`
	TTFBMs         int64   `json:"ttfbMs,omitempty"`
	TTFBP95Ms      int64   `json:"ttfbP95Ms,omitempty"`
	JitterMs       int64   `json:"jitterMs,omitempty"`
	HTTPSMs        int64   `json:"httpsMs"`
	LossRate       float64 `json:"lossRate"`
	ProbeCount     int     `json:"probeCount"`
	SuccessCount   int     `json:"successCount"`
	H3OK           bool    `json:"h3Ok,omitempty"`
	H3Ms           int64   `json:"h3Ms,omitempty"`
	DownloadMbps   float64 `json:"downloadMbps,omitempty"`
	DownloadBytes  int64   `json:"downloadBytes,omitempty"`
	DownloadStatus string  `json:"downloadStatus,omitempty"`
}

type cfSweepResult struct {
	UsedCidrSweep  bool           `json:"usedCidrSweep"`
	ScannedSubnets int            `json:"scannedSubnets"`
	AliveTCP       int            `json:"aliveTcp"`
	ElapsedMs      int64          `json:"elapsedMs"`
	RegionCounts   map[string]int `json:"regionCounts"`
	Results        []cfSweepEntry `json:"results"`
}

type cfSweepCandidate struct {
	IP   string
	CIDR string
}

// cfSweepDialer binds once per sweep to the active physical interface on macOS,
// eliminating per-dial mutex contention and repeated external scutil/networksetup forks.
type cfSweepDialer struct {
	ifaceName string
	path      *cfNetworkPath
}

func newCfSweepDialer(ctx context.Context) *cfSweepDialer {
	d := &cfSweepDialer{}
	if runtime.GOOS == "darwin" {
		if path, err := cfPhysicalPath(ctx); err == nil {
			d.ifaceName = path.name
			d.path = &path
		}
	}
	return d
}

func (d *cfSweepDialer) dialTCP(ctx context.Context, addr string) (net.Conn, error) {
	if d != nil && d.ifaceName != "" {
		return dialer.DialContext(ctx, "tcp", addr, dialer.WithInterface(d.ifaceName))
	}
	if runtime.GOOS == "darwin" {
		return cfPhysicalDial(ctx, "tcp", addr)
	}
	return (&net.Dialer{}).DialContext(ctx, "tcp", addr)
}

func (d *cfSweepDialer) listenPacket(ctx context.Context, ip netip.Addr, port int) (net.PacketConn, error) {
	family := "udp4"
	if ip.Unmap().Is6() {
		family = "udp6"
	}
	remote := netip.AddrPortFrom(ip.Unmap(), uint16(port))
	if d != nil && d.ifaceName != "" {
		return dialer.ListenPacket(ctx, family, "", remote, dialer.WithInterface(d.ifaceName))
	}
	return dialer.ListenPacket(ctx, family, "", remote)
}

func sampleCfSubnets(ipv6 bool, customCidrs []string, maxSubnets int, exclude map[string]struct{}) []cfSweepCandidate {
	cidrs := cfOfficialIPv4CIDRs
	if ipv6 {
		cidrs = cfOfficialIPv6CIDRs
	}
	allCidrs := make([]string, 0, len(cidrs)+len(customCidrs))
	allCidrs = append(allCidrs, cidrs...)
	allCidrs = append(allCidrs, customCidrs...)

	seen := make(map[string]struct{}, 512)
	out := make([]cfSweepCandidate, 0, 512)

	for _, raw := range allCidrs {
		trimmed := strings.TrimSpace(raw)
		if trimmed == "" {
			continue
		}
		if !strings.Contains(trimmed, "/") {
			if addr, err := netip.ParseAddr(trimmed); err == nil && addr.Is6() == ipv6 && cfPublicIP(addr) {
				ipStr := addr.Unmap().String()
				if _, skip := exclude[ipStr]; !skip {
					if _, dup := seen[ipStr]; !dup {
						seen[ipStr] = struct{}{}
						out = append(out, cfSweepCandidate{IP: ipStr, CIDR: trimmed})
					}
				}
			}
			continue
		}
		prefix, err := netip.ParsePrefix(trimmed)
		if err != nil {
			continue
		}
		prefix = prefix.Masked()
		if prefix.Addr().Is6() != ipv6 {
			continue
		}
		if !ipv6 {
			bits := prefix.Bits()
			b := prefix.Addr().As4()
			base := uint32(b[0])<<24 | uint32(b[1])<<16 | uint32(b[2])<<8 | uint32(b[3])
			hostBits := 32 - bits
			if hostBits <= 8 {
				size := uint32(1) << hostBits
				offset := uint32(1)
				if size > 2 {
					offset = 1 + rand.Uint32N(size-2)
				}
				ipVal := base + offset
				addr := netip.AddrFrom4([4]byte{byte(ipVal >> 24), byte(ipVal >> 16), byte(ipVal >> 8), byte(ipVal)})
				if cfPublicIP(addr) {
					ipStr := addr.String()
					if _, skip := exclude[ipStr]; !skip {
						if _, dup := seen[ipStr]; !dup {
							seen[ipStr] = struct{}{}
							out = append(out, cfSweepCandidate{IP: ipStr, CIDR: trimmed})
						}
					}
				}
				continue
			}
			numSubnets := uint32(1) << (hostBits - 8)
			for s := uint32(0); s < numSubnets; s++ {
				host := 1 + rand.Uint32N(254)
				ipVal := base + (s << 8) + host
				addr := netip.AddrFrom4([4]byte{byte(ipVal >> 24), byte(ipVal >> 16), byte(ipVal >> 8), byte(ipVal)})
				if !cfPublicIP(addr) {
					continue
				}
				ipStr := addr.String()
				if _, skip := exclude[ipStr]; skip {
					continue
				}
				if _, dup := seen[ipStr]; !dup {
					seen[ipStr] = struct{}{}
					out = append(out, cfSweepCandidate{IP: ipStr, CIDR: trimmed})
				}
			}
		} else {
			perCidr := 64
			if maxSubnets > 0 && len(allCidrs) > 0 {
				perCidr = max(16, (maxSubnets*2)/len(allCidrs))
			}
			base := prefix.Addr().As16()
			bits := prefix.Bits()
			for i := 0; i < perCidr; i++ {
				var cur [16]byte
				copy(cur[:], base[:])
				for byteIdx := bits / 8; byteIdx < 16; byteIdx++ {
					r := byte(rand.Uint32N(256))
					if byteIdx == bits/8 && bits%8 != 0 {
						mask := byte(0xFF >> (bits % 8))
						cur[byteIdx] = (cur[byteIdx] &^ mask) | (r & mask)
					} else {
						cur[byteIdx] = r
					}
				}
				addr := netip.AddrFrom16(cur)
				if !cfPublicIP(addr) {
					continue
				}
				ipStr := addr.String()
				if _, skip := exclude[ipStr]; skip {
					continue
				}
				if _, dup := seen[ipStr]; !dup {
					seen[ipStr] = struct{}{}
					out = append(out, cfSweepCandidate{IP: ipStr, CIDR: trimmed})
				}
			}
		}
	}

	rand.Shuffle(len(out), func(i, j int) { out[i], out[j] = out[j], out[i] })
	if maxSubnets > 0 && len(out) > maxSubnets {
		out = out[:maxSubnets]
	}
	return out
}

func cfSweepLookupCnames(ctx context.Context, d *cfSweepDialer, domains []string, ipv6 bool, exclude map[string]struct{}) []cfSweepCandidate {
	var (
		mu   sync.Mutex
		wg   sync.WaitGroup
		seen = make(map[string]struct{})
		out  []cfSweepCandidate
	)
	for _, raw := range domains {
		domain := strings.ToLower(strings.TrimSpace(raw))
		if domain == "" {
			continue
		}
		wg.Add(1)
		go func(dom string) {
			defer wg.Done()
			cctx, cancel := context.WithTimeout(ctx, 2500*time.Millisecond)
			defer cancel()
			var ips []netip.Addr
			if d != nil && d.path != nil {
				ips, _ = d.path.lookup(cctx, dom)
			} else {
				addrs, err := net.DefaultResolver.LookupNetIP(cctx, "ip", dom)
				if err == nil {
					ips = addrs
				}
			}
			mu.Lock()
			defer mu.Unlock()
			for _, ip := range ips {
				ip = ip.Unmap()
				if ip.Is6() != ipv6 || !cfPublicIP(ip) {
					continue
				}
				ipStr := ip.String()
				if _, skip := exclude[ipStr]; skip {
					continue
				}
				if _, dup := seen[ipStr]; !dup {
					seen[ipStr] = struct{}{}
					out = append(out, cfSweepCandidate{IP: ipStr, CIDR: "CNAME (" + dom + ")"})
				}
			}
		}(domain)
	}
	wg.Wait()
	return out
}

func cfSweepTCPing(ctx context.Context, d *cfSweepDialer, candidates []cfSweepCandidate, port, concurrency int) []cfSweepEntry {
	type hit struct {
		cand cfSweepCandidate
		ms   int64
	}
	sem := make(chan struct{}, concurrency)
	var (
		mu   sync.Mutex
		wg   sync.WaitGroup
		hits = make([]hit, 0, len(candidates)/3)
	)
	portStr := strconv.Itoa(port)
	for _, c := range candidates {
		wg.Add(1)
		sem <- struct{}{}
		go func(cand cfSweepCandidate) {
			defer wg.Done()
			defer func() { <-sem }()
			tctx, cancel := context.WithTimeout(ctx, 750*time.Millisecond)
			defer cancel()
			start := time.Now()
			conn, err := d.dialTCP(tctx, net.JoinHostPort(cand.IP, portStr))
			if err != nil {
				return
			}
			_ = conn.Close()
			ms := max(int64(1), time.Since(start).Milliseconds())
			mu.Lock()
			hits = append(hits, hit{cand: cand, ms: ms})
			mu.Unlock()
		}(c)
	}
	wg.Wait()
	sort.Slice(hits, func(i, j int) bool { return hits[i].ms < hits[j].ms })
	out := make([]cfSweepEntry, len(hits))
	for i, h := range hits {
		out[i] = cfSweepEntry{IP: h.cand.IP, CIDR: h.cand.CIDR, TCPMs: h.ms}
	}
	return out
}

type cfTraceSample struct {
	tcpMs  int64
	tlsMs  int64
	ttfbMs int64
	colo   string
	ok     bool
}

func cfTraceGetOnce(ctx context.Context, client *http.Client, probeURL, host string, closeAfter bool) cfTraceSample {
	var (
		connStart, tlsStart, wroteReq time.Time
		tcpMs, tlsMs, ttfbMs          int64
	)
	trace := &httptrace.ClientTrace{
		ConnectStart: func(_, _ string) { connStart = time.Now() },
		ConnectDone: func(_, _ string, err error) {
			if err == nil && !connStart.IsZero() {
				tcpMs = max(int64(1), time.Since(connStart).Milliseconds())
			}
		},
		TLSHandshakeStart: func() { tlsStart = time.Now() },
		TLSHandshakeDone: func(_ tls.ConnectionState, err error) {
			if err == nil && !tlsStart.IsZero() {
				tlsMs = max(int64(1), time.Since(tlsStart).Milliseconds())
			}
		},
		WroteRequest: func(info httptrace.WroteRequestInfo) {
			if info.Err == nil {
				wroteReq = time.Now()
			}
		},
		GotFirstResponseByte: func() {
			if !wroteReq.IsZero() {
				ttfbMs = max(int64(1), time.Since(wroteReq).Milliseconds())
			}
		},
	}

	req, err := http.NewRequestWithContext(httptrace.WithClientTrace(ctx, trace), http.MethodGet, probeURL, nil)
	if err != nil {
		return cfTraceSample{}
	}
	req.Host = host
	req.Header.Set("User-Agent", "FlClash-CF-Sweep")
	if closeAfter {
		req.Header.Set("Connection", "close")
	}

	reqStart := time.Now()
	res, err := client.Do(req)
	if err != nil {
		return cfTraceSample{}
	}
	bodyPrefix, _ := io.ReadAll(io.LimitReader(res.Body, 512))
	_, _ = io.Copy(io.Discard, res.Body)
	_ = res.Body.Close()

	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return cfTraceSample{}
	}
	if ttfbMs <= 0 {
		ttfbMs = max(int64(1), time.Since(reqStart).Milliseconds())
	}
	colo := parseCfRayColo(res.Header.Get("CF-Ray"))
	if colo == "" && len(bodyPrefix) > 0 {
		for _, line := range strings.Split(string(bodyPrefix), "\n") {
			if v, ok := strings.CutPrefix(strings.TrimSpace(line), "colo="); ok {
				colo = strings.ToUpper(strings.TrimSpace(v))
				break
			}
		}
	}
	return cfTraceSample{tcpMs: tcpMs, tlsMs: tlsMs, ttfbMs: ttfbMs, colo: colo, ok: true}
}

// cfSweepHTTPingFast runs a single httptrace GET /cdn-cgi/trace per candidate
// to capture tcpMs, tlsMs, ttfbMs, and colo at high concurrency (~2s for 200 IPs).
func cfSweepHTTPingFast(ctx context.Context, d *cfSweepDialer, candidates []cfSweepCandidate, sni, host string, port, concurrency int) []cfSweepEntry {
	sem := make(chan struct{}, concurrency)
	var (
		mu  sync.Mutex
		wg  sync.WaitGroup
		out = make([]cfSweepEntry, 0, len(candidates))
	)
	portStr := strconv.Itoa(port)
	probeURL := (&url.URL{
		Scheme: "https",
		Host:   net.JoinHostPort(sni, portStr),
		Path:   "/cdn-cgi/trace",
	}).String()

	for _, c := range candidates {
		wg.Add(1)
		sem <- struct{}{}
		go func(cand cfSweepCandidate) {
			defer wg.Done()
			defer func() { <-sem }()
			pctx, cancel := context.WithTimeout(ctx, 2000*time.Millisecond)
			defer cancel()
			transport := &http.Transport{
				DisableKeepAlives:  true,
				DisableCompression: true,
				TLSClientConfig:    &tls.Config{ServerName: sni},
				DialContext: func(dctx context.Context, _, _ string) (net.Conn, error) {
					return d.dialTCP(dctx, net.JoinHostPort(cand.IP, portStr))
				},
			}
			defer transport.CloseIdleConnections()
			client := &http.Client{
				Transport: transport,
				Timeout:   1800 * time.Millisecond,
				CheckRedirect: func(*http.Request, []*http.Request) error {
					return http.ErrUseLastResponse
				},
			}
			s := cfTraceGetOnce(pctx, client, probeURL, host, true)
			if !s.ok {
				return
			}
			entry := cfSweepEntry{
				IP:           cand.IP,
				CIDR:         cand.CIDR,
				Colo:         s.colo,
				Region:       cfSweepRegionForColo(s.colo),
				TCPMs:        s.tcpMs,
				TLSMs:        s.tlsMs,
				TTFBMs:       s.ttfbMs,
				TTFBP95Ms:    s.ttfbMs,
				HTTPSMs:      s.ttfbMs,
				LossRate:     0,
				ProbeCount:   1,
				SuccessCount: 1,
			}
			mu.Lock()
			out = append(out, entry)
			mu.Unlock()
		}(c)
	}
	wg.Wait()
	return out
}

// cfSweepProbeH3 runs a single UDP/QUIC handshake with ALPN h3 to detect UDP QoS blocking.
func cfSweepProbeH3(ctx context.Context, d *cfSweepDialer, ipStr, sni string, port int) (bool, int64) {
	ip, err := netip.ParseAddr(ipStr)
	if err != nil {
		return false, 0
	}
	hctx, cancel := context.WithTimeout(ctx, 1450*time.Millisecond)
	defer cancel()

	pc, err := d.listenPacket(hctx, ip, port)
	if err != nil {
		return false, 0
	}
	defer pc.Close()

	udpAddr := &net.UDPAddr{IP: net.IP(ip.Unmap().AsSlice()), Port: port}
	start := time.Now()
	conn, err := quic.Dial(
		hctx,
		pc,
		udpAddr,
		&mtls.Config{ServerName: sni, NextProtos: []string{"h3"}},
		&quic.Config{HandshakeIdleTimeout: 1400 * time.Millisecond},
	)
	if err != nil {
		return false, 0
	}
	ms := max(int64(1), time.Since(start).Milliseconds())
	_ = conn.CloseWithError(0, "probe")
	return true, ms
}

// cfSweepPrecisionProbe runs 4 mixed probes (2 keep-alive + 2 fresh connections)
// to measure real packet/handshake loss, median TTFB, P95 TTFB, jitter, and TLS latency,
// plus optional concurrent HTTP/3 reachability.
func cfSweepPrecisionProbe(ctx context.Context, d *cfSweepDialer, cand cfSweepCandidate, sni, host string, port int, checkH3 bool) (cfSweepEntry, bool) {
	const totalProbes = 4
	portStr := strconv.Itoa(port)
	probeURL := (&url.URL{
		Scheme: "https",
		Host:   net.JoinHostPort(sni, portStr),
		Path:   "/cdn-cgi/trace",
	}).String()

	var (
		h3OK bool
		h3Ms int64
		h3Wg sync.WaitGroup
	)
	if checkH3 {
		h3Wg.Add(1)
		go func() {
			defer h3Wg.Done()
			h3OK, h3Ms = cfSweepProbeH3(ctx, d, cand.IP, sni, port)
		}()
	}

	var (
		colo     string
		tcpVals  []int64
		tlsVals  []int64
		ttfbVals []int64
	)

	// Probes 0-1: Keep-alive pair (measures initial handshake + pure steady-state TTFB).
	pctx1, cancel1 := context.WithTimeout(ctx, 3500*time.Millisecond)
	trKeep := &http.Transport{
		MaxIdleConnsPerHost: 1,
		DisableCompression:  true,
		TLSClientConfig:     &tls.Config{ServerName: sni},
		DialContext: func(dctx context.Context, _, _ string) (net.Conn, error) {
			return d.dialTCP(dctx, net.JoinHostPort(cand.IP, portStr))
		},
	}
	clKeep := &http.Client{
		Transport: trKeep,
		Timeout:   1600 * time.Millisecond,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	for i := 0; i < 2; i++ {
		s := cfTraceGetOnce(pctx1, clKeep, probeURL, host, i == 1)
		if s.ok {
			if colo == "" && s.colo != "" {
				colo = s.colo
			}
			if s.tcpMs > 0 {
				tcpVals = append(tcpVals, s.tcpMs)
			}
			if s.tlsMs > 0 {
				tlsVals = append(tlsVals, s.tlsMs)
			}
			ttfbVals = append(ttfbVals, s.ttfbMs)
		}
	}
	trKeep.CloseIdleConnections()
	cancel1()

	// Probes 2-3: Fresh connections (exposes handshake/SYN/SNI packet loss that keep-alive hides).
	for i := 0; i < 2; i++ {
		pctx, cancel := context.WithTimeout(ctx, 1800*time.Millisecond)
		trFresh := &http.Transport{
			DisableKeepAlives:  true,
			DisableCompression: true,
			TLSClientConfig:    &tls.Config{ServerName: sni},
			DialContext: func(dctx context.Context, _, _ string) (net.Conn, error) {
				return d.dialTCP(dctx, net.JoinHostPort(cand.IP, portStr))
			},
		}
		clFresh := &http.Client{
			Transport: trFresh,
			Timeout:   1600 * time.Millisecond,
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		}
		s := cfTraceGetOnce(pctx, clFresh, probeURL, host, true)
		trFresh.CloseIdleConnections()
		cancel()
		if s.ok {
			if colo == "" && s.colo != "" {
				colo = s.colo
			}
			if s.tcpMs > 0 {
				tcpVals = append(tcpVals, s.tcpMs)
			}
			if s.tlsMs > 0 {
				tlsVals = append(tlsVals, s.tlsMs)
			}
			ttfbVals = append(ttfbVals, s.ttfbMs)
		}
	}

	h3Wg.Wait()

	if len(ttfbVals) == 0 {
		return cfSweepEntry{}, false
	}
	sort.Slice(ttfbVals, func(i, j int) bool { return ttfbVals[i] < ttfbVals[j] })
	sort.Slice(tcpVals, func(i, j int) bool { return tcpVals[i] < tcpVals[j] })
	sort.Slice(tlsVals, func(i, j int) bool { return tlsVals[i] < tlsVals[j] })

	median := func(v []int64) int64 {
		if len(v) == 0 {
			return 0
		}
		return v[len(v)/2]
	}
	ttfbMed := median(ttfbVals)
	ttfbP95 := ttfbVals[len(ttfbVals)-1]
	var jitter int64
	if len(ttfbVals) >= 2 {
		jitter = ttfbVals[len(ttfbVals)-1] - ttfbVals[0]
	}
	success := len(ttfbVals)
	loss := float64(totalProbes-success) / float64(totalProbes)

	return cfSweepEntry{
		IP:           cand.IP,
		CIDR:         cand.CIDR,
		Colo:         colo,
		Region:       cfSweepRegionForColo(colo),
		TCPMs:        median(tcpVals),
		TLSMs:        median(tlsVals),
		TTFBMs:       ttfbMed,
		TTFBP95Ms:    ttfbP95,
		JitterMs:     jitter,
		HTTPSMs:      ttfbMed,
		LossRate:     loss,
		ProbeCount:   totalProbes,
		SuccessCount: success,
		H3OK:         h3OK,
		H3Ms:         h3Ms,
	}, true
}

// cfSweepDownloadVerify fetches up to 1 MiB to prove the IP is not a 0-speed dead node
// and records reference throughput without enforcing an artificial high Mbps floor.
func cfSweepDownloadVerify(ctx context.Context, d *cfSweepDialer, ip, downloadHost, downloadPath string, maxBytes int) (float64, int64, string, string) {
	if maxBytes <= 0 || maxBytes > 1<<20 {
		maxBytes = 1 << 20
	}
	if strings.TrimSpace(downloadHost) == "" {
		downloadHost = "speed.cloudflare.com"
	}
	dctx, cancel := context.WithTimeout(ctx, 2800*time.Millisecond)
	defer cancel()

	transport := &http.Transport{
		DisableKeepAlives:  true,
		DisableCompression: true,
		TLSClientConfig:    &tls.Config{ServerName: downloadHost},
		DialContext: func(c context.Context, _, _ string) (net.Conn, error) {
			return d.dialTCP(c, net.JoinHostPort(ip, "443"))
		},
	}
	defer transport.CloseIdleConnections()

	probePath, probeQuery := buildCfProbePath(downloadPath, maxBytes)
	u := url.URL{Scheme: "https", Host: downloadHost, Path: probePath, RawQuery: probeQuery}
	req, err := http.NewRequestWithContext(dctx, http.MethodGet, u.String(), nil)
	if err != nil {
		return 0, 0, "", "error"
	}
	req.Host = downloadHost
	req.Header.Set("Range", fmt.Sprintf("bytes=0-%d", maxBytes-1))
	req.Header.Set("User-Agent", "FlClash-CF-Sweep")

	res, err := transport.RoundTrip(req)
	if err != nil {
		return 0, 0, "", "zero"
	}
	defer res.Body.Close()
	colo := parseCfRayColo(res.Header.Get("CF-Ray"))
	if res.StatusCode == http.StatusForbidden || res.StatusCode == http.StatusTooManyRequests {
		return 0, 0, colo, "blocked"
	}
	if res.StatusCode != http.StatusOK && res.StatusCode != http.StatusPartialContent {
		return 0, 0, colo, "error"
	}

	buf := make([]byte, 16*1024)
	limited := io.LimitReader(res.Body, int64(maxBytes))
	start := time.Now()
	var totalBytes int64

	for {
		n, readErr := limited.Read(buf)
		if n > 0 {
			totalBytes += int64(n)
		}
		if readErr != nil {
			break
		}
	}
	if totalBytes < 16*1024 {
		return 0, totalBytes, colo, "zero"
	}
	totalSec := max(0.001, time.Since(start).Seconds())
	avgMbps := (float64(totalBytes) * 8.0) / (totalSec * 1e6)
	if avgMbps < 0.3 {
		return avgMbps, totalBytes, colo, "zero"
	}
	return avgMbps, totalBytes, colo, "ok"
}

func isTLSAnomalous(e cfSweepEntry) bool {
	if e.TLSMs <= 0 {
		return false
	}
	threshold := max(int64(800), e.TCPMs*6)
	return e.TLSMs > threshold
}

// sortCfSweepEntries prioritizes:
// 1. Lowest packet/handshake loss rate
// 2. Alive download (not proven 0-speed dead)
// 3. Preferred region match (HK/JP/SG/US)
// 4. Non-anomalous TLS handshake
// 5. Lowest TTFB + half jitter (download speed is auxiliary reference only)
func sortCfSweepEntries(entries []cfSweepEntry, preferredRegions []string) {
	prefSet := make(map[string]struct{}, len(preferredRegions))
	for _, r := range preferredRegions {
		prefSet[strings.ToUpper(strings.TrimSpace(r))] = struct{}{}
	}
	effectiveLatency := func(e cfSweepEntry) int64 {
		base := e.TTFBMs
		if base <= 0 {
			base = e.HTTPSMs
		}
		return base + e.JitterMs/2
	}
	sort.SliceStable(entries, func(i, j int) bool {
		a, b := entries[i], entries[j]
		if a.LossRate != b.LossRate {
			return a.LossRate < b.LossRate
		}
		aZero := a.DownloadStatus == "zero"
		bZero := b.DownloadStatus == "zero"
		if aZero != bZero {
			return !aZero
		}
		// Prefer candidates verified by multi-probe precision measurement over single-shot screening hits.
		aPrecise := a.ProbeCount >= 4
		bPrecise := b.ProbeCount >= 4
		if aPrecise != bPrecise {
			return aPrecise
		}
		if len(prefSet) > 0 {
			_, aPref := prefSet[a.Region]
			_, bPref := prefSet[b.Region]
			if aPref != bPref {
				return aPref
			}
		}
		aVerified := a.DownloadStatus == "ok"
		bVerified := b.DownloadStatus == "ok"
		if aVerified != bVerified {
			return aVerified
		}
		aBadTLS := isTLSAnomalous(a)
		bBadTLS := isTLSAnomalous(b)
		if aBadTLS != bBadTLS {
			return !aBadTLS
		}
		aLat := effectiveLatency(a)
		bLat := effectiveLatency(b)
		if aLat != bLat {
			return aLat < bLat
		}
		if a.H3OK != b.H3OK {
			return a.H3OK
		}
		return a.DownloadMbps > b.DownloadMbps
	})
}

func handleCfSweep(p cfSweepParams) (cfSweepResult, error) {
	sweepStart := time.Now()
	sni := strings.TrimSpace(p.SNI)
	if sni == "" {
		sni = "speed.cloudflare.com"
	}
	host := strings.TrimSpace(p.Host)
	if host == "" {
		host = sni
	}
	port := p.Port
	if port < 1 || port > 65535 {
		port = 443
	}
	concurrency := p.Concurrency
	if concurrency < 16 {
		concurrency = 64
	} else if concurrency > 128 {
		concurrency = 128
	}
	maxBytes := p.DownloadMaxBytes
	if maxBytes <= 0 || maxBytes > 1<<20 {
		maxBytes = 1 << 20
	}
	targetPerRegion := p.TargetPerRegion
	if targetPerRegion < 1 {
		targetPerRegion = 2
	} else if targetPerRegion > 3 {
		targetPerRegion = 3
	}
	preferredRegions := p.PreferredRegions
	if len(preferredRegions) == 0 {
		preferredRegions = []string{"HK", "JP", "SG", "US"}
	}
	checkH3 := true
	if p.EnableH3Probe != nil {
		checkH3 = *p.EnableH3Probe
	}

	ctx, cancel := context.WithTimeout(context.Background(), 35*time.Second)
	defer cancel()

	// Resolve physical interface once for the entire sweep.
	sweepDialer := newCfSweepDialer(ctx)

	// Single-IP auxiliary probe mode (re-test TTFB/loss/H3/1MB speed after selection).
	if single := strings.TrimSpace(p.SingleIP); single != "" {
		addr, err := netip.ParseAddr(single)
		if err != nil || !cfPublicIP(addr) {
			return cfSweepResult{}, errors.New("invalid singleIp")
		}
		cand := cfSweepCandidate{IP: addr.Unmap().String(), CIDR: "单点复测"}
		entry, ok := cfSweepPrecisionProbe(ctx, sweepDialer, cand, sni, host, port, checkH3)
		if !ok {
			return cfSweepResult{
				ElapsedMs:    time.Since(sweepStart).Milliseconds(),
				RegionCounts: map[string]int{},
				Results:      []cfSweepEntry{},
			}, nil
		}
		if p.EnableDownload {
			mbps, bytes, colo, status := cfSweepDownloadVerify(ctx, sweepDialer, entry.IP, p.DownloadHost, p.DownloadPath, maxBytes)
			entry.DownloadMbps = mbps
			entry.DownloadBytes = bytes
			entry.DownloadStatus = status
			if entry.Colo == "" && colo != "" {
				entry.Colo = colo
				entry.Region = cfSweepRegionForColo(colo)
			}
		}
		counts := map[string]int{}
		if entry.Region != "" {
			counts[entry.Region] = 1
		}
		return cfSweepResult{
			UsedCidrSweep:  false,
			ScannedSubnets: 1,
			AliveTCP:       1,
			ElapsedMs:      time.Since(sweepStart).Milliseconds(),
			RegionCounts:   counts,
			Results:        []cfSweepEntry{entry},
		}, nil
	}

	exclude := make(map[string]struct{}, len(p.ExcludeIPs))
	for _, raw := range p.ExcludeIPs {
		if trimmed := strings.TrimSpace(raw); trimmed != "" {
			exclude[trimmed] = struct{}{}
		}
	}

	regionCounts := map[string]int{"HK": 0, "JP": 0, "SG": 0, "US": 0, "OTHER": 0}
	var allEntries []cfSweepEntry
	seenTested := make(map[string]struct{})

	// L0: Preferred CNAME fast path with precision probe.
	cnameCands := cfSweepLookupCnames(ctx, sweepDialer, p.PreferredCnames, p.IPv6, exclude)
	if len(cnameCands) > 0 {
		var (
			mu sync.Mutex
			wg sync.WaitGroup
			l0 = make([]cfSweepEntry, 0, len(cnameCands))
		)
		for _, cand := range cnameCands {
			wg.Add(1)
			go func(c cfSweepCandidate) {
				defer wg.Done()
				if item, ok := cfSweepPrecisionProbe(ctx, sweepDialer, c, sni, host, port, checkH3); ok {
					mu.Lock()
					l0 = append(l0, item)
					mu.Unlock()
				}
			}(cand)
		}
		wg.Wait()
		for _, item := range l0 {
			seenTested[item.IP] = struct{}{}
			if item.Region != "" {
				regionCounts[item.Region]++
			}
		}
		sortCfSweepEntries(l0, preferredRegions)
		if p.EarlyExitOnCname && len(l0) > 0 && l0[0].LossRate == 0 && !isTLSAnomalous(l0[0]) {
			if p.EnableDownload {
				mbps, bytes, colo, status := cfSweepDownloadVerify(ctx, sweepDialer, l0[0].IP, p.DownloadHost, p.DownloadPath, min(maxBytes, 512*1024))
				l0[0].DownloadMbps = mbps
				l0[0].DownloadBytes = bytes
				l0[0].DownloadStatus = status
				if l0[0].Colo == "" && colo != "" {
					l0[0].Colo = colo
					l0[0].Region = cfSweepRegionForColo(colo)
				}
				if status == "ok" || status == "blocked" {
					return cfSweepResult{
						UsedCidrSweep:  false,
						ScannedSubnets: len(cnameCands),
						AliveTCP:       len(l0),
						ElapsedMs:      time.Since(sweepStart).Milliseconds(),
						RegionCounts:   regionCounts,
						Results:        l0,
					}, nil
				}
			} else {
				return cfSweepResult{
					UsedCidrSweep:  false,
					ScannedSubnets: len(cnameCands),
					AliveTCP:       len(l0),
					ElapsedMs:      time.Since(sweepStart).Milliseconds(),
					RegionCounts:   regionCounts,
					Results:        l0,
				}, nil
			}
		}
		allEntries = append(allEntries, l0...)
	}

	// L1A: High-concurrency /24 subnet TCPing (lock-free physical dial).
	subnetExclude := make(map[string]struct{}, len(exclude)+len(seenTested))
	for k := range exclude {
		subnetExclude[k] = struct{}{}
	}
	for k := range seenTested {
		subnetExclude[k] = struct{}{}
	}
	subnetCands := sampleCfSubnets(p.IPv6, p.CustomCidrs, p.MaxSubnets, subnetExclude)
	if len(subnetCands) == 0 && len(allEntries) == 0 {
		return cfSweepResult{}, errors.New("no cloudflare candidates to sweep")
	}

	aliveTCP := cfSweepTCPing(ctx, sweepDialer, subnetCands, port, concurrency)

	// L1B: Fast single-shot httptrace on top 200 TCP survivors (captures HKG/NRT/SIN + TTFB + TLS).
	httpCap := min(len(aliveTCP), 200)
	httpCands := make([]cfSweepCandidate, httpCap)
	for i := 0; i < httpCap; i++ {
		httpCands[i] = cfSweepCandidate{IP: aliveTCP[i].IP, CIDR: aliveTCP[i].CIDR}
	}
	if len(httpCands) > 0 {
		l1 := cfSweepHTTPingFast(ctx, sweepDialer, httpCands, sni, host, port, concurrency)
		for _, item := range l1 {
			if item.Region != "" {
				regionCounts[item.Region]++
			}
		}
		allEntries = append(allEntries, l1...)
	}

	sortCfSweepEntries(allEntries, preferredRegions)

	// L1C: Precision multi-probe (4 mixed probes + H3 check) concurrently on top finalists per region (max 12).
	if len(allEntries) > 0 {
		finalistIdx := make([]int, 0, 12)
		picked := make(map[int]struct{}, 12)
		for _, r := range preferredRegions {
			taken := 0
			for i, item := range allEntries {
				if item.ProbeCount >= 4 {
					if item.Region == r {
						taken++
					}
					continue
				}
				if item.Region == r && taken < 3 && len(finalistIdx) < 12 {
					finalistIdx = append(finalistIdx, i)
					picked[i] = struct{}{}
					taken++
				}
			}
		}
		if len(finalistIdx) == 0 {
			for i := 0; i < min(len(allEntries), 6); i++ {
				if allEntries[i].ProbeCount < 4 {
					finalistIdx = append(finalistIdx, i)
					picked[i] = struct{}{}
				}
			}
		}
		if len(finalistIdx) > 0 {
			var wg sync.WaitGroup
			refined := make([]*cfSweepEntry, len(finalistIdx))
			for pos, idx := range finalistIdx {
				wg.Add(1)
				go func(pIdx, entryIdx int, base cfSweepEntry) {
					defer wg.Done()
					cand := cfSweepCandidate{IP: base.IP, CIDR: base.CIDR}
					if res, ok := cfSweepPrecisionProbe(ctx, sweepDialer, cand, sni, host, port, checkH3); ok {
						if res.Colo == "" {
							res.Colo = base.Colo
							res.Region = base.Region
						}
						refined[pIdx] = &res
					} else {
						base.LossRate = 1.0
						base.ProbeCount = 4
						base.SuccessCount = 0
						refined[pIdx] = &base
					}
				}(pos, idx, allEntries[idx])
			}
			wg.Wait()
			for pos, idx := range finalistIdx {
				if refined[pos] != nil {
					allEntries[idx] = *refined[pos]
				}
			}
		}
		sortCfSweepEntries(allEntries, preferredRegions)
	}

	// L2: Lightweight 1 MiB non-zero liveness verification on top candidates only (max 5 total, no 15 Mbps rejection loop).
	if p.EnableDownload && len(allEntries) > 0 {
		bucketIndices := make(map[string][]int)
		for idx, item := range allEntries {
			if item.LossRate >= 0.5 {
				continue
			}
			r := item.Region
			if r == "" {
				r = "OTHER"
			}
			bucketIndices[r] = append(bucketIndices[r], idx)
		}

		order := append([]string(nil), preferredRegions...)
		hasPreferred := false
		for _, r := range preferredRegions {
			if len(bucketIndices[r]) > 0 {
				hasPreferred = true
				break
			}
		}
		if !hasPreferred {
			order = append(order, "OTHER")
		}

		totalTested := 0
		const maxTotalDownloads = 5
		const maxPerBucketAttempts = 3

		for _, region := range order {
			indices := bucketIndices[region]
			if len(indices) == 0 || totalTested >= maxTotalDownloads {
				continue
			}
			passed := 0
			attempts := 0
			for _, idx := range indices {
				if passed >= targetPerRegion || attempts >= maxPerBucketAttempts || totalTested >= maxTotalDownloads {
					break
				}
				if allEntries[idx].DownloadStatus != "" {
					if allEntries[idx].DownloadStatus == "ok" || allEntries[idx].DownloadStatus == "blocked" {
						passed++
					}
					continue
				}
				attempts++
				totalTested++
				mbps, bytes, colo, status := cfSweepDownloadVerify(ctx, sweepDialer, allEntries[idx].IP, p.DownloadHost, p.DownloadPath, maxBytes)
				allEntries[idx].DownloadMbps = mbps
				allEntries[idx].DownloadBytes = bytes
				allEntries[idx].DownloadStatus = status
				if allEntries[idx].Colo == "" && colo != "" {
					allEntries[idx].Colo = colo
					allEntries[idx].Region = cfSweepRegionForColo(colo)
				}
				if status == "ok" || status == "blocked" {
					passed++
				}
			}
		}
		sortCfSweepEntries(allEntries, preferredRegions)
	}

	// Cap returned list to top 60 entries while preserving representation across all 4 regions.
	if len(allEntries) > 60 {
		kept := make([]cfSweepEntry, 0, 60)
		seenIdx := make(map[int]struct{}, 60)
		for _, r := range preferredRegions {
			taken := 0
			for i, item := range allEntries {
				if item.Region == r && taken < 10 {
					kept = append(kept, item)
					seenIdx[i] = struct{}{}
					taken++
				}
			}
		}
		for i, item := range allEntries {
			if len(kept) >= 60 {
				break
			}
			if _, ok := seenIdx[i]; !ok {
				kept = append(kept, item)
			}
		}
		sortCfSweepEntries(kept, preferredRegions)
		allEntries = kept
	}

	for _, r := range preferredRegions {
		if _, ok := regionCounts[r]; !ok {
			regionCounts[r] = 0
		}
	}
	_ = slices.Contains(preferredRegions, "US")

	return cfSweepResult{
		UsedCidrSweep:  true,
		ScannedSubnets: len(subnetCands),
		AliveTCP:       len(aliveTCP),
		ElapsedMs:      time.Since(sweepStart).Milliseconds(),
		RegionCounts:   regionCounts,
		Results:        allEntries,
	}, nil
}
