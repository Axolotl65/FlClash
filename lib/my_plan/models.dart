import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

class MyPlanSummary {
  final String id;
  final String label;
  final int periodQuotaBytes;

  const MyPlanSummary({
    required this.id,
    required this.label,
    required this.periodQuotaBytes,
  });
}

class MyPlanSession {
  final Uri server;
  final String username;
  final String userAccessToken;
  final MyPlanSummary? plan;
  final bool totpEnabled;
  final bool mfaVerified;

  const MyPlanSession({
    required this.server,
    required this.username,
    required this.userAccessToken,
    required this.plan,
    this.totpEnabled = false,
    this.mfaVerified = false,
  });
}

class MyPlanMfaChallenge {
  final Uri server;
  final String username;
  final String challengeToken;
  final List<String> methods;

  const MyPlanMfaChallenge({
    required this.server,
    required this.username,
    required this.challengeToken,
    this.methods = const [],
  });

  bool get supportsRecoveryCode =>
      methods.isEmpty || methods.contains('recovery_code');

  @override
  String toString() =>
      'MyPlanMfaChallenge(server: $server, username: $username, methods: $methods)';
}

class MyPlanMfaRequiredException implements Exception {
  final MyPlanMfaChallenge challenge;

  const MyPlanMfaRequiredException(this.challenge);

  @override
  String toString() =>
      'MyPlanMfaRequiredException(methods: ${challenge.methods})';
}

enum MyPlanAuthFailureKind {
  invalidCredentials,
  invalidTotpCode,
  rateLimited,
  networkOrServer,
}

class MyPlanAuthException implements Exception {
  final MyPlanAuthFailureKind kind;
  final String? errorCode;
  final int? statusCode;

  const MyPlanAuthException({
    required this.kind,
    this.errorCode,
    this.statusCode,
  });

  @override
  String toString() =>
      'MyPlanAuthException(kind: $kind, statusCode: $statusCode, errorCode: $errorCode)';
}

class MyPlanUsage {
  final int periodUsedBillableBytes;
  final int? periodQuotaBillableBytes;
  final DateTime periodStart;
  final DateTime periodEnd;
  final String resetMode;
  final int? resetDay;
  final int edgeRawBytes;
  final int edgeBillableBytes;
  final int egressRawBytes;
  final int egressBillableBytes;

  const MyPlanUsage({
    required this.periodUsedBillableBytes,
    required this.periodQuotaBillableBytes,
    required this.periodStart,
    required this.periodEnd,
    required this.resetMode,
    required this.resetDay,
    this.edgeRawBytes = 0,
    this.edgeBillableBytes = 0,
    this.egressRawBytes = 0,
    this.egressBillableBytes = 0,
  });
}

enum MyPlanTrafficTier { normal, warn, danger }

abstract final class MyPlanTrafficThreshold {
  static const double warnPercent = 70.0;
  static const double dangerPercent = 90.0;

  static bool isProtectedState(String quotaProtectionState) {
    final normalized = quotaProtectionState.trim().toLowerCase();
    return normalized == 'throttled' || normalized == 'hard_protect';
  }

  static MyPlanTrafficTier tierOf({
    double? trafficPercent,
    String quotaProtectionState = '',
  }) {
    if (isProtectedState(quotaProtectionState)) {
      return MyPlanTrafficTier.danger;
    }
    if (trafficPercent != null && trafficPercent.isFinite) {
      if (trafficPercent >= dangerPercent) {
        return MyPlanTrafficTier.danger;
      }
      if (trafficPercent >= warnPercent) {
        return MyPlanTrafficTier.warn;
      }
    }
    return MyPlanTrafficTier.normal;
  }

  static MyPlanTrafficTier tierOfNode(MyPlanNodeSummary node) {
    return tierOf(
      trafficPercent: node.effectiveTrafficPercent,
      quotaProtectionState: node.quotaProtectionState,
    );
  }

  static Color colorForTier(MyPlanTrafficTier tier, ColorScheme cs) {
    return switch (tier) {
      MyPlanTrafficTier.normal => cs.onSurfaceVariant,
      MyPlanTrafficTier.warn => cs.warning,
      MyPlanTrafficTier.danger => cs.error,
    };
  }

  static Color colorFor(
    ColorScheme cs, {
    double? trafficPercent,
    String quotaProtectionState = '',
  }) {
    return colorForTier(
      tierOf(
        trafficPercent: trafficPercent,
        quotaProtectionState: quotaProtectionState,
      ),
      cs,
    );
  }

