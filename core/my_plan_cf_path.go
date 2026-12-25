package core

import (
	"context"
	"errors"
	"net/netip"
	"os/exec"
	"strings"
	"sync"
	"time"
)

// The system's network rank can start with a VPN. Intersect it with the
// hardware inventory, then use only DNS servers scoped to that device.
func parseCfPhysicalPath(nwi, hardware, resolvers string) (cfNetworkPath, error) {
	devices := make(map[string]bool)
	for line := range strings.SplitSeq(hardware, "\n") {
		if name, ok := strings.CutPrefix(line, "Device: "); ok {
			devices[strings.TrimSpace(name)] = true
		}
	}
	_, rank, ok := strings.Cut(nwi, "Network interfaces:")
	if ok {
		for _, name := range strings.Fields(rank) {
			if !devices[name] || !strings.HasPrefix(name, "en") {
				continue
			}
			path := cfNetworkPath{name: name}
			_, scoped, _ := strings.Cut(resolvers, "DNS configuration (for scoped queries)")
			for _, block := range strings.Split(scoped, "resolver #") {
				isScoped := false
				var servers []string
				for line := range strings.SplitSeq(block, "\n") {
					k, v, found := strings.Cut(strings.TrimSpace(line), " : ")
					if !found {
						continue
					}
					if k == "if_index" && strings.HasSuffix(v, "("+name+")") {
						isScoped = true
					}
					if strings.HasPrefix(k, "nameserver[") {
						if ip, err := netip.ParseAddr(v); err == nil && !ip.IsLoopback() && !ip.IsUnspecified() && !cfBenchmark.Contains(ip.Unmap()) {
							servers = append(servers, v)
						}
					}
				}
				if isScoped {
					path.dns = append(path.dns, servers...)
				}
			}
			return path, nil
		}
	}
	return cfNetworkPath{}, errors.New("active physical network interface unavailable")
}

var cfPathCache struct {
	sync.Mutex
	path  cfNetworkPath
	until time.Time
}

func cfPhysicalPath(ctx context.Context) (cfNetworkPath, error) {
	cfPathCache.Lock()
	defer cfPathCache.Unlock()
	if time.Now().Before(cfPathCache.until) {
		return cfPathCache.path, nil
	}
	nwi, err := exec.CommandContext(ctx, "/usr/sbin/scutil", "--nwi").Output()
	if err != nil {
		return cfNetworkPath{}, err
	}
	hardware, err := exec.CommandContext(ctx, "/usr/sbin/networksetup", "-listallhardwareports").Output()
	if err != nil {
		return cfNetworkPath{}, err
	}
	dns, err := exec.CommandContext(ctx, "/usr/sbin/scutil", "--dns").Output()
	if err != nil {
		return cfNetworkPath{}, err
	}
	path, err := parseCfPhysicalPath(string(nwi), string(hardware), string(dns))
	if err == nil {
		cfPathCache.path = path
		cfPathCache.until = time.Now().Add(5 * time.Second)
	}
	return path, err
}
