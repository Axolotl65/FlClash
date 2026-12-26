import 'package:flutter/widgets.dart';

import 'outbound_transport.dart';
import 'routing_sync.dart';

String formatMyPlanSceneLabel(String sceneKey) {
  return switch (sceneKey) {
    'AdBlock' => '广告拦截',
    'CN-Direct' => '国内网站',
    'AI-Anthropic' => 'Claude (Anthropic)',
    'AI-OpenAI' => 'OpenAI',
    'AI-Gemini' => 'Gemini',
    'AI-Others' => '其他 AI',
    'YouTube' => 'YouTube',
    'Google' => 'Google',
    'GitHub' => 'GitHub',
    'Academic' => '学术资源',
    'CDN' => 'CDN / 下载',
    'Telegram' => 'Telegram',
    'Social' => '社交平台',
    'Media' => '流媒体',
    'Games' => '游戏',
    _ => sceneKey,
  };
}

String formatMyPlanSceneActionLabel(String action) {
  return switch (action) {
    'inherit' => '跟随默认',
    'direct' => '系统直连',
    'reject' => '拒绝',
    'custom' => '指定节点配置',
    _ => action,
  };
}

String formatMyPlanProtocolLabel(String protocol) {
  return switch (protocol) {
    'auto' => '自动',
    'xhttp' => 'XHTTP',
    'xhttp-h3' => 'XHTTP-H3',
    'xhttp-cf' => 'XHTTP-CF',
    'mieru' => 'Mieru',
    _ => protocol.toUpperCase(),
  };
}

String formatMyPlanXhttpModeLabel(String mode, {bool isZh = true}) {
  return switch (mode.trim().toLowerCase()) {
    'local' => isZh ? '本节点直连' : 'Direct Local',
    'h3' => 'HTTP/3',
    'cf_cdn' => isZh ? 'CF 代理' : 'CF Proxy',
    'remote_host' => isZh ? '分离前门' : 'Split Front',
    _ => isZh ? '跟随节点默认' : 'Node Default',
  };
}

String formatMyPlanXhttpPresetLabel(String preset, {bool isZh = true}) {
  return switch (preset.trim().toLowerCase()) {
    'direct' => isZh ? '直连' : 'Direct',
    'relay' => isZh ? '中转' : 'Relay',
    'custom' => isZh ? '自定义' : 'Custom',
    _ => isZh ? '自动推荐' : 'Recommended',
  };
}

String formatMyPlanXhttpDoorLabel(String kind, {bool isZh = true}) {
  return switch (kind.trim().toLowerCase()) {
    'direct_reality' => isZh ? '直连 REALITY' : 'Direct REALITY',
    'direct_tls' => isZh ? '直连 TLS' : 'Direct TLS',
    'cf' => isZh ? 'Cloudflare 优选' : 'Cloudflare',
    _ => kind,
  };
}

String formatMyPlanXhttpAlpnShortLabel(String alpn, {bool isZh = true}) {
  return switch (alpn.trim().toLowerCase()) {
    'h2' => 'H2',
    'h3' => 'H3',
    _ => isZh ? '自动' : 'Auto',
  };
}

String formatMyPlanXhttpAlpnOptionLabel(String alpn, {bool isZh = true}) {
  return switch (alpn.trim().toLowerCase()) {
    'h2' => 'HTTP/2',
    'h3' => 'HTTP/3 (QUIC)',
    _ => isZh ? '自动（优先 H3）' : 'Auto (H3 first)',
  };
}

String formatMyPlanXhttpTransportSummary(
  MyPlanXhttpTransport transport, {
  MyPlanNodeXhttpCapabilities? capabilities,
  bool isZh = true,
}) {
  if (!transport.isCustom) {
    return formatMyPlanXhttpPresetLabel(transport.preset, isZh: isZh);
  }
  String formatEndpoint(
    MyPlanXhttpTransportEndpoint endpoint, {
    required bool isUplink,
  }) {
    if (isUplink && endpoint.kind == 'relay_node') {
      final relay = capabilities?.relayUplinkById(endpoint.relayNodeId);
      final name = relay?.name ?? endpoint.relayNodeId;
      final label = name.isNotEmpty
          ? name
          : (isZh ? '中转节点' : 'Relay');
      return isZh ? '$label 上行' : '$label up';
    }
    final door = formatMyPlanXhttpDoorLabel(endpoint.kind, isZh: isZh);
    final alpn = formatMyPlanXhttpAlpnShortLabel(
      endpoint.effectiveAlpn,
      isZh: isZh,
    );
    return '$door ($alpn)';
  }

  if (!transport.split) {
    final endpoint = transport.downlink ?? transport.uplink;
    if (endpoint == null) {
      return isZh ? '自定义' : 'Custom';
    }
    return formatEndpoint(endpoint, isUplink: false);
  }

  final parts = <String>[
    if (transport.uplink case final up?) formatEndpoint(up, isUplink: true),
    if (transport.downlink case final down?)
      formatEndpoint(down, isUplink: false),
  ];
  return parts.isEmpty ? (isZh ? '自定义' : 'Custom') : parts.join(' · ');
}