  static Color colorForNode(MyPlanNodeSummary node, ColorScheme cs) {
    return colorForTier(tierOfNode(node), cs);
  }

  static String? protectionLabel(
    String quotaProtectionState, {
    required bool isZh,
  }) {
    return switch (quotaProtectionState.trim().toLowerCase()) {
      'throttled' => isZh ? '限速' : 'Throttled',
      'hard_protect' => isZh ? '熔断' : 'Protected',
      _ => null,
    };
  }
}

class MyPlanNodeSummary {
  static const defaultBillingMultiplierMillis = 1000;

  final String nodeId;
  final String name;
  final String role;
  final String countryEmoji;
  final String healthSummary;
  final String statusText;
  final bool canActAsEntry;
  final bool canActAsEgress;
  final bool hasSocks5Egress;
  final bool supportsWarp;
  final double? recentPingMs;
  final int? bandwidthUsedBytes;
  final int? bandwidthQuotaBytes;
  final double? trafficPercent;
  final String quotaProtectionState;
  final int billingMultiplierMillis;

  const MyPlanNodeSummary({
    required this.nodeId,
    required this.name,
    required this.role,
    this.countryEmoji = '',
    required this.healthSummary,
    this.statusText = '',
    this.canActAsEntry = true,
    bool? canActAsEgress,
    this.hasSocks5Egress = false,
    this.supportsWarp = false,
    this.recentPingMs,
    this.bandwidthUsedBytes,
    this.bandwidthQuotaBytes,
    this.trafficPercent,
    this.quotaProtectionState = '',
    this.billingMultiplierMillis = defaultBillingMultiplierMillis,
  }) : canActAsEgress = canActAsEgress ?? role == 'egress';

  MyPlanNodeSummary copyWith({
    String? nodeId,
    String? name,
    String? role,
    String? countryEmoji,
    String? healthSummary,
    String? statusText,
    bool? canActAsEntry,
    bool? canActAsEgress,
    bool? hasSocks5Egress,
    bool? supportsWarp,
    double? recentPingMs,
    int? bandwidthUsedBytes,
    int? bandwidthQuotaBytes,
    double? trafficPercent,
    String? quotaProtectionState,
    int? billingMultiplierMillis,
  }) {
    return MyPlanNodeSummary(
      nodeId: nodeId ?? this.nodeId,
      name: name ?? this.name,
      role: role ?? this.role,
      countryEmoji: countryEmoji ?? this.countryEmoji,
      healthSummary: healthSummary ?? this.healthSummary,
      statusText: statusText ?? this.statusText,
      canActAsEntry: canActAsEntry ?? this.canActAsEntry,
      canActAsEgress: canActAsEgress ?? this.canActAsEgress,
      hasSocks5Egress: hasSocks5Egress ?? this.hasSocks5Egress,
      supportsWarp: supportsWarp ?? this.supportsWarp,
      recentPingMs: recentPingMs ?? this.recentPingMs,
      bandwidthUsedBytes: bandwidthUsedBytes ?? this.bandwidthUsedBytes,
      bandwidthQuotaBytes: bandwidthQuotaBytes ?? this.bandwidthQuotaBytes,
      trafficPercent: trafficPercent ?? this.trafficPercent,
      quotaProtectionState: quotaProtectionState ?? this.quotaProtectionState,
      billingMultiplierMillis:
          billingMultiplierMillis ?? this.billingMultiplierMillis,
    );
  }

  bool get isHealthy => healthSummary == 'good';

  String? get billingMultiplierLabel {
    if (billingMultiplierMillis == defaultBillingMultiplierMillis) {
      return null;
    }
    final multiplier =
        (billingMultiplierMillis / defaultBillingMultiplierMillis)
            .toStringAsFixed(3)
            .replaceFirst(RegExp(r'\.?0+$'), '');
    return '${multiplier}x';
  }

  bool get isEgressCapable => canActAsEgress;

  bool get isEdgeActingAsEgress =>
      role.trim().toLowerCase() != 'egress' && canActAsEgress;

  bool get isQuotaProtected =>
      MyPlanTrafficThreshold.isProtectedState(quotaProtectionState);

  String? protectionStatusLabel({required bool isZh}) =>
      MyPlanTrafficThreshold.protectionLabel(quotaProtectionState, isZh: isZh);

  double? get effectiveTrafficPercent {
    if (trafficPercent != null) {
      return trafficPercent;
    }
    final quota = bandwidthQuotaBytes;
    if (quota != null && quota > 0) {
      return ((bandwidthUsedBytes ?? 0) / quota * 100)
          .clamp(0.0, 100.0)
          .toDouble();
    }
    return null;
  }

