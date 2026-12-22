package core

import (
	"testing"
	"time"
)

func TestCFDialHistory(t *testing.T) {
	var w dialWindow
	now := time.Now()
	add := func(host string, ms int) {
		now = now.Add(3 * time.Second)
		w.add(dialSample{now, host, time.Duration(ms) * time.Millisecond})
	}
	for range 10 {
		add("a.example", 1300)
	}
	if w.degraded(now) {
		t.Fatal("healthy high latency")
	}
	add("b.example", 3000)
	if w.degraded(now) {
		t.Fatal("spike")
	}
	add("a.example", 2800)
	add("b.example", 2900)
	if !w.degraded(now) || len(w.samples) != 11 {
		t.Fatal("expected sustained degradation")
	}
	if w.degraded(now.Add(2 * time.Minute)) {
		t.Fatal("stale evidence")
	}
	add("a.example", 1300)
	if w.degraded(now) {
		t.Fatal("recovered")
	}
}

func TestCFDialScope(t *testing.T) {
	if !cfTimingEnabled {
		if _, err := handleCFQuality(qualityParams{}); err == nil {
			t.Fatal("missing overlay went undetected")
		}
		return
	}
	p := qualityParams{"first", []string{"edge"}}
	_, err := handleCFQuality(p)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	w := cfDials.routes["edge"]
	for i := 3; i > 0; i-- {
		w.add(dialSample{now.Add(-time.Duration(i) * 3 * time.Second), "a.example", -1})
	}
	if w.degraded(now) {
		t.Fatal("one destination")
	}
	w.add(dialSample{now, "b.example", -1})
	got, err := handleCFQuality(p)
	if err != nil || !got["edge"] {
		t.Fatal("multiple targets", err)
	}
	cfDials.routes["DIRECT"].samples = w.samples
	if got, _ := handleCFQuality(p); got["edge"] || !got["DIRECT"] {
		t.Fatal("common network failure")
	}
	p.Scope = "second"
	if got, _ := handleCFQuality(p); got["edge"] || len(cfDials.routes["edge"].samples) != 0 {
		t.Fatal("old environment")
	}
}