String formatMyPlanExitModeLabel(String exitMode) {
  return switch (exitMode) {
    'direct' => '使用入口节点出口',
    'warp' => 'CF WARP',
    'egress' => '其他出口节点',
    _ => exitMode,
  };
}

String formatMyPlanEntryKindLabel(String entryKind, {bool isZh = true}) {
  return switch (entryKind) {
    'external' => isZh ? '外部节点' : 'External',
    _ => isZh ? '托管节点' : 'Managed',
  };
}

String formatMyPlanExternalProtocolLabel(String protocol) {
  return switch (protocol.trim().toLowerCase()) {
    'vless' => 'VLESS',
    'vmess' => 'VMess',
    'trojan' => 'Trojan',
    'ss' => 'Shadowsocks',
    'hysteria2' => 'Hysteria2',
    'tuic' => 'TUIC',
    'wireguard' => 'WireGuard',
    'socks5' => 'SOCKS5',
    'http' => 'HTTP',
    _ => protocol.toUpperCase(),
  };
}

String formatMyPlanExternalNetworkOptionLabel(
  String network, {
  bool isZh = true,
}) {
  return switch (network.trim().toLowerCase()) {
    '' => isZh ? '默认' : 'Default',
    'tcp' => 'TCP',
    'ws' => 'WebSocket',
    'grpc' => 'gRPC',
    'xhttp' => 'XHTTP',
    'http' => 'HTTP',
    'h2' => 'HTTP/2',
    _ => network,
  };
}

String formatMyPlanVmessCipherOptionLabel(String cipher) {
  return switch (cipher.trim().toLowerCase()) {
    'auto' => 'auto',
    'aes-128-gcm' => 'aes-128-gcm',
    'chacha20-poly1305' => 'chacha20',
    'none' => 'none',
    'zero' => 'zero',
    _ => cipher,
  };
}

String formatMyPlanSsCipherOptionLabel(String cipher) {
  return switch (cipher.trim().toLowerCase()) {
    'aes-128-gcm' => 'aes-128-gcm',
    'aes-256-gcm' => 'aes-256-gcm',
    'chacha20-poly1305' => 'chacha20-poly',
    'chacha20-ietf-poly1305' => 'chacha20-ietf',
    'xchacha20-ietf-poly1305' => 'xchacha20',
    '2022-blake3-aes-128-gcm' => '2022-aes-128',
    '2022-blake3-aes-256-gcm' => '2022-aes-256',
    '2022-blake3-chacha20-poly1305' => '2022-chacha20',
    _ => cipher,
  };
}

String formatMyPlanHy2ObfsOptionLabel(String obfs, {bool isZh = true}) {
  return switch (obfs.trim().toLowerCase()) {
    'salamander' => 'salamander',
    _ => isZh ? '无' : 'None',
  };
}

String formatMyPlanTuicCcOptionLabel(String cc, {bool isZh = true}) {
  return switch (cc.trim().toLowerCase()) {
    '' => isZh ? '默认' : 'Default',
    'bbr' => 'BBR',
    'cubic' => 'Cubic',
    'new_reno' => 'NewReno',
    _ => cc,
  };
}

String formatMyPlanTuicUdpModeOptionLabel(String mode, {bool isZh = true}) {
  return switch (mode.trim().toLowerCase()) {
    '' => isZh ? '默认' : 'Default',
    'native' => 'Native',
    'quic' => 'QUIC',
    _ => mode,
  };
}

String formatMyPlanCustomRuleFormatLabel(String format) {
  return switch (format.trim().toLowerCase()) {
    'srs' => 'SRS',
    'mrs' => 'MRS',
    'list' => 'List',
    _ => format.toUpperCase(),
  };
}

String formatMyPlanCustomRuleBehaviorLabel(String behavior, {bool isZh = true}) {
  return switch (behavior.trim().toLowerCase()) {
    'domain' => isZh ? '域名' : 'Domain',
    'ipcidr' => 'IP/CIDR',
    'classical' => isZh ? '复合' : 'Classical',
    _ => behavior,
  };
}

String formatMyPlanParentGroupOptionLabel(String groupKey, {bool isZh = true}) {
  return switch (groupKey.trim()) {
    '' => isZh ? '默认分组' : 'Default',
    'ai' => isZh ? 'AI 策略' : 'AI Policies',
    'overseas' => isZh ? '其他境外' : 'Overseas',
    'basic_cn' => isZh ? '基础与国内直连' : 'Basic & CN',
    'ai_overseas' => isZh ? 'AI 策略' : 'AI Policies',
    'google_services' => isZh ? 'Google 服务' : 'Google',
    'work_dev' => isZh ? '工作与学术' : 'Work & Dev',
    'social_media' => isZh ? '流媒体与日常' : 'Media & Daily',
    'AdBlock' || 'CN-Direct' || 'YouTube' || 'Google' || 'GitHub' || 'Academic' || 'CDN' || 'Telegram' || 'Social' || 'Media' || 'Games' =>
      isZh ? formatMyPlanSceneLabel(groupKey.trim()) : groupKey.trim(),
    _ => groupKey,
  };
}

class MyPlanRoutingStrings {
  final bool isZh;

  const MyPlanRoutingStrings._({required this.isZh});