  bool get hasTelemetry =>
      (recentPingMs != null && recentPingMs! > 0) ||
      effectiveTrafficPercent != null ||
      isQuotaProtected;

  String formatPingPart({required bool isZh}) {
    final pingStr = recentPingMs != null && recentPingMs! > 0
        ? '${recentPingMs!.round()} ms'
        : '--';
    return isZh ? '延迟 $pingStr' : 'Ping $pingStr';
  }

  String formatTrafficPart({required bool isZh}) {
    final pct = effectiveTrafficPercent;
    final trafficStr = pct != null
        ? '${pct >= 10 ? pct.toStringAsFixed(0) : pct.toStringAsFixed(1)}%'
        : '--';
    return isZh ? '流量 $trafficStr' : 'Traffic $trafficStr';
  }

  String formatTelemetrySummary({required bool isZh}) {
    return '${formatPingPart(isZh: isZh)} / ${formatTrafficPart(isZh: isZh)}';
  }
}

class MyPlanTrafficBreakdownProtocol {
  final String protocol;
  final int bytes;

  const MyPlanTrafficBreakdownProtocol({
    required this.protocol,
    this.bytes = 0,
  });

  factory MyPlanTrafficBreakdownProtocol.fromJson(Map<String, Object?> json) {
    return MyPlanTrafficBreakdownProtocol(
      protocol: _safeTrimmedString(json['protocol']),
      bytes: _safeNonNegativeInt(json['bytes']),
    );
  }

  Map<String, Object?> toJson() => {'protocol': protocol, 'bytes': bytes};

  @override
  bool operator ==(Object other) {
    return other is MyPlanTrafficBreakdownProtocol &&
        other.protocol == protocol &&
        other.bytes == bytes;
  }

  @override
  int get hashCode => Object.hash(protocol, bytes);
}

const _breakdownProtocolListEq =
    ListEquality<MyPlanTrafficBreakdownProtocol>();
const _breakdownSegmentListEq = ListEquality<MyPlanTrafficBreakdownSegment>();

class MyPlanTrafficBreakdownSegment {
  final String key;
  final String nodeId;
  final String label;
  final String kind;
  final int bytes;
  final double percent;
  final int uplinkBytes;
  final int downlinkBytes;
  final List<MyPlanTrafficBreakdownProtocol> protocols;

  const MyPlanTrafficBreakdownSegment({
    this.key = '',
    this.nodeId = '',
    this.label = '',
    this.kind = '',
    this.bytes = 0,
    this.percent = 0.0,
    this.uplinkBytes = 0,
    this.downlinkBytes = 0,
    this.protocols = const [],
  });

  factory MyPlanTrafficBreakdownSegment.fromJson(Map<String, Object?> json) {
    final key = _safeTrimmedString(json['key']);
    final nodeId = _safeTrimmedString(json['node_id']);
    final rawLabel = _safeTrimmedString(json['label']);
    final label = rawLabel.isNotEmpty
        ? rawLabel
        : (nodeId.isNotEmpty ? nodeId : key);
    final rawProtocols = json['protocols'];
    final parsedProtocols = <MyPlanTrafficBreakdownProtocol>[
      if (rawProtocols is List)
        for (final item in rawProtocols)
          if (item is Map)
            MyPlanTrafficBreakdownProtocol.fromJson(
              Map<String, Object?>.from(item),
            ),
    ];
    return MyPlanTrafficBreakdownSegment(
      key: key,
      nodeId: nodeId,
      label: label,
      kind: _safeTrimmedString(json['kind']),
      bytes: _safeNonNegativeInt(json['bytes']),
      percent: _safeNonNegativeDouble(json['percent']),
      uplinkBytes: _safeNonNegativeInt(json['uplink_bytes']),
      downlinkBytes: _safeNonNegativeInt(json['downlink_bytes']),
      protocols: List.unmodifiable(parsedProtocols),
    );
  }

  Map<String, Object?> toJson() => {
    'key': key,
    'node_id': nodeId,
    'label': label,
    'kind': kind,
    'bytes': bytes,
    'percent': percent,
    'uplink_bytes': uplinkBytes,
    'downlink_bytes': downlinkBytes,
    'protocols': [for (final item in protocols) item.toJson()],
  };

