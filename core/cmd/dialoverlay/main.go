// Command dialoverlay instruments the pinned tunnel without changing its checkout.
package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

func must(err error) {
	if err != nil {
		panic(err)
	}
}

func main() {
	dir, err := filepath.Abs(os.Args[1])
	must(err)
	must(os.MkdirAll(dir, 0755))
	files := map[string]string{}
	patch := func(name string, changes ...[2]string) {
		path, err := filepath.Abs(name)
		must(err)
		raw, err := os.ReadFile(path)
		must(err)
		source := strings.ReplaceAll(string(raw), "\r\n", "\n")
		for _, c := range changes {
			if strings.Count(source, c[0]) != 1 {
				panic(fmt.Sprintf("review TCP timing overlay for %s: expected one %q", name, c[0]))
			}
			source = strings.Replace(source, c[0], c[1], 1)
		}
		files[path] = filepath.Join(dir, filepath.Base(path))
		must(os.WriteFile(files[path], []byte(source), 0644))
	}
	const begin = "remoteConn, err := retry(ctx,"
	const end = "\tif err != nil {\n\t\tnotifyDialFailure(metadata, rule, proxy, err)\n\t\treturn\n\t}\n\tlogMetadata(metadata, rule, remoteConn)"
	patch("Clash.Meta/tunnel/tunnel.go",
		[2]string{begin, "dialStart := time.Now()\n\t" + begin},
		[2]string{end, "\tif TCPDialFinished != nil { TCPDialFinished(metadata, proxy, remoteConn, err, dialStart) }\n" + end},
		[2]string{"func logMetadataErr(", "var TCPDialFinished func(*C.Metadata, C.Proxy, C.Conn, error, time.Time)\n\nfunc logMetadataErr("})
	patch("hooks.go", [2]string{"func init() {", "func init() {\n\ttunnel.TCPDialFinished = recordCFDial\n\tcfTimingEnabled = true"})
	data, err := json.Marshal(map[string]any{"Replace": files})
	must(err)
	must(os.WriteFile(filepath.Join(dir, "overlay.json"), data, 0644))
}