  String get globalSectionTitle => isZh
      ? '全局智能分流（一级，全设备同步）'
      : 'Global Smart Routing (Tier 1, Synced Across Devices)';

  String get globalEntryTitle => isZh ? '全局智能分流' : 'Global Smart Routing';

  String get globalScopeFooter => isZh
      ? '一级配置同步至云端面板，对 iOS、桌面端与移动端所有订阅生效'
      : 'Tier 1 settings sync to the cloud panel and apply to iOS, desktop, and mobile subscriptions.';

  String get globalScopeBanner => isZh
      ? '全局生效：此处的免代理、强制代理、隐私隔离与 AI 默认路由会同步到云端面板，对所有订阅设备生效'
      : 'Synced Globally: direct/proxy hosts, privacy isolation, and default AI routes saved here sync across all subscribed devices.';

  String globalSummary({
    required bool sshPort22Direct,
    required int directCount,
    int proxyCount = 0,
    required int customAiCount,
  }) {
    if (isZh) {
      final sshText = sshPort22Direct ? 'SSH 22 直连开启' : 'SSH 22 直连关闭';
      return '$sshText / 直连 $directCount 条 / 代理 $proxyCount 条 / AI 自定义 $customAiCount 项';
    }
    final sshText = sshPort22Direct ? 'SSH 22 direct on' : 'SSH 22 direct off';
    return '$sshText / $directCount direct / $proxyCount proxy / $customAiCount AI custom';
  }

  String get bypassManagedNodeIpsTitle =>
      isZh ? '节点服务器 IP 自动免代理' : 'Bypass Managed Node IPs';

  String get bypassManagedNodeIpsSubtitle => isZh
      ? '自动识别托管节点入口 IP 并跳过代理，防止回环与断连'
      : 'Automatically exempt managed node IPs from proxying';

  String get sshPort22DirectTitle =>
      isZh ? 'SSH 默认 22 端口直连' : 'Direct SSH Port 22';

  String get sshPort22DirectSubtitle =>
      isZh ? '所有设备的 22 端口流量默认直连' : 'Send port 22 traffic direct across devices';

  String get globalDirectEntriesTitle =>
      isZh ? '全局免代理主机 / 网段 / 端口' : 'Global Direct Hosts / CIDRs / Ports';

  String get globalProxyEntriesTitle =>
      isZh ? '全局强制代理主机 / 网段 / 端口' : 'Global Forced-Proxy Hosts / CIDRs / Ports';

  String get globalProxyEntriesHelper => isZh
      ? '优先级高于内置直连规则，命中后强制走主代理链路'
      : 'Overrides built-in direct rules and forces matching hosts via proxy.';

  String get advancedPrivacySectionTitle =>
      isZh ? '隐私与解析策略' : 'Privacy & Resolution';

  String get privacyPolicyFooter => isZh
      ? 'STUN 策略防止 WebRTC 泄漏真实公网 IP，GeoIP 降低海外域名泄漏风险，业务 IPv6 不影响客户端与节点间的 IPv6 传输。'
      : 'STUN policy prevents WebRTC IP leaks, GeoIP lowers DNS leak risk, and business IPv6 never blocks node IPv6 transport.';

  String get stunPolicyTitle =>
      isZh ? 'STUN / WebRTC 隔离' : 'STUN / WebRTC Policy';

  String get stunPolicyHelper => isZh
      ? '防止 WebRTC 泄漏真实公网 IP'
      : 'Controls UDP STUN probing to prevent IP leaks.';

  String stunPolicyLabel(String policy) => switch (policy) {
    'cn_direct_else_proxy' => isZh ? '仅国内直连' : 'CN Direct',
    'cn_direct_else_reject' => isZh ? '国内直连余拦截' : 'CN / Reject',
    'direct_all' => isZh ? '全部直连' : 'Direct All',
    _ => policy,
  };

  String get cnGeoipModeTitle =>
      isZh ? '国内 GeoIP 匹配' : 'CN GeoIP Match';

  String get cnGeoipModeHelper => isZh
      ? '降低海外域名泄漏风险'
      : 'Controls GEOIP,CN DNS resolution behavior.';

  String cnGeoipModeLabel(String mode) => switch (mode) {
    'standard' => isZh ? '标准模式' : 'Standard',
    'no_resolve' => isZh ? '免解析模式' : 'No-Resolve',
    'strict_geosite_only' => isZh ? '仅国内站点' : 'Geosite Only',
    _ => mode,
  };

  String get clientIpv6EnabledTitle =>
      isZh ? '业务流量 IPv6' : 'Business IPv6';

  String get clientIpv6EnabledHelper => isZh
      ? '不影响客户端与节点间的 IPv6 传输'
      : 'Does not affect IPv6 node transport.';

  String get privacyCheckIntervalTitle =>
      isZh ? '定期巡检周期' : 'Check Interval';

  String get privacyCheckIntervalHelper => isZh
      ? '按设定周期自动运行本地 DNS 与 STUN 巡检'
      : 'Automatically runs local DNS & STUN checks.';

