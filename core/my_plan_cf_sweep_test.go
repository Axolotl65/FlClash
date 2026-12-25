package core

import (
	"os"
	"testing"
)

func TestSampleCfSubnetsAndRegionSorting(t *testing.T) {
	v4 := sampleCfSubnets(false, nil, 128, map[string]struct{}{"104.16.0.1": {}})
	if len(v4) != 128 {
		t.Fatalf("v4 subnet samples = %d, want 128", len(v4))
	}
	seen := make(map[string]struct{}, len(v4))
	for _, c := range v4 {
		if _, dup := seen[c.IP]; dup {
			t.Fatalf("duplicate IP %s", c.IP)
		}
		seen[c.IP] = struct{}{}
	}

	v6 := sampleCfSubnets(true, nil, 64, nil)
	if len(v6) != 64 {
		t.Fatalf("v6 samples = %d, want 64", len(v6))
	}

	if got := cfSweepRegionForColo("HKG"); got != "HK" {
		t.Fatalf("HKG -> %q", got)
	}
	if got := cfSweepRegionForColo("NRT"); got != "JP" {
		t.Fatalf("NRT -> %q", got)
	}
	if got := cfSweepRegionForColo("SIN"); got != "SG" {
		t.Fatalf("SIN -> %q", got)
	}
	if got := cfSweepRegionForColo("LAX"); got != "US" {
		t.Fatalf("LAX -> %q", got)
	}
	if got := cfSweepRegionForColo("FRA"); got != "OTHER" {
		t.Fatalf("FRA -> %q", got)
	}

	// Verify TTFB + loss + non-zero liveness priority over raw download speed.
	entries := []cfSweepEntry{
		{IP: "104.16.0.10", Region: "US", TTFBMs: 40, JitterMs: 2, LossRate: 0.25, DownloadMbps: 120, DownloadStatus: "ok"},
		{IP: "104.16.0.11", Region: "HK", TTFBMs: 55, JitterMs: 4, LossRate: 0.0, DownloadMbps: 0, DownloadStatus: "zero"},
		{IP: "104.16.0.12", Region: "JP", TTFBMs: 120, JitterMs: 10, LossRate: 0.0, DownloadMbps: 95, DownloadStatus: "ok"},
		{IP: "104.16.0.13", Region: "HK", TTFBMs: 42, JitterMs: 6, LossRate: 0.0, DownloadMbps: 8, DownloadStatus: "ok"},
	}
	sortCfSweepEntries(entries, []string{"HK", "JP", "SG", "US"})
	if entries[0].IP != "104.16.0.13" || entries[1].IP != "104.16.0.12" || entries[2].IP != "104.16.0.11" || entries[3].IP != "104.16.0.10" {
		t.Fatalf("unexpected sort order: %+v", entries)
	}
}

func TestCfSweepLive(t *testing.T) {
	if os.Getenv("FLCLASH_LIVE_SWEEP") != "1" {
		t.Skip("set FLCLASH_LIVE_SWEEP=1 for an authorized live sweep test")
	}
	res, err := handleCfSweep(cfSweepParams{
		IPv6:             false,
		Concurrency:      128,
		MaxSubnets:       512,
		SNI:              "speed.cloudflare.com",
		Host:             "speed.cloudflare.com",
		Port:             443,
		PreferredCnames:  []string{"www.wto.org", "icook.hk", "cfsaas.080112.xyz"},
		PreferredRegions: []string{"HK", "JP", "SG", "US"},
		EnableDownload:   true,
		DownloadHost:     "speed.cloudflare.com",
		DownloadMaxBytes: 1 << 20,
		TargetPerRegion:  2,
		EarlyExitOnCname: false,
	})
	if err != nil {
		t.Fatalf("handleCfSweep failed: %v", err)
	}
	t.Logf("elapsed=%dms scanned=%d alive_tcp=%d regions=%v total_results=%d",
		res.ElapsedMs, res.ScannedSubnets, res.AliveTCP, res.RegionCounts, len(res.Results))
	for i := 0; i < min(8, len(res.Results)); i++ {
		r := res.Results[i]
		t.Logf("#%d ip=%s cidr=%s colo=%s(%s) tcp=%dms tls=%dms ttfb=%dms(p95=%d,jit=%d) loss=%.0f%%(%d/%d) h3=%v(%dms) dl=%.1fMbps(%s)",
			i+1, r.IP, r.CIDR, r.Colo, r.Region, r.TCPMs, r.TLSMs, r.TTFBMs, r.TTFBP95Ms, r.JitterMs,
			r.LossRate*100, r.SuccessCount, r.ProbeCount, r.H3OK, r.H3Ms, r.DownloadMbps, r.DownloadStatus)
	}
}
