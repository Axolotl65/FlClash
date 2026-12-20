package core

import (
	"bufio"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/netip"
	"os"
	"path/filepath"
	"strings"

	"github.com/metacubex/mihomo/component/age"
	"github.com/metacubex/mihomo/config"
	"go.yaml.in/yaml/v3"
)

// What makes a profile large stays in the Core; the overlay the host sends
// back replaces every other section. sub-rules and rules are merged separately
// so overlay sub-rules and base anti-loop prefix rules are both preserved.
var profileBaseSections = []string{"proxies", "proxy-groups"}

const cfProxyServerOverridesKey = "cf-proxy-server-overrides"

var antiLoopPrivateCidrs = map[string]struct{}{
	"10.0.0.0/8":     {},
	"100.64.0.0/10":  {},
	"127.0.0.0/8":    {},
	"169.254.0.0/16": {},
	"172.16.0.0/12":  {},
	"192.168.0.0/16": {},
	"::1/128":        {},
	"fc00::/7":       {},
	"fe80::/10":      {},
}

func handleGetProfileBase(params PathParams) (*ProfileBase, error) {
	defer scheduleLoadMemoryRelease()
	buf, err := os.ReadFile(params.Path)
	if err != nil {
		return nil, err
	}
	digest := sha256.Sum256(buf)
	raw, err := unmarshalRawConfig(buf)
	if err != nil {
		return nil, err
	}
	base := &ProfileBase{
		Digest:        hex.EncodeToString(digest[:]),
		MatchRules:    []string{},
		AntiLoopRules: extractAntiLoopPrefixRules(raw.Rule),
		ProxyMeta:     proxyMetaOf(raw.Proxy),
		Proxies:       len(raw.Proxy),
		ProxyGroups:   len(raw.ProxyGroup),
		Rules:         len(raw.Rule),
	}
	for _, rule := range raw.Rule {
		if isMatchRule(rule) {
			base.MatchRules = append(base.MatchRules, rule)
		}
	}
	raw.Proxy, raw.ProxyGroup, raw.Rule, raw.SubRules = nil, nil, nil, nil
	base.Config = raw
	return base, nil
}

func extractAntiLoopPrefixRules(rules []string) []string {
	var prefix []string
	for _, rule := range rules {
		if !isAntiLoopDirectRule(rule) {
			break
		}
		prefix = append(prefix, rule)
	}
	return prefix
}

func proxyMetaOf(mappings []map[string]any) []ProfileProxyMeta {
	if len(mappings) == 0 {
		return nil
	}
	meta := make([]ProfileProxyMeta, 0, len(mappings))
	for _, mapping := range mappings {
		name, _ := mapping["name"].(string)
		name = strings.TrimSpace(name)
		if name == "" {
			continue
		}
		kind, _ := mapping["type"].(string)
		network, _ := mapping["network"].(string)
		id, _ := mapping["id"].(string)
		nodeID, _ := mapping["node_id"].(string)
		if nodeID == "" {
			nodeID, _ = mapping["nodeId"].(string)
		}
		servername, _ := mapping["servername"].(string)
		sni, _ := mapping["sni"].(string)
		meta = append(meta, ProfileProxyMeta{
			Name:       name,
			Type:       strings.TrimSpace(kind),
			Network:    strings.TrimSpace(network),
			ID:         strings.TrimSpace(id),
			NodeID:     strings.TrimSpace(nodeID),
			ServerName: strings.TrimSpace(servername),
			SNI:        strings.TrimSpace(sni),
		})
	}
	return meta
}

func handleGetProfileOutbounds(params PathParams) (*ProfileOutbounds, error) {
	defer scheduleLoadMemoryRelease()
	buf, err := os.ReadFile(params.Path)
	if err != nil {
		return nil, err
	}
	raw, err := unmarshalRawConfig(buf)
	if err != nil {
		return nil, err
	}
	return &ProfileOutbounds{Proxies: outboundsOf(raw.Proxy), ProxyGroups: outboundsOf(raw.ProxyGroup)}, nil
}

func outboundsOf(mappings []map[string]any) []ProfileOutbound {
	outbounds := make([]ProfileOutbound, 0, len(mappings))
	for _, mapping := range mappings {
		name, _ := mapping["name"].(string)
		kind, _ := mapping["type"].(string)
		outbounds = append(outbounds, ProfileOutbound{Name: name, Type: kind})
	}
	return outbounds
}