  String privacyCheckIntervalLabel(int hours) => switch (hours) {
    0 => isZh ? '关闭' : 'Off',
    6 => isZh ? '每 6 小时' : 'Every 6h',
    24 => isZh ? '每 24 小时' : 'Every 24h',
    168 => isZh ? '每 7 天' : 'Every 7d',
    _ => isZh ? '每 $hours 小时' : 'Every ${hours}h',
  };

  String get privacyProbeSectionTitle =>
      isZh ? '隐私泄漏检测' : 'Privacy Diagnostics';

  String get privacyProbeRunNowButton => isZh ? '立即检测' : 'Run Check Now';

  String get privacyProbeRunningLabel => isZh ? '正在检测...' : 'Probing...';

  String get privacyProbeNeverRun => isZh
      ? '尚未执行本地检测，点击立即检测排查 DNS 与 STUN 泄漏'
      : 'No probe run yet. Run Check Now to inspect DNS and STUN isolation.';

  String get privacyProbeDomesticStunTitle =>
      isZh ? '国内 STUN（IPv4 对照）' : 'Domestic STUN (IPv4)';

  String get privacyProbeOverseasStunTitle =>
      isZh ? '海外 STUN（IPv4）' : 'Overseas STUN (IPv4)';

  String get privacyProbeOverseasIpv6StunTitle =>
      isZh ? '海外 STUN（IPv6）' : 'Overseas STUN (IPv6)';

  String get privacyProbeDnsTitle =>
      isZh ? '海外域名 DNS（IPv4 / IPv6）' : 'Overseas DNS (IPv4 / IPv6)';

  String get privacyProbeServerAuditTitle =>
      isZh ? '云端订阅审计' : 'Cloud Audit';

  String get privacyProbeLastCheckedTitle =>
      isZh ? '最近检测时间' : 'Last Checked';

  String get privacyProbeEditAdvancedEntries =>
      isZh ? '全局直连 / 代理与 AI 路由' : 'Global Direct / Proxy & AI Routes';

  String privacyStatusLabel(String status) => switch (status) {
    'pass' => isZh ? '通过' : 'Pass',
    'warn' => isZh ? '告警' : 'Warn',
    'fail' => isZh ? '异常泄漏' : 'Fail',
    'none' => isZh ? '未检测' : 'None',
    _ => status,
  };

  String get entriesHint => isZh
      ? '每行一条，支持 IP、CIDR、域名或 host:port（如 dev.example.com:2222）'
      : 'One per line: IP, CIDR, domain, or host:port (e.g. dev.example.com:2222)';

  String invalidEntryError(String entry) => isZh
      ? '规则条目格式无效：$entry'
      : 'Invalid host, CIDR, or host:port entry: $entry';

  String get globalAiSectionTitle => isZh ? 'AI 默认路由策略' : 'Default AI Routing';

  String aiSlotTitle(String slot) => switch (slot) {
    'anthropic' => 'Anthropic (Claude)',
    'openai' => 'OpenAI (ChatGPT / Codex)',
    'gemini' => 'Google Gemini',
    'others' => isZh ? '其他海外 AI' : 'Other AI Services',
    _ => slot,
  };

  String globalAiRouteLabel(String route, String Function(String) nodeNameOf) {
    return switch (route) {
      'follow_proxy' => isZh ? '默认代理' : 'Default Proxy',
      'direct' => isZh ? '系统直连' : 'Direct',
      'reject' => isZh ? '拦截' : 'Reject',
      _ when route.startsWith('node:') => nodeNameOf(route.substring(5)),
      _ => route,
    };
  }

  String get localSectionTitle => isZh ? '名单与本机分流' : 'Lists & Local Rules';

  String get localScopeFooter => isZh
      ? '本机规则与覆盖仅在当前客户端生效，不影响其他设备'
      : 'Local overrides and rules apply to this device only.';

  String get exclusivePortsScopeFooter => isZh
      ? '仅本机生效，监听 127.0.0.1 本地回环端口'
      : 'Local loopback 127.0.0.1 listeners';

  String get sshProcessDirectTitle =>
      isZh ? '终端 SSH 进程免代理' : 'Terminal SSH Process Direct';

  String get sshProcessDirectSubtitle =>
      isZh ? '仅本机 ssh / scp / sftp 直连' : 'Local ssh / scp / sftp direct';

  String get localRulesEntryTitle =>
      isZh ? '本机覆盖与 AI 规则' : 'Local Overrides & AI Rules';

  String localRulesSummary({
    required int aiOverrideCount,
    required int directCount,
    required int proxyCount,
  }) {
    if (aiOverrideCount == 0 && directCount == 0 && proxyCount == 0) {
      return isZh ? '全部跟随云端策略' : 'Following cloud routing';
    }
    if (isZh) {
      return 'AI 覆盖 $aiOverrideCount 项 / 本机直连 $directCount 条 / 强制代理 $proxyCount 条';
    }
    return '$aiOverrideCount AI overrides / $directCount direct / $proxyCount proxy';
  }

  String get localAiSectionTitle =>
      isZh ? 'AI 本机覆盖' : 'Local AI Overrides';

  String localAiModeLabel(String mode) => switch (mode) {
    'inherit' => isZh ? '跟随云端' : 'Inherit',
    'proxy' => isZh ? '本机代理' : 'Local Proxy',
    'direct' => isZh ? '强制直连' : 'Force Direct',
    'reject' => isZh ? '强制拦截' : 'Force Reject',
    _ => mode,
  };