  @override
  bool operator ==(Object other) {
    return other is MyPlanTrafficBreakdownSegment &&
        other.key == key &&
        other.nodeId == nodeId &&
        other.label == label &&
        other.kind == kind &&
        other.bytes == bytes &&
        other.percent == percent &&
        other.uplinkBytes == uplinkBytes &&
        other.downlinkBytes == downlinkBytes &&
        _breakdownProtocolListEq.equals(other.protocols, protocols);
  }

  @override
  int get hashCode => Object.hash(
    key,
    nodeId,
    label,
    kind,
    bytes,
    percent,
    uplinkBytes,
    downlinkBytes,
    _breakdownProtocolListEq.hash(protocols),
  );
}

class MyPlanTrafficBreakdown {
  final DateTime? periodStart;
  final DateTime? periodEnd;
  final int? quotaBytes;
  final int usedBytes;
  final int? usedRawBytes;
  final bool isBillableWeighted;
  final int? remainingBytes;
  final double usedPercent;
  final List<MyPlanTrafficBreakdownSegment> segments;

  const MyPlanTrafficBreakdown({
    this.periodStart,
    this.periodEnd,
    this.quotaBytes,
    this.usedBytes = 0,
    this.usedRawBytes,
    this.isBillableWeighted = false,
    this.remainingBytes,
    this.usedPercent = 0.0,
    this.segments = const [],
  });

  bool get hasQuota => quotaBytes != null && quotaBytes! > 0;

  int get effectiveRemainingBytes {
    if (remainingBytes != null) {
      return remainingBytes! < 0 ? 0 : remainingBytes!;
    }
    if (!hasQuota) {
      return 0;
    }
    final diff = quotaBytes! - usedBytes;
    return diff < 0 ? 0 : diff;
  }

  double get effectiveUsedPercent {
    if (usedPercent > 0) {
      return usedPercent;
    }
    if (hasQuota) {
      return (usedBytes / quotaBytes! * 100).clamp(0.0, 100.0).toDouble();
    }
    return usedPercent;
  }

  factory MyPlanTrafficBreakdown.fromJson(Map<String, Object?> json) {
    final rawStart = json['period_start'];
    final rawEnd = json['period_end'];
    final quotaBytes = _safeNullableNonNegativeInt(json['quota_bytes']);
    final usedBytes = _safeNonNegativeInt(json['used_bytes']);
    final usedRawBytes = _safeNullableNonNegativeInt(json['used_raw_bytes']);
    final isBillableWeighted = json['is_billable_weighted'] == true;
    final remainingBytes = _safeNullableNonNegativeInt(json['remaining_bytes']);
    final rawUsedPercent = json['used_percent'];
    final parsedUsedPercent = rawUsedPercent is num && rawUsedPercent.isFinite
        ? _safeNonNegativeDouble(rawUsedPercent)
        : (quotaBytes != null && quotaBytes > 0
              ? (usedBytes / quotaBytes * 100).clamp(0.0, 100.0).toDouble()
              : 0.0);
    final rawSegments = json['segments'];
    final parsedSegments = <MyPlanTrafficBreakdownSegment>[
      if (rawSegments is List)
        for (final item in rawSegments)
          if (item is Map)
            MyPlanTrafficBreakdownSegment.fromJson(
              Map<String, Object?>.from(item),
            ),
    ];
    return MyPlanTrafficBreakdown(
      periodStart: rawStart is String ? DateTime.tryParse(rawStart.trim()) : null,
      periodEnd: rawEnd is String ? DateTime.tryParse(rawEnd.trim()) : null,
      quotaBytes: quotaBytes,
      usedBytes: usedBytes,
      usedRawBytes: usedRawBytes,
      isBillableWeighted: isBillableWeighted,
      remainingBytes: remainingBytes,
      usedPercent: parsedUsedPercent,
      segments: List.unmodifiable(parsedSegments),
    );
  }

  Map<String, Object?> toJson() => {
    if (periodStart != null) 'period_start': periodStart!.toUtc().toIso8601String(),
    if (periodEnd != null) 'period_end': periodEnd!.toUtc().toIso8601String(),
    'quota_bytes': quotaBytes,
    'used_bytes': usedBytes,
    if (usedRawBytes != null) 'used_raw_bytes': usedRawBytes,
    if (isBillableWeighted) 'is_billable_weighted': isBillableWeighted,
    'remaining_bytes': remainingBytes,
    'used_percent': usedPercent,
    'segments': [for (final item in segments) item.toJson()],
  };