// The merged config goes to the spill directory, so the host reads it as text
// and never decodes it.
func handleBuildProfile(base *SetupBase) (string, error) {
	defer scheduleLoadMemoryRelease()
	document, err := mergeProfileBase(base)
	if err != nil {
		return "", err
	}
	dir, err := makeSpilledResponseDir()
	if err != nil {
		return "", err
	}
	path, err := writeDocumentFile(dir, "*.yaml", document)
	if err != nil {
		return "", err
	}
	scheduleReclaimOwnership()
	return path, nil
}

// Mirrors Rule.parse in Dart, which reads the type from the first field.
func isMatchRule(rule string) bool {
	kind, _, _ := strings.Cut(rule, ",")
	return strings.EqualFold(strings.TrimSpace(kind), "MATCH")
}

func loadConfigWithBase(base *SetupBase, configPath string) (*config.Config, error) {
	document, err := mergeProfileBase(base)
	if err != nil {
		return nil, err
	}
	raw := config.DefaultRawConfig()
	if err := document.Decode(raw); err != nil {
		return nil, err
	}
	if err := writeConfigDocument(configPath, document); err != nil {
		return nil, err
	}
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		return nil, err
	}
	return withPlatformLimits(cfg), nil
}

func mergeProfileBase(base *SetupBase) (*yaml.Node, error) {
	buf, err := os.ReadFile(base.Path)
	if err != nil {
		return nil, err
	}
	if buf, err = age.DecryptBytes(buf); err != nil {
		return nil, fmt.Errorf("decrypt config error: %w", err)
	}
	retag := bytes.Contains(buf, []byte("short-id"))
	var profileDocument, overlayDocument yaml.Node
	if err := yaml.Unmarshal(buf, &profileDocument); err != nil {
		return nil, err
	}
	if err := yaml.Unmarshal([]byte(base.Overlay), &overlayDocument); err != nil {
		return nil, err
	}
	profile, err := documentMapping(&profileDocument)
	if err != nil {
		return nil, err
	}
	root, err := documentMapping(&overlayDocument)
	if err != nil {
		return nil, err
	}
	for _, key := range profileBaseSections {
		if value := mappingValue(profile, key); value != nil {
			setMappingValue(root, key, value)
		}
	}
	cfOverrides := mappingValue(root, cfProxyServerOverridesKey)
	removeMappingKey(root, cfProxyServerOverridesKey)
	if cfOverrides != nil {
		applyProxyServerOverrides(mappingValue(root, "proxies"), cfOverrides)
	}
	subRules, err := mergeSubRules(mappingValue(root, "sub-rules"), mappingValue(profile, "sub-rules"))
	if err != nil {
		return nil, err
	}
	if subRules != nil {
		setMappingValue(root, "sub-rules", subRules)
	}
	rules, err := appendRules(mappingValue(root, "rules"), mappingValue(profile, "rules"))
	if err != nil {
		return nil, err
	}
	if rules != nil {
		setMappingValue(root, "rules", rules)
	}
	if retag {
		retagShortIDs(root)
	}
	return &yaml.Node{Kind: yaml.DocumentNode, Content: []*yaml.Node{root}}, nil
}

func documentMapping(document *yaml.Node) (*yaml.Node, error) {
	node := document
	if node.Kind == yaml.DocumentNode && len(node.Content) > 0 {
		node = resolveAlias(node.Content[0])
	}
	switch {
	case node.Kind == yaml.MappingNode:
		return node, nil
	case node.Kind == 0, node.Kind == yaml.DocumentNode, isNull(node):
		return &yaml.Node{Kind: yaml.MappingNode, Tag: "!!map"}, nil
	}
	return nil, fmt.Errorf("line %d: a config must be a mapping", node.Line)
}

// A key the mapping lacks is looked up in its merge keys, as the decoder does.
func mappingValue(mapping *yaml.Node, key string) *yaml.Node {
	var sources []*yaml.Node
	for i := 0; i+1 < len(mapping.Content); i += 2 {
		name, value := mapping.Content[i], mapping.Content[i+1]
		if name.Kind != yaml.ScalarNode {
			continue
		}
		if name.ShortTag() == "!!merge" {
			sources = append(sources, value)
		} else if name.Value == key {
			return value
		}
	}
	for _, source := range sources {
		source = resolveAlias(source)
		candidates := []*yaml.Node{source}
		if source.Kind == yaml.SequenceNode {
			candidates = source.Content
		}
		for _, candidate := range candidates {
			if candidate = resolveAlias(candidate); candidate.Kind == yaml.MappingNode {
				if value := mappingValue(candidate, key); value != nil {
					return value
				}
			}
		}
	}
	return nil
}

func setMappingValue(mapping *yaml.Node, key string, value *yaml.Node) {
	for i := 0; i+1 < len(mapping.Content); i += 2 {
		if name := mapping.Content[i]; name.Kind == yaml.ScalarNode && name.Value == key {
			mapping.Content[i+1] = value
			return
		}
	}
	mapping.Content = append(
		mapping.Content,
		&yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: key},
		value,
	)
}