  String get localDirectEntriesTitle =>
      isZh ? '本机附加免代理条目（直连）' : 'Local Direct Entries';

  String get localProxyEntriesTitle =>
      isZh ? '本机附加强制代理条目' : 'Local Proxy Entries';

  String get resetLocalOverrides =>
      isZh ? '重置本机 AI 覆盖与附加规则' : 'Reset Local Overrides & Rules';

  String get appRoutingEntryTitle =>
      isZh ? '应用三档分流' : 'Per-App 3-State Routing';

  String appRoutingSummary({
    required int directCount,
    required int globalCount,
  }) {
    if (directCount == 0 && globalCount == 0) {
      return isZh ? '所有应用跟随默认规则' : 'All apps follow default rules';
    }
    if (isZh) {
      return '固定直连 $directCount 个 / 固定全局 $globalCount 个';
    }
    return '$directCount direct / $globalCount global proxy';
  }

  String appRouteModeLabel(String mode) => switch (mode) {
    'rule' => isZh ? '跟随默认规则' : 'Follow Rules',
    'direct' => isZh ? '固定直连' : 'Direct',
    'global' => isZh ? '固定全局' : 'Global Proxy',
    _ => mode,
  };

  String get manualPackageSectionTitle =>
      isZh ? '手动添加应用包名' : 'Add Package Name Manually';

  String get manualPackageFieldTitle => isZh ? '应用包名' : 'Package Name';

  String get manualPackageHint => 'com.example.app';

  String invalidPackageError(String pkg) =>
      isZh ? '应用包名格式无效：$pkg' : 'Invalid Android package name: $pkg';

  String get vpnAccessConflictMessage => isZh
      ? '当前应用分流设置与系统默认 VPN 访问控制发生冲突，请先关闭默认 VPN 访问控制后再使用三档应用分流'
      : 'Current per-app routing conflicts with default VPN access control. Please disable default VPN access control before using 3-state app routing.';

  String get disableDefaultVpnAccessControl =>
      isZh ? '一键关闭默认 VPN 访问控制' : 'Disable Default VPN Access Control';

  String get portExceptionsEntryTitle =>
      isZh ? '端口例外规则' : 'Port Exception Rules';

  String portExceptionsSummary({
    required int globalDirectCount,
    required int directProxyCount,
  }) {
    if (globalDirectCount == 0 && directProxyCount == 0) {
      return isZh
          ? '未配置端口例外（点击展开）'
          : 'No port exceptions configured (tap to expand)';
    }
    if (isZh) {
      return '全局直连例外 $globalDirectCount 条 / 直连代理例外 $directProxyCount 条';
    }
    return '$globalDirectCount global-direct / $directProxyCount direct-proxy';
  }

  String get portGlobalDirectTitle =>
      isZh ? '全局代理端口直连例外 (17891 -> DIRECT)' : 'Global Port Direct Exceptions';

  String get portDirectProxyTitle =>
      isZh ? '直连端口代理例外 (17893 -> 代理)' : 'Direct Port Proxy Exceptions';

  String get portExceptionInputHint =>
      isZh ? '输入域名、IP/CIDR 或 geosite:cn' : 'Domain, IP/CIDR, or geosite:cn';

  String get portExceptionsEmpty => isZh ? '暂无例外' : 'No exceptions yet';

  String get androidGlobalOverrideTitle =>
      isZh ? '全局接管模式与例外' : 'Global Override & Exceptions';

  String androidGlobalOverrideSummary(
    String mode, {
    required int globalDirectCount,
    required int directProxyCount,
  }) {
    return switch (mode) {
      'global_with_exceptions' =>
        isZh
            ? '全局代理（含 $globalDirectCount 条直连例外）'
            : 'Global proxy ($globalDirectCount direct exceptions)',
      'direct_with_exceptions' =>
        isZh
            ? '全局直连（含 $directProxyCount 条代理例外）'
            : 'Global direct ($directProxyCount proxy exceptions)',
      _ => isZh ? '按规则分流（推荐）' : 'Rule mode (recommended)',
    };
  }

  String androidGlobalModeLabel(String mode) {
    return switch (mode) {
      'global_with_exceptions' => isZh ? '全局含例外' : 'Global + Exc',
      'direct_with_exceptions' => isZh ? '直连含例外' : 'Direct + Exc',
      _ => isZh ? '按规则分流' : 'Rule Mode',
    };
  }

  String get androidGlobalDirectExceptionsTitle =>
      isZh ? '全局代理直连例外' : 'Direct Exceptions for Global Proxy';

  String get androidDirectProxyExceptionsTitle =>
      isZh ? '全局直连代理例外' : 'Proxy Exceptions for Global Direct';

  String get androidExceptionEntriesHint => isZh
      ? '每行一条，支持域名、IP/CIDR、geosite:cn、geoip:cn'
      : 'One per line: domain, IP/CIDR, geosite:cn, or geoip:cn';

  String get syncExceptionsToggleTitle =>
      isZh ? '同步本地规则与端口例外' : 'Sync Port & Local Exceptions';