  @override
  bool operator ==(Object other) {
    return other is MyPlanTrafficBreakdown &&
        other.periodStart == periodStart &&
        other.periodEnd == periodEnd &&
        other.quotaBytes == quotaBytes &&
        other.usedBytes == usedBytes &&
        other.usedRawBytes == usedRawBytes &&
        other.isBillableWeighted == isBillableWeighted &&
        other.remainingBytes == remainingBytes &&
        other.usedPercent == usedPercent &&
        _breakdownSegmentListEq.equals(other.segments, segments);
  }

  @override
  int get hashCode => Object.hash(
    periodStart,
    periodEnd,
    quotaBytes,
    usedBytes,
    usedRawBytes,
    isBillableWeighted,
    remainingBytes,
    usedPercent,
    _breakdownSegmentListEq.hash(segments),
  );
}

String _safeTrimmedString(Object? raw) => raw is String ? raw.trim() : '';

int _safeNonNegativeInt(Object? raw) {
  if (raw is int) {
    return raw < 0 ? 0 : raw;
  }
  if (raw is num && raw.isFinite) {
    final rounded = raw.round();
    return rounded < 0 ? 0 : rounded;
  }
  return 0;
}

int? _safeNullableNonNegativeInt(Object? raw) {
  if (raw == null) {
    return null;
  }
  if (raw is int) {
    return raw < 0 ? 0 : raw;
  }
  if (raw is num && raw.isFinite) {
    final rounded = raw.round();
    return rounded < 0 ? 0 : rounded;
  }
  return null;
}

double _safeNonNegativeDouble(Object? raw) {
  if (raw is num && raw.isFinite) {
    final value = raw.toDouble();
    return value < 0 ? 0.0 : value;
  }
  return 0.0;
}

class MyPlanDashboard {
  final MyPlanUsage usage;
  final Uri? mihomoSubscriptionUrl;
  final List<MyPlanNodeSummary> nodes;

  const MyPlanDashboard({
    required this.usage,
    required this.mihomoSubscriptionUrl,
    this.nodes = const [],
  });
}

class MyPlanWorkspacePreference {
  final String mappedUserId;
  final String workspaceMode;
  final String localRouterDnsMode;

  const MyPlanWorkspacePreference({
    required this.mappedUserId,
    required this.workspaceMode,
    required this.localRouterDnsMode,
  });

  bool get isAdvanced => workspaceMode == 'advanced';
  bool get isStrictDns => localRouterDnsMode == 'strict';
}

class MyPlanClientChain {
  final bool enabled;
  final String entryNodeId;
  final String entryPlanId;
  final String exitNodeId;
  final String exitPlanId;

  const MyPlanClientChain({
    required this.enabled,
    this.entryNodeId = '',
    this.entryPlanId = '',
    this.exitNodeId = '',
    this.exitPlanId = '',
  });
}

class MyPlanNodePlanOption {
  final String id;
  final String label;
  final String? userProtocol;
  final bool enabledForUsers;
  final bool selected;

  const MyPlanNodePlanOption({
    required this.id,
    required this.label,
    this.userProtocol,
    required this.enabledForUsers,
    required this.selected,
  });
}

class MyPlanNodePlans {
  final String nodeId;
  final String nodeName;
  final String role;
  final bool canActAsEntry;
  final bool canActAsEgress;
  final bool hasSocks5Egress;
  final String? fixedPlanId;
  final String? defaultPlanId;
  final bool followsDefault;
  final bool hasMissingPlans;
  final List<MyPlanNodePlanOption> plans;

  final List<MyPlanNodePlanOption> exitPlanOptions;

  List<MyPlanNodePlanOption> get availablePlans => [
    for (final plan in plans)
      if (plan.enabledForUsers &&
          (fixedPlanId == null || fixedPlanId == plan.id))
        plan,
  ];

  const MyPlanNodePlans({
    required this.nodeId,
    required this.nodeName,
    this.role = '',
    this.canActAsEntry = true,
    this.canActAsEgress = false,
    this.hasSocks5Egress = false,
    this.fixedPlanId,
    this.defaultPlanId,
    this.followsDefault = true,
    this.hasMissingPlans = false,
    this.exitPlanOptions = const [],
    required this.plans,
  });
}

class MyPlanRoutePreset {
  final String id;
  final String name;
  final int priority;
  final String outbound;

  const MyPlanRoutePreset({
    required this.id,
    required this.name,
    required this.priority,
    required this.outbound,
  });
}

class MyPlanRouteCapabilities {
  final String nodeId;
  final List<MyPlanRoutePreset> presets;
  final List<String> allowedEgresses;