func removeMappingKey(mapping *yaml.Node, key string) {
	if mapping == nil {
		return
	}
	filtered := make([]*yaml.Node, 0, len(mapping.Content))
	for i := 0; i+1 < len(mapping.Content); i += 2 {
		if name := mapping.Content[i]; name.Kind == yaml.ScalarNode && name.Value == key {
			continue
		}
		filtered = append(filtered, mapping.Content[i], mapping.Content[i+1])
	}
	mapping.Content = filtered
}

func mergeSubRules(added, profile *yaml.Node) (*yaml.Node, error) {
	added, profile = resolveAlias(added), resolveAlias(profile)
	if (added == nil || isNull(added)) && (profile == nil || isNull(profile)) {
		return nil, nil
	}
	if added == nil || isNull(added) {
		return profile, nil
	}
	if profile == nil || isNull(profile) {
		return added, nil
	}
	if added.Kind != yaml.MappingNode {
		return nil, fmt.Errorf("line %d: sub-rules must be a mapping", added.Line)
	}
	if profile.Kind != yaml.MappingNode {
		return nil, fmt.Errorf("line %d: sub-rules must be a mapping", profile.Line)
	}
	merged := &yaml.Node{
		Kind:    yaml.MappingNode,
		Tag:     "!!map",
		Content: make([]*yaml.Node, 0, len(profile.Content)+len(added.Content)),
	}
	merged.Content = append(merged.Content, profile.Content...)
	for i := 0; i+1 < len(added.Content); i += 2 {
		keyNode := resolveAlias(added.Content[i])
		if keyNode != nil && keyNode.Kind == yaml.ScalarNode {
			setMappingValue(merged, keyNode.Value, added.Content[i+1])
		}
	}
	return merged, nil
}

func isAntiLoopDirectRule(rawRule string) bool {
	trimmed := strings.TrimSpace(rawRule)
	if trimmed == "" {
		return false
	}
	parts := strings.Split(trimmed, ",")
	if len(parts) < 3 || len(parts) > 4 {
		return false
	}
	for i := range parts {
		parts[i] = strings.TrimSpace(parts[i])
	}
	if !strings.EqualFold(parts[2], "DIRECT") {
		return false
	}
	if len(parts) == 4 && !strings.EqualFold(parts[3], "no-resolve") {
		return false
	}
	ruleType := strings.ToUpper(parts[0])
	matcher := parts[1]
	if (ruleType == "GEOSITE" || ruleType == "GEOIP") && strings.EqualFold(matcher, "private") {
		return true
	}
	if ruleType == "IP-CIDR" || ruleType == "IP-CIDR6" {
		prefix, err := netip.ParsePrefix(matcher)
		if err != nil {
			return false
		}
		if ruleType == "IP-CIDR" && !prefix.Addr().Is4() {
			return false
		}
		if ruleType == "IP-CIDR6" && !prefix.Addr().Is6() {
			return false
		}
		if prefix.IsSingleIP() {
			return true
		}
		_, ok := antiLoopPrivateCidrs[strings.ToLower(matcher)]
		return ok
	}
	return false
}

func countAntiLoopPrefixNodes(nodes []*yaml.Node) int {
	count := 0
	for _, node := range nodes {
		resolved := resolveAlias(node)
		if resolved == nil || resolved.Kind != yaml.ScalarNode || !isAntiLoopDirectRule(resolved.Value) {
			break
		}
		count++
	}
	return count
}

// The overlay's rules sit after the profile's leading anti-loop DIRECT prefix
// rules (managed-node IPs and private networks) and ahead of regular rules.
func appendRules(added, profile *yaml.Node) (*yaml.Node, error) {
	if profile == nil {
		return nil, nil
	}
	added, profile = resolveAlias(added), resolveAlias(profile)
	if added == nil || isNull(added) || (added.Kind == yaml.SequenceNode && len(added.Content) == 0) {
		return profile, nil
	}
	if isNull(profile) {
		return added, nil
	}
	if added.Kind != yaml.SequenceNode || profile.Kind != yaml.SequenceNode {
		return nil, fmt.Errorf("line %d: rules must be a list", profile.Line)
	}
	antiLoopCount := countAntiLoopPrefixNodes(profile.Content)
	prefix := profile.Content[:antiLoopCount]
	rest := profile.Content[antiLoopCount:]
	seenPrefix := make(map[string]struct{}, len(prefix))
	for _, node := range prefix {
		if resolved := resolveAlias(node); resolved != nil && resolved.Kind == yaml.ScalarNode {
			seenPrefix[strings.TrimSpace(resolved.Value)] = struct{}{}
		}
	}
	content := make([]*yaml.Node, 0, len(added.Content)+len(profile.Content))
	content = append(content, prefix...)
	for _, node := range added.Content {
		if resolved := resolveAlias(node); resolved != nil && resolved.Kind == yaml.ScalarNode {
			if _, duplicate := seenPrefix[strings.TrimSpace(resolved.Value)]; duplicate {
				continue
			}
		}
		content = append(content, node)
	}
	content = append(content, rest...)
	return &yaml.Node{Kind: yaml.SequenceNode, Tag: "!!seq", Content: content}, nil
}

