package core

import (
	"errors"
	"slices"
	"sync"
	"time"

	C "github.com/metacubex/mihomo/constant"
)

var cfTimingEnabled bool
var cfDials struct {
	sync.Mutex
	scope  string
	since  time.Time
	routes map[string]*dialWindow
}

type dialSample struct {
	at      time.Time
	target  string
	elapsed time.Duration
}

type dialWindow struct {
	samples []dialSample
}

func (w *dialWindow) add(s dialSample) {
	if len(w.samples) == 11 {
		w.samples = slices.Delete(w.samples, 0, 1)
	}
	w.samples = append(w.samples, s)
}

// Keep a separate baseline before the recent three. Never export destinations.
func (w *dialWindow) degraded(now time.Time) bool {
	if len(w.samples) < 3 {
		return false
	}
	n := len(w.samples) - 3
	recent := w.samples[n:]
	if now.Sub(recent[2].at) > time.Minute || now.Sub(recent[0].at) > 3*time.Minute || recent[2].at.Sub(recent[0].at) < 5*time.Second {
		return false
	}
	if recent[0].target == recent[1].target && recent[0].target == recent[2].target {
		return false
	}
	var history []time.Duration
	for _, s := range w.samples[:n] {
		if s.elapsed > 0 && now.Sub(s.at) < time.Hour {
			history = append(history, s.elapsed)
		}
	}
	slices.Sort(history)
	for _, s := range recent {
		if s.elapsed < 0 {
			continue
		}
		if len(history) < 5 {
			return false
		}
		base := history[len(history)/2]
		if s.elapsed < max(2*base, base+150*time.Millisecond) {
			return false
		}
	}
	return true
}

func recordCFDial(m *C.Metadata, proxy C.Proxy, conn C.Conn, err error, start time.Time) {
	now := time.Now()
	elapsed := now.Sub(start)
	var name string
	if err != nil {
		switch failureKindOf(err) {
		case FailureTimeout, FailureUnreachable, FailureRefused:
		default:
			return
		}
		name = chainsOf(proxy, m)[0]
		elapsed = -1
	} else if chain := conn.Chains(); len(chain) > 0 {
		name = chain[0]
	}
	cfDials.Lock()
	defer cfDials.Unlock()
	w := cfDials.routes[name]
	if w == nil || start.Before(cfDials.since) {
		return
	}
	target := m.Host
	if target == "" && m.DstIP.IsValid() {
		target = m.DstIP.String()
	}
	if target != "" {
		w.add(dialSample{now, target, elapsed})
	}
}

type qualityParams struct {
	Scope string
	Names []string
}

func handleCFQuality(p qualityParams) (map[string]bool, error) {
	if !cfTimingEnabled {
		return nil, errors.New("TCP timing unavailable: build core with dialoverlay")
	}
	cfDials.Lock()
	defer cfDials.Unlock()
	now := time.Now()
	if p.Scope != cfDials.scope {
		cfDials.scope = p.Scope
		cfDials.since = now
		cfDials.routes = map[string]*dialWindow{"DIRECT": {}}
		for _, name := range p.Names {
			cfDials.routes[name] = &dialWindow{}
		}
	}
	result := make(map[string]bool)
	if direct := cfDials.routes["DIRECT"]; direct != nil && direct.degraded(now) {
		result["DIRECT"] = true
		return result, nil
	}
	for _, name := range p.Names {
		if w := cfDials.routes[name]; w != nil && w.degraded(now) {
			result[name] = true
		}
	}
	return result, nil
}