  const MyPlanRouteCapabilities({
    required this.nodeId,
    required this.presets,
    required this.allowedEgresses,
  });
}

class MyPlanRouteChoice {
  final String nodeId;
  final String defaultEgress;
  final List<String> enabledPresets;

  const MyPlanRouteChoice({
    required this.nodeId,
    required this.defaultEgress,
    required this.enabledPresets,
  });
}

const myPlanAiSlotKeys = <String>['anthropic', 'openai', 'gemini', 'others'];

const defaultMyPlanGlobalAiRoutes = <String, String>{
  'anthropic': 'follow_proxy',
  'openai': 'follow_proxy',
  'gemini': 'follow_proxy',
  'others': 'follow_proxy',
};

const myPlanStunPolicies = <String>[
  'cn_direct_else_proxy',
  'cn_direct_else_reject',
  'direct_all',
];

const myPlanCnGeoipModes = <String>[
  'standard',
  'no_resolve',
  'strict_geosite_only',
];

const myPlanPrivacyCheckIntervals = <int>[0, 6, 24, 168];

const _smartListEq = ListEquality<String>();
const _smartMapEq = MapEquality<String, String>();
const _auditCheckListEq = ListEquality<MyPlanPrivacyAuditCheck>();

bool isValidMyPlanGlobalAiRoute(String value) {
  if (value == 'follow_proxy' || value == 'direct' || value == 'reject') {
    return true;
  }
  return value.startsWith('node:') && value.substring(5).trim().isNotEmpty;
}

class MyPlanSmartRouting {
  final bool bypassManagedNodeIps;
  final bool sshPort22Direct;
  final List<String> directEntries;
  final List<String> proxyEntries;
  final String stunPolicy;
  final String cnGeoipMode;
  final bool clientIpv6Enabled;
  final int privacyCheckIntervalHours;
  final Map<String, String> aiRoutes;
  final String? updatedAt;

  const MyPlanSmartRouting({
    this.bypassManagedNodeIps = true,
    this.sshPort22Direct = true,
    this.directEntries = const [],
    this.proxyEntries = const [],
    this.stunPolicy = 'cn_direct_else_proxy',
    this.cnGeoipMode = 'standard',
    this.clientIpv6Enabled = false,
    this.privacyCheckIntervalHours = 24,
    this.aiRoutes = defaultMyPlanGlobalAiRoutes,
    this.updatedAt,
  });

  static String normalizeStunPolicy(Object? raw) {
    if (raw is String && myPlanStunPolicies.contains(raw.trim())) {
      return raw.trim();
    }
    return 'cn_direct_else_proxy';
  }

  static String normalizeCnGeoipMode(Object? raw) {
    if (raw is String && myPlanCnGeoipModes.contains(raw.trim())) {
      return raw.trim();
    }
    return 'standard';
  }

  static int normalizePrivacyCheckIntervalHours(Object? raw) {
    if (raw is int && myPlanPrivacyCheckIntervals.contains(raw)) {
      return raw;
    }
    return 24;
  }

  static List<String> _cleanEntries(Object? raw) {
    if (raw is! List) {
      return const [];
    }
    final seen = <String>{};
    final out = <String>[];
    for (final item in raw) {
      if (item is String) {
        final trimmed = item.trim();
        if (trimmed.isNotEmpty && seen.add(trimmed)) {
          out.add(trimmed);
        }
      }
    }
    return List.unmodifiable(out);
  }

  factory MyPlanSmartRouting.fromJson(Map<String, Object?> value) {
    final rawAi = value['ai_routes'];
    final aiMap = rawAi is Map ? Map<String, Object?>.from(rawAi) : const {};
    final normalizedAi = <String, String>{
      for (final key in myPlanAiSlotKeys)
        key: switch (aiMap[key]) {
          final String route when isValidMyPlanGlobalAiRoute(route) => route,
          _ => 'follow_proxy',
        },
    };
    final rawUpdated = value['updated_at'];
    return MyPlanSmartRouting(
      bypassManagedNodeIps: value['bypass_managed_node_ips'] is bool
          ? value['bypass_managed_node_ips'] as bool
          : true,
      sshPort22Direct: value['ssh_port22_direct'] is bool
          ? value['ssh_port22_direct'] as bool
          : true,
      directEntries: _cleanEntries(value['direct_entries']),
      proxyEntries: _cleanEntries(value['proxy_entries']),
      stunPolicy: normalizeStunPolicy(value['stun_policy']),
      cnGeoipMode: normalizeCnGeoipMode(value['cn_geoip_mode']),
      clientIpv6Enabled: value['client_ipv6_enabled'] == true,
      privacyCheckIntervalHours: normalizePrivacyCheckIntervalHours(
        value['privacy_check_interval_hours'],
      ),
      aiRoutes: Map.unmodifiable(normalizedAi),
      updatedAt: rawUpdated is String && rawUpdated.trim().isNotEmpty
          ? rawUpdated.trim()
          : null,
    );
  }