func resolveAlias(node *yaml.Node) *yaml.Node {
	for node != nil && node.Kind == yaml.AliasNode && node.Alias != nil {
		node = node.Alias
	}
	return node
}

func isNull(node *yaml.Node) bool {
	return node.Kind == yaml.ScalarNode && node.ShortTag() == "!!null"
}

// config.yaml is read again without this process: by the Android service
// starting on its own and by mihomo's own reload through the controller.
func writeConfigDocument(path string, document *yaml.Node) error {
	temporary, err := writeDocumentFile(filepath.Dir(path), ".config-*.yaml", document)
	if err != nil {
		return err
	}
	if err := os.Rename(temporary, path); err != nil {
		_ = os.Remove(temporary)
		return err
	}
	scheduleReclaimOwnership()
	return nil
}

func writeDocumentFile(dir, pattern string, document *yaml.Node) (string, error) {
	inlineAliases(document)
	file, err := os.CreateTemp(dir, pattern)
	if err != nil {
		return "", err
	}
	writer := bufio.NewWriterSize(file, 1<<20)
	err = errors.Join(
		encodeConfigMapping(writer, document.Content[0]),
		writer.Flush(),
		file.Close(),
		os.Chmod(file.Name(), 0o644),
	)
	if err != nil {
		_ = os.Remove(file.Name())
		return "", err
	}
	return file.Name(), nil
}

// One Encode call keeps every event it emitted until it returns, several times
// the size of a large profile, so a long top-level list goes out in slices.
const encodeSliceLength = 4096

// The mapping is drained as it is written, so the parse that follows does not
// share the heap with the whole tree.
func encodeConfigMapping(w io.Writer, mapping *yaml.Node) error {
	for i := 0; i+1 < len(mapping.Content); i += 2 {
		key, value := mapping.Content[i], mapping.Content[i+1]
		mapping.Content[i+1] = nil
		if value.Kind != yaml.SequenceNode || len(value.Content) <= encodeSliceLength {
			pair := &yaml.Node{Kind: yaml.MappingNode, Tag: "!!map", Content: []*yaml.Node{key, value}}
			if err := encodeYamlPiece(w, pair, nil); err != nil {
				return err
			}
			continue
		}
		if err := encodeYamlPiece(w, key, []byte(":\n")); err != nil {
			return err
		}
		for start := 0; start < len(value.Content); start += encodeSliceLength {
			items := value.Content[start:min(start+encodeSliceLength, len(value.Content))]
			slice := &yaml.Node{Kind: yaml.SequenceNode, Tag: "!!seq", Content: items}
			if err := encodeYamlPiece(w, slice, nil); err != nil {
				return err
			}
			clear(items)
		}
	}
	return nil
}

// Each piece is a document of its own; an end marker left between two of them
// would end config.yaml there.
func encodeYamlPiece(w io.Writer, node *yaml.Node, suffix []byte) error {
	var buffer bytes.Buffer
	encoder := yaml.NewEncoder(&buffer)
	encoder.SetIndent(2)
	if err := errors.Join(encoder.Encode(node), encoder.Close()); err != nil {
		return err
	}
	piece := bytes.TrimSuffix(buffer.Bytes(), []byte("...\n"))
	if suffix != nil {
		piece = append(bytes.TrimSuffix(piece, []byte("\n")), suffix...)
	}
	_, err := w.Write(piece)
	return err
}

// An anchor may sit in a section the overlay replaced, so every alias is
// written out in full, as the host's own encoder always did.
func inlineAliases(root *yaml.Node) {
	visited := map[*yaml.Node]struct{}{}
	var walk func(node *yaml.Node)
	walk = func(node *yaml.Node) {
		if _, seen := visited[node]; seen {
			return
		}
		if node.Anchor != "" {
			visited[node] = struct{}{}
			node.Anchor = ""
		}
		for i, child := range node.Content {
			child = resolveAlias(child)
			node.Content[i] = child
			walk(child)
		}
	}
	walk(root)
}