  String get syncExceptionsToggleSubtitle => isZh
      ? '开启后合并本机附加条目与专属端口例外规则'
      : 'Merge local override entries and port exceptions';

  String invalidExceptionError(String entry) =>
      isZh ? '例外规则格式无效：$entry' : 'Invalid exception rule: $entry';

  String get routingTreeTitle => isZh ? '分流概览' : 'Routing Overview';

  String get basicOverviewLabel => isZh ? '基础概览' : 'Basic Overview';

  String get advancedOverviewLabel => isZh ? '进阶概览' : 'Advanced Overview';

  String get primaryLineTitle => isZh ? '主用线路' : 'Primary Line';

  String get defaultOutboundTitle => isZh ? '默认出站配置' : 'Default Outbound';

  String get unassignedNodeLabel => isZh ? '未指定节点' : 'Unassigned';

  String get defaultChainTitle => isZh ? '默认出站' : 'Default Outbound';

  String get normalDefaultOverseasTitle =>
      isZh ? '默认海外流量' : 'Default Overseas Traffic';

  String get normalPrimaryNodeTitle => isZh ? '主用节点' : 'Primary Node';

  String get actionSectionTitle => isZh ? '分流动作' : 'Routing Action';

  String get specifyNodeTitle => isZh ? '指定节点' : 'Assign Node';

  String get entryNodeSectionTitle => isZh ? '入口节点' : 'Entry Node';

  String get exitModeSectionTitle => isZh ? '出口节点' : 'Exit Node';

  String get primaryExitNodeTitle => isZh ? '主出口节点' : 'Primary Exit';

  String get unavailableEntryHint => isZh
      ? '原入口已不可用，请重新选择入口'
      : 'The previous entry is unavailable. Choose another entry.';

  String get unavailableExitHint => isZh
      ? '原出口节点已不可用，请重新选择'
      : 'The previous exit is unavailable. Choose another exit.';

  String get unavailableBackupHint =>
      isZh ? '备用出口已不可用，请移除' : 'Remove the unavailable backup exit.';

  String get noEgressNodesHint =>
      isZh ? '暂无可用出口节点' : 'No egress-capable nodes available';

  String get noNodesHint => isZh ? '暂无可用节点' : 'No nodes available';

  String get saveRoutingTreeError =>
      isZh ? '保存分流策略失败，请稍后重试' : 'Failed to save routing tree';

  String get importSubscription => isZh ? '导入订阅' : 'Import';
  String get recheck => isZh ? '重新核对' : 'Check again';
  String get retryLocal => isZh ? '重试本机更新' : 'Retry locally';

  String syncStatus(MyPlanRoutingResult result) => switch (result) {
    MyPlanRoutingResult.unknown => isZh ? '云端保存结果未知' : 'Cloud save unconfirmed',
    MyPlanRoutingResult.different =>
      isZh
          ? '云端内容与提交不符，已显示云端版本'
          : 'Cloud settings differ. Showing the cloud version.',
    MyPlanRoutingResult.importNeeded =>
      isZh ? '云端已保存，本机尚未导入订阅' : 'Saved to cloud. Subscription not imported.',
    MyPlanRoutingResult.modified =>
      isZh ? '云端已保存，已保留本机修改' : 'Saved to cloud. Local edits preserved.',
    MyPlanRoutingResult.localFailed =>
      isZh ? '云端已保存，本机更新失败' : 'Saved to cloud. Local update failed.',
    MyPlanRoutingResult.updated =>
      isZh ? '云端已保存，本机配置已更新' : 'Saved to cloud. Local profile updated.',
    MyPlanRoutingResult.rejected => saveRoutingTreeError,
  };

  String get edgeAsEgressTag => isZh ? 'Edge 兼任' : 'Edge Egress';

  String formatExitNodeLabel(
    String name, {
    required bool isEdgeAsEgress,
  }) {
    if (!isEdgeAsEgress) {
      return name;
    }
    return isZh ? '$name (Edge 兼任)' : '$name (Edge Egress)';
  }

  String get egressFallbackToggleTitle =>
      isZh ? '启用备用出口' : 'Allow Egress Fallback';

  String get egressFallbackToggleSubtitle => isZh
      ? '主出口不可用时按顺序切换至备用出口'
      : 'Automatically switch to backup exits when primary egress is unavailable';

  String get egressFallbackLockedSubtitle => isZh
      ? '主出口不可用时停止连接'
      : 'Locked to primary exit without failing over to backup exits';

  String get failClosedBadge => 'Fail-Closed';

  String get anthropicFailClosedHint => isZh
      ? 'Claude (Anthropic) 默认关闭故障转移，避免多出口 IP 漂移风控'
      : 'Claude (Anthropic) disables fallback by default to prevent multi-IP switching';

  String get backupExitNodesTitle =>
      isZh ? '备用出口顺序' : 'Ordered Backup Exits';

  String get backupExitNodesEmptyHint => isZh
      ? '未指定时，按账号可用出口节点顺序切换'
      : 'If empty, automatically falls back across available egress nodes in order';

  String get addBackupExitTitle => isZh ? '添加备用出口' : 'Add Backup Exit';