  String aiRouteOf(String slot) {
    final raw = aiRoutes[slot];
    if (raw != null && isValidMyPlanGlobalAiRoute(raw)) {
      return raw;
    }
    return 'follow_proxy';
  }

  MyPlanSmartRouting copyWith({
    bool? bypassManagedNodeIps,
    bool? sshPort22Direct,
    List<String>? directEntries,
    List<String>? proxyEntries,
    String? stunPolicy,
    String? cnGeoipMode,
    bool? clientIpv6Enabled,
    int? privacyCheckIntervalHours,
    Map<String, String>? aiRoutes,
    String? updatedAt,
  }) {
    return MyPlanSmartRouting(
      bypassManagedNodeIps: bypassManagedNodeIps ?? this.bypassManagedNodeIps,
      sshPort22Direct: sshPort22Direct ?? this.sshPort22Direct,
      directEntries: directEntries != null
          ? List.unmodifiable(directEntries)
          : this.directEntries,
      proxyEntries: proxyEntries != null
          ? List.unmodifiable(proxyEntries)
          : this.proxyEntries,
      stunPolicy: stunPolicy != null
          ? normalizeStunPolicy(stunPolicy)
          : this.stunPolicy,
      cnGeoipMode: cnGeoipMode != null
          ? normalizeCnGeoipMode(cnGeoipMode)
          : this.cnGeoipMode,
      clientIpv6Enabled: clientIpv6Enabled ?? this.clientIpv6Enabled,
      privacyCheckIntervalHours: privacyCheckIntervalHours != null
          ? normalizePrivacyCheckIntervalHours(privacyCheckIntervalHours)
          : this.privacyCheckIntervalHours,
      aiRoutes: aiRoutes != null ? Map.unmodifiable(aiRoutes) : this.aiRoutes,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toPutJson() => {
    'bypass_managed_node_ips': bypassManagedNodeIps,
    'ssh_port22_direct': sshPort22Direct,
    'direct_entries': directEntries,
    'proxy_entries': proxyEntries,
    'stun_policy': stunPolicy,
    'cn_geoip_mode': cnGeoipMode,
    'client_ipv6_enabled': clientIpv6Enabled,
    'privacy_check_interval_hours': privacyCheckIntervalHours,
    'ai_routes': {for (final key in myPlanAiSlotKeys) key: aiRouteOf(key)},
  };

  Map<String, Object?> toJson() => {
    ...toPutJson(),
    if (updatedAt != null) 'updated_at': updatedAt,
  };

  @override
  bool operator ==(Object other) {
    return other is MyPlanSmartRouting &&
        other.bypassManagedNodeIps == bypassManagedNodeIps &&
        other.sshPort22Direct == sshPort22Direct &&
        _smartListEq.equals(other.directEntries, directEntries) &&
        _smartListEq.equals(other.proxyEntries, proxyEntries) &&
        other.stunPolicy == stunPolicy &&
        other.cnGeoipMode == cnGeoipMode &&
        other.clientIpv6Enabled == clientIpv6Enabled &&
        other.privacyCheckIntervalHours == privacyCheckIntervalHours &&
        _smartMapEq.equals(other.aiRoutes, aiRoutes) &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    bypassManagedNodeIps,
    sshPort22Direct,
    _smartListEq.hash(directEntries),
    _smartListEq.hash(proxyEntries),
    stunPolicy,
    cnGeoipMode,
    clientIpv6Enabled,
    privacyCheckIntervalHours,
    _smartMapEq.hash(aiRoutes),
    updatedAt,
  );
}

class MyPlanPrivacyAuditCheck {
  final String id;
  final String title;
  final String status;
  final String summary;
  final String detail;

  const MyPlanPrivacyAuditCheck({
    required this.id,
    required this.title,
    required this.status,
    required this.summary,
    this.detail = '',
  });

  factory MyPlanPrivacyAuditCheck.fromJson(Map<String, Object?> json) {
    return MyPlanPrivacyAuditCheck(
      id: json['id'] is String ? (json['id'] as String).trim() : '',
      title: json['title'] is String ? (json['title'] as String).trim() : '',
      status: json['status'] is String
          ? (json['status'] as String).trim()
          : 'warn',
      summary: json['summary'] is String
          ? (json['summary'] as String).trim()
          : '',
      detail: json['detail'] is String ? (json['detail'] as String).trim() : '',
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'status': status,
    'summary': summary,
    if (detail.isNotEmpty) 'detail': detail,
  };

  @override
  bool operator ==(Object other) {
    return other is MyPlanPrivacyAuditCheck &&
        other.id == id &&
        other.title == title &&
        other.status == status &&
        other.summary == summary &&
        other.detail == detail;
  }

  @override
  int get hashCode => Object.hash(id, title, status, summary, detail);
}

class MyPlanPrivacyAuditReport {
  final String id;
  final bool hasReport;
  final String overallStatus;
  final String? checkedAt;
  final int intervalHours;
  final bool hostedRulesReady;
  final bool clientIpv6Enabled;
  final String stunPolicy;
  final String cnGeoipMode;
  final int nodeCount;
  final List<MyPlanPrivacyAuditCheck> checks;

  const MyPlanPrivacyAuditReport({
    this.id = '',
    this.hasReport = false,
    this.overallStatus = 'none',
    this.checkedAt,
    this.intervalHours = 24,
    this.hostedRulesReady = false,
    this.clientIpv6Enabled = false,
    this.stunPolicy = 'cn_direct_else_proxy',
    this.cnGeoipMode = 'standard',
    this.nodeCount = 0,
    this.checks = const [],
  });

  factory MyPlanPrivacyAuditReport.fromJson(Map<String, Object?> json) {
    final rawChecks = json['checks'];
    final parsedChecks = <MyPlanPrivacyAuditCheck>[
      if (rawChecks is List)
        for (final item in rawChecks)
          if (item is Map)
            MyPlanPrivacyAuditCheck.fromJson(Map<String, Object?>.from(item)),
    ];
    final rawCheckedAt = json['checked_at'];
    return MyPlanPrivacyAuditReport(
      id: json['id'] is String ? (json['id'] as String).trim() : '',
      hasReport: json['has_report'] == true,
      overallStatus: json['overall_status'] is String
          ? (json['overall_status'] as String).trim()
          : 'none',
      checkedAt: rawCheckedAt is String && rawCheckedAt.trim().isNotEmpty
          ? rawCheckedAt.trim()
          : null,
      intervalHours: MyPlanSmartRouting.normalizePrivacyCheckIntervalHours(
        json['interval_hours'],
      ),
      hostedRulesReady: json['hosted_rules_ready'] == true,
      clientIpv6Enabled: json['client_ipv6_enabled'] == true,
      stunPolicy: MyPlanSmartRouting.normalizeStunPolicy(json['stun_policy']),
      cnGeoipMode: MyPlanSmartRouting.normalizeCnGeoipMode(json['cn_geoip_mode']),
      nodeCount: json['node_count'] is int ? json['node_count'] as int : 0,
      checks: List.unmodifiable(parsedChecks),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'has_report': hasReport,
    'overall_status': overallStatus,
    if (checkedAt != null) 'checked_at': checkedAt,
    'interval_hours': intervalHours,
    'hosted_rules_ready': hostedRulesReady,
    'client_ipv6_enabled': clientIpv6Enabled,
    'stun_policy': stunPolicy,
    'cn_geoip_mode': cnGeoipMode,
    'node_count': nodeCount,
    'checks': [for (final item in checks) item.toJson()],
  };

  @override
  bool operator ==(Object other) {
    return other is MyPlanPrivacyAuditReport &&
        other.id == id &&
        other.hasReport == hasReport &&
        other.overallStatus == overallStatus &&
        other.checkedAt == checkedAt &&
        other.intervalHours == intervalHours &&
        other.hostedRulesReady == hostedRulesReady &&
        other.clientIpv6Enabled == clientIpv6Enabled &&
        other.stunPolicy == stunPolicy &&
        other.cnGeoipMode == cnGeoipMode &&
        other.nodeCount == nodeCount &&
        _auditCheckListEq.equals(other.checks, checks);
  }

  @override
  int get hashCode => Object.hash(
    id,
    hasReport,
    overallStatus,
    checkedAt,
    intervalHours,
    hostedRulesReady,
    clientIpv6Enabled,
    stunPolicy,
    cnGeoipMode,
    nodeCount,
    _auditCheckListEq.hash(checks),
  );
}