  String get noMoreBackupExitsHint =>
      isZh ? '暂无更多可添加的备用出口节点' : 'No additional backup exit nodes available';

  String get chainEditorSheetTitleFallback =>
      isZh ? '分流配置' : 'Routing Configuration';

  String chainEditorSheetTitle(String scopeTitle) {
    if (!isZh) {
      return '$scopeTitle Routing';
    }
    return '$scopeTitle 分流策略';
  }

  String get openChainEditorButton =>
      isZh ? '选择指定节点配置' : 'Choose Outbound Config';

  String get nodeConfigsSectionTitle => isZh ? '节点配置' : 'Outbound Configs';

  String get addOutboundProfileButton =>
      isZh ? '添加节点配置' : 'Add Outbound Config';

  String get createOutboundProfileTitle =>
      isZh ? '添加节点配置' : 'Add Outbound Config';

  String get editOutboundProfileTitle =>
      isZh ? '编辑节点配置' : 'Edit Outbound Config';

  String get deleteOutboundProfileButton =>
      isZh ? '删除此节点配置' : 'Delete Outbound Config';

  String get outboundProfileNameTitle => isZh ? '配置名称' : 'Config Name';

  String get outboundProfileNameHint =>
      isZh ? '例如 东京 → 新加坡' : 'e.g. Tokyo → Singapore';

  String get setAsDefaultOutboundTitle =>
      isZh ? '设为默认主出站' : 'Set as Default Outbound';

  String get setAsDefaultOutboundSubtitle => isZh
      ? '所有「跟随默认」的分流场景都将使用此配置'
      : 'All scenes using Follow Default will route through this config';

  String get entryKindSectionTitle => isZh ? '入口类型' : 'Entry Type';

  String get externalEntrySectionTitle => isZh ? '外部入口节点' : 'External Entry';

  String get externalExitSectionTitle => isZh ? '外部出口节点' : 'External Exit';

  String get manageExternalNodesButton =>
      isZh ? '管理外部节点' : 'External Nodes';

  String get externalNodesTitle => isZh ? '外部自定义节点' : 'External Custom Nodes';

  String get addExternalNodeButton =>
      isZh ? '添加外部节点' : 'Add External Node';

  String get editExternalNodeTitle =>
      isZh ? '编辑外部节点' : 'Edit External Node';

  String get deleteExternalNodeButton =>
      isZh ? '删除外部节点' : 'Delete External Node';

  String get noExternalNodesHint => isZh
      ? '暂无外部自定义节点，可先添加后再选作入口或出口'
      : 'No external custom nodes yet';

  String get externalEntryExitHint => isZh
      ? '可使用入口节点出口或选择其他出口节点'
      : 'External entry nodes support direct exit or egress relay';

  String get externalEntryUnsupportedExitHint => isZh
      ? '外部节点入口不支持该出口方式'
      : 'Selected exit mode is not supported for external entries';

  String get nodeDoesNotSupportWarpHint => isZh
      ? '当前所选节点不支持 WARP 出口'
      : 'Selected node does not support WARP exit';

  String get externalHttpExitBlockedHint => isZh
      ? 'HTTP 外部入口无法承载 UDP/QUIC 协议，不可选择 Hysteria2 / TUIC / WireGuard / SS / SOCKS5 或托管出口节点'
      : 'HTTP external entry cannot chain into UDP/QUIC or managed egress exits';

  String get selectOutboundProfileTitle =>
      isZh ? '选择节点配置' : 'Select Outbound Config';

  String get noOutboundProfilesHint =>
      isZh ? '暂无可选节点配置，请先在节点侧添加' : 'No outbound configs available yet';

  String get anthropicAutoBlockedBadge =>
      isZh ? '已自动拦截' : 'Auto-Blocked';

  String get anthropicAutoBlockedBannerTitle => isZh
      ? 'Claude (Anthropic) 已触发防风控自动拦截'
      : 'Claude (Anthropic) Auto-Blocked for Safety';

  String get anthropicSafeStatusLabel =>
      isZh ? '安全保护生效中' : 'Safety Guard Active';

  String get externalNodeNameLabel => isZh ? '节点名称' : 'Node Name';

  String get externalNodeNameHint =>
      isZh ? '例如 Tokyo Hy2 / Home SOCKS5' : 'e.g. Tokyo Hy2 / Home SOCKS5';

  String get externalNodeProtocolLabel => isZh ? '协议' : 'Protocol';

  String get externalNodeServerLabel => isZh ? '服务器地址' : 'Server Host / IP';

  String get externalNodeServerHint =>
      isZh ? '域名或 IPv4 / IPv6 地址' : 'Domain or IPv4 / IPv6 address';

  String get externalNodePortLabel => isZh ? '端口' : 'Port';

  String get canActAsEgressTitle => isZh ? '可作为出口节点' : 'Allow as Egress Exit';

  String get canActAsEgressSubtitle => isZh
      ? '开启后可作为线路出站配置中的主出口或备用出口'
      : 'Allow selecting this external node as an egress or backup exit';

  String get externalCredentialsSectionTitle =>
      isZh ? '认证凭据（加密保存，不回显）' : 'Credentials (Encrypted, Never Echoed)';

  String get replaceCredentialsToggleTitle =>
      isZh ? '更新保存的认证凭据' : 'Replace Saved Credentials';

  String get replaceCredentialsToggleSubtitle => isZh
      ? '关闭时将保留服务器已加密存储的原有凭据'
      : 'Leave off to keep existing encrypted credentials on server';

  String externalCredentialSavedHint(String hint) => hint.isNotEmpty
      ? (isZh ? '已存凭据：$hint' : 'Saved: $hint')
      : (isZh ? '服务器已保存加密凭据' : 'Encrypted credentials saved');

  String get externalParamsSectionTitle => isZh ? '传输与协议参数' : 'Transport & Params';

  String get tlsEnabledTitle => isZh ? '启用 TLS' : 'Enable TLS';

  String get skipCertVerifyTitle =>
      isZh ? '跳过证书校验 (不建议)' : 'Skip Certificate Verify';

  String get externalEmptyTitle =>
      isZh ? '还没有外部自定义节点' : 'No External Nodes Yet';

  String get externalEmptySubtitle => isZh
      ? '支持添加 VLESS、VMess、Trojan、SS、Hysteria2、TUIC、WireGuard、SOCKS5、HTTP 并自由组合入口或出口'
      : 'Add custom nodes across 9 protocols to use as entry or egress';

  String get cloudRuleSetsSectionTitle =>
      isZh ? '云端自定义规则集' : 'Cloud Custom Rule Sets';

  String get cloudRuleSetsEmptyTitle =>
      isZh ? '暂未添加云端自定义规则集' : 'No Cloud Custom Rule Sets';

  String get cloudRuleSetsEmptySubtitle => isZh
      ? '添加远程 .srs / .mrs / .list 规则集后，可直接在概览页指定绑定到任意节点配置'
      : 'Add remote .srs / .mrs / .list rule sets and bind them to any outbound config';

  String get addCloudRuleSetButton =>
      isZh ? '添加云端规则集' : 'Add Cloud Rule Set';

  String get editCloudRuleSetTitle =>
      isZh ? '编辑云端规则集' : 'Edit Cloud Rule Set';

  String get deleteCloudRuleSetButton =>
      isZh ? '删除规则集' : 'Delete Rule Set';

  String get cloudRuleSetNameTitle => isZh ? '规则集名称' : 'Rule Set Name';

  String get cloudRuleSetNameHint =>
      isZh ? '例如 OpenAI 补充 / 公司内网' : 'e.g. Custom Dev / Work Domains';

  String get cloudRuleSetIdTitle => isZh ? '规则标识 ID' : 'Rule Group ID';

  String get cloudRuleSetIdHint =>
      isZh ? '字母数字或 - _，留空将自动生成' : 'Alphanumeric, - or _ (auto if empty)';

  String get cloudRuleSetUrlTitle => isZh ? '规则集地址 (HTTPS)' : 'Rule Set URL (HTTPS)';

  String get cloudRuleSetUrlHint =>
      'https://example.com/rules/custom.mrs';

  String get cloudRuleSetFormatTitle => isZh ? '文件格式' : 'Format';

  String get cloudRuleSetBehaviorTitle => isZh ? '匹配行为' : 'Behavior';

  String get cloudRuleSetParentGroupTitle => isZh ? '所属概览分组' : 'Overview Group';

  String get localRuleWorkbenchSectionTitle =>
      isZh ? '本机规则方案' : 'Local Rule Plans';

  String get outboundInUseDeleteHint => isZh
      ? '当前配置正被默认主出站或分流场景引用，请先切换引用后再删除'
      : 'This outbound config is still referenced and cannot be deleted yet';

  String get externalNodeInUseDeleteHint => isZh
      ? '该外部节点正被节点配置引用，请先在节点配置中解除引用后再删除'
      : 'External node is still referenced by an outbound profile';

  String get advancedGroupBasic => isZh ? '基础与国内直连' : 'Basic & CN';

  String get advancedGroupAi => isZh ? 'AI 策略' : 'AI Policies';

  String get advancedGroupGoogle => isZh ? 'Google 服务' : 'Google Services';

  String get advancedGroupWork => isZh ? '工作与学术' : 'Work & Academic';

  String get advancedGroupSocial =>
      isZh ? '流媒体与日常' : 'Streaming & Daily';

  String get advancedGroupCustomRules =>
      isZh ? '自定义规则集' : 'Custom Rule Groups';

  String get advancedGroupOther => isZh ? '其他策略' : 'Other Policies';

  String get mindmapColBasicScenes => isZh ? '核心场景' : 'Core Scenes';

  String get mindmapColSceneGroups => isZh ? '场景分组' : 'Scene Groups';

  String get mindmapColOutboundsPolicies =>
      isZh ? '节点与策略' : 'Outbounds & Policies';

  String get mindmapColEgressTargets => isZh ? '出口去向' : 'Exit Targets';
}

MyPlanRoutingStrings myPlanRoutingStrings(BuildContext context) {
  final languageCode = Localizations.maybeLocaleOf(context)?.languageCode ?? '';
  return MyPlanRoutingStrings._(isZh: languageCode.toLowerCase() == 'zh');
}
