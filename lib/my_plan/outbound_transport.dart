import 'package:collection/collection.dart';

const entryPlanIntentAuto = '@auto';
const entryPlanIntentDirect = '@direct';
const entryPlanIntentRelay = '@relay';

const kMyPlanXhttpPresets = <String>['auto', 'direct', 'relay', 'custom'];
const kMyPlanXhttpEndpointKinds = <String>[
  'relay_node',
  'direct_reality',
  'direct_tls',
  'cf',
];
const kMyPlanXhttpDownlinkKinds = <String>[
  'direct_reality',
  'direct_tls',
  'cf',
];
const kMyPlanXhttpAlpns = <String>['auto', 'h2', 'h3'];

String normalizeMyPlanXhttpPreset(Object? raw) {
  if (raw is String) {
    final val = raw.trim().toLowerCase();
    if (kMyPlanXhttpPresets.contains(val)) {
      return val;
    }
  }
  return 'auto';
}

String normalizeMyPlanXhttpEndpointKind(
  Object? raw, {
  String fallback = 'direct_tls',
}) {
  if (raw is String) {
    final val = raw.trim().toLowerCase();
    if (kMyPlanXhttpEndpointKinds.contains(val)) {
      return val;
    }
  }
  return fallback;
}

String normalizeMyPlanXhttpDownlinkKind(
  Object? raw, {
  String fallback = 'direct_tls',
}) {
  if (raw is String) {
    final val = raw.trim().toLowerCase();
    if (kMyPlanXhttpDownlinkKinds.contains(val)) {
      return val;
    }
  }
  return fallback;
}

String normalizeMyPlanXhttpAlpn(Object? raw) {
  if (raw is String) {
    final val = raw.trim().toLowerCase();
    if (kMyPlanXhttpAlpns.contains(val)) {
      return val;
    }
  }
  return 'auto';
}

const _relayUplinkListEq = ListEquality<MyPlanRelayUplinkOption>();

class MyPlanRelayUplinkOption {
  final String nodeId;
  final String name;
  final bool l4Ready;

  const MyPlanRelayUplinkOption({
    required this.nodeId,
    required this.name,
    this.l4Ready = false,
  });

  factory MyPlanRelayUplinkOption.fromJson(Map<String, Object?> json) {
    final rawId = json['node_id'] is String
        ? (json['node_id'] as String).trim()
        : '';
    final rawName = json['name'] is String
        ? (json['name'] as String).trim()
        : '';
    return MyPlanRelayUplinkOption(
      nodeId: rawId,
      name: rawName.isNotEmpty ? rawName : rawId,
      l4Ready: json['l4_ready'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'node_id': nodeId,
    'name': name,
    'l4_ready': l4Ready,
  };

  MyPlanRelayUplinkOption copyWith({
    String? nodeId,
    String? name,
    bool? l4Ready,
  }) {
    final nextId = (nodeId ?? this.nodeId).trim();
    final nextName = (name ?? this.name).trim();
    return MyPlanRelayUplinkOption(
      nodeId: nextId,
      name: nextName.isNotEmpty ? nextName : nextId,
      l4Ready: l4Ready ?? this.l4Ready,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanRelayUplinkOption &&
        other.nodeId == nodeId &&
        other.name == name &&
        other.l4Ready == l4Ready;
  }

  @override
  int get hashCode => Object.hash(nodeId, name, l4Ready);
}

class MyPlanNodeXhttpCapabilities {
  final bool hasReality;
  final bool hasDirectTls;
  final bool hasCf;
  final bool canRelayIngress;
  final String directDomain;
  final List<MyPlanRelayUplinkOption> availableRelayUplinks;

  const MyPlanNodeXhttpCapabilities({
    this.hasReality = false,
    this.hasDirectTls = false,
    this.hasCf = false,
    this.canRelayIngress = false,
    this.directDomain = '',
    this.availableRelayUplinks = const [],
  });

  bool get hasAnyXhttpDoor => hasReality || hasDirectTls || hasCf;

  bool get hasDirectDoor => hasReality || hasDirectTls;

  bool get hasRelayOption => availableRelayUplinks.isNotEmpty || hasCf;

  List<String> get availableDownlinkKinds => [
    if (hasReality) 'direct_reality',
    if (hasDirectTls) 'direct_tls',
    if (hasCf) 'cf',
  ];

  bool supportsDoorKind(String kind) => switch (kind) {
    'direct_reality' => hasReality,
    'direct_tls' => hasDirectTls,
    'cf' => hasCf,
    _ => false,
  };

  MyPlanRelayUplinkOption? relayUplinkById(String nodeId) {
    final target = nodeId.trim();
    if (target.isEmpty) return null;
    for (final uplink in availableRelayUplinks) {
      if (uplink.nodeId == target) return uplink;
    }
    return null;
  }

  MyPlanXhttpTransportEndpoint get defaultSingleEndpoint {
    final kind = availableDownlinkKinds.firstOrNull ?? 'direct_tls';
    return MyPlanXhttpTransportEndpoint(kind: kind);
  }

  MyPlanXhttpTransportEndpoint get defaultSplitUplinkEndpoint {
    final readyRelay = availableRelayUplinks
        .where((item) => item.l4Ready && item.nodeId.isNotEmpty)
        .firstOrNull;
    final anyRelay = availableRelayUplinks
        .where((item) => item.nodeId.isNotEmpty)
        .firstOrNull;
    final relay = readyRelay ?? anyRelay;
    if (relay != null) {
      return MyPlanXhttpTransportEndpoint(
        kind: 'relay_node',
        relayNodeId: relay.nodeId,
      );
    }
    return defaultSingleEndpoint;
  }

  String? validateXhttpTransport(
    MyPlanXhttpTransport? transport, {
    required bool zh,
  }) {
    if (transport == null) return null;
    if (!hasAnyXhttpDoor) {
      return zh ? '当前节点暂无可用 XHTTP 通道' : 'No XHTTP doors available.';
    }
    switch (transport.preset) {
      case 'auto':
        return null;
      case 'direct':
        return hasDirectDoor
            ? null
            : (zh ? '当前节点暂无直连通道' : 'No direct XHTTP door available.');
      case 'relay':
        return hasRelayOption
            ? null
            : (zh
                  ? '当前节点暂无中转或加速通道'
                  : 'No relay or Cloudflare option available.');
      case 'custom':
        if (!transport.split) {
          final endpoint = transport.downlink ?? transport.uplink;
          if (endpoint == null ||
              endpoint.kind == 'relay_node' ||
              !supportsDoorKind(endpoint.kind)) {
            return zh
                ? '原传输通道已不可用，请重新选择'
                : 'Selected XHTTP door is unavailable.';
          }
          return null;
        }
        final uplink = transport.uplink;
        if (uplink == null) {
          return zh ? '请选择上行入口' : 'Select an uplink entry.';
        }
        if (uplink.kind == 'relay_node') {
          if (relayUplinkById(uplink.relayNodeId) == null) {
            return zh
                ? '原上行中转节点已不可用，请重新选择'
                : 'Selected relay uplink is unavailable.';
          }
        } else if (!supportsDoorKind(uplink.kind)) {
          return zh
              ? '原上行入口已不可用，请重新选择'
              : 'Selected uplink door is unavailable.';
        }
        final downlink = transport.downlink;
        if (downlink == null ||
            downlink.kind == 'relay_node' ||
            !supportsDoorKind(downlink.kind)) {
          return zh
              ? '原下行出口已不可用，请重新选择'
              : 'Selected downlink door is unavailable.';
        }
        return null;
      default:
        return null;
    }
  }

  factory MyPlanNodeXhttpCapabilities.fromJson(Map<String, Object?> json) {
    final rawUplinks = json['available_relay_uplinks'];
    final uplinks = <MyPlanRelayUplinkOption>[
      if (rawUplinks is List)
        for (final item in rawUplinks)
          if (item is Map)
            MyPlanRelayUplinkOption.fromJson(Map<String, Object?>.from(item)),
    ];
    final rawDomain = json['direct_domain'];
    return MyPlanNodeXhttpCapabilities(
      hasReality: json['has_reality'] == true,
      hasDirectTls: json['has_direct_tls'] == true,
      hasCf: json['has_cf'] == true,
      canRelayIngress: json['can_relay_ingress'] == true,
      directDomain: rawDomain is String ? rawDomain.trim() : '',
      availableRelayUplinks: List.unmodifiable(uplinks),
    );
  }

  Map<String, Object?> toJson() => {
    'has_reality': hasReality,
    'has_direct_tls': hasDirectTls,
    'has_cf': hasCf,
    'can_relay_ingress': canRelayIngress,
    if (directDomain.isNotEmpty) 'direct_domain': directDomain,
    'available_relay_uplinks': [
      for (final uplink in availableRelayUplinks) uplink.toJson(),
    ],
  };

  MyPlanNodeXhttpCapabilities copyWith({
    bool? hasReality,
    bool? hasDirectTls,
    bool? hasCf,
    bool? canRelayIngress,
    String? directDomain,
    List<MyPlanRelayUplinkOption>? availableRelayUplinks,
  }) {
    return MyPlanNodeXhttpCapabilities(
      hasReality: hasReality ?? this.hasReality,
      hasDirectTls: hasDirectTls ?? this.hasDirectTls,
      hasCf: hasCf ?? this.hasCf,
      canRelayIngress: canRelayIngress ?? this.canRelayIngress,
      directDomain: (directDomain ?? this.directDomain).trim(),
      availableRelayUplinks: availableRelayUplinks != null
          ? List.unmodifiable(availableRelayUplinks)
          : this.availableRelayUplinks,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanNodeXhttpCapabilities &&
        other.hasReality == hasReality &&
        other.hasDirectTls == hasDirectTls &&
        other.hasCf == hasCf &&
        other.canRelayIngress == canRelayIngress &&
        other.directDomain == directDomain &&
        _relayUplinkListEq.equals(
          other.availableRelayUplinks,
          availableRelayUplinks,
        );
  }

  @override
  int get hashCode => Object.hash(
    hasReality,
    hasDirectTls,
    hasCf,
    canRelayIngress,
    directDomain,
    _relayUplinkListEq.hash(availableRelayUplinks),
  );
}

class MyPlanXhttpTransportEndpoint {
  final String kind;
  final String relayNodeId;
  final String alpn;

  const MyPlanXhttpTransportEndpoint({
    required this.kind,
    String relayNodeId = '',
    String alpn = 'auto',
  }) : relayNodeId = kind == 'relay_node' ? relayNodeId : '',
       alpn = (kind == 'direct_reality' || kind == 'relay_node') ? 'h2' : alpn;

  bool get locksToH2 => kind == 'direct_reality' || kind == 'relay_node';

  String get effectiveAlpn => locksToH2 ? 'h2' : normalizeMyPlanXhttpAlpn(alpn);

  factory MyPlanXhttpTransportEndpoint.fromJson(Map<String, Object?> json) {
    final kind = normalizeMyPlanXhttpEndpointKind(json['kind']);
    final relayNodeId = kind == 'relay_node' && json['relay_node_id'] is String
        ? (json['relay_node_id'] as String).trim()
        : '';
    final alpn = (kind == 'direct_reality' || kind == 'relay_node')
        ? 'h2'
        : normalizeMyPlanXhttpAlpn(json['alpn']);
    return MyPlanXhttpTransportEndpoint(
      kind: kind,
      relayNodeId: relayNodeId,
      alpn: alpn,
    );
  }

  Map<String, Object?> toJson() => {
    'kind': kind,
    if (kind == 'relay_node' && relayNodeId.isNotEmpty)
      'relay_node_id': relayNodeId,
    'alpn': effectiveAlpn,
  };

  MyPlanXhttpTransportEndpoint copyWith({
    String? kind,
    String? relayNodeId,
    String? alpn,
  }) {
    final nextKind = kind != null
        ? normalizeMyPlanXhttpEndpointKind(kind, fallback: this.kind)
        : this.kind;
    final nextRelayNodeId = nextKind == 'relay_node'
        ? (relayNodeId ?? this.relayNodeId).trim()
        : '';
    final nextAlpn = (nextKind == 'direct_reality' || nextKind == 'relay_node')
        ? 'h2'
        : normalizeMyPlanXhttpAlpn(alpn ?? this.alpn);
    return MyPlanXhttpTransportEndpoint(
      kind: nextKind,
      relayNodeId: nextRelayNodeId,
      alpn: nextAlpn,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanXhttpTransportEndpoint &&
        other.kind == kind &&
        other.relayNodeId == relayNodeId &&
        other.alpn == alpn;
  }

  @override
  int get hashCode => Object.hash(kind, relayNodeId, alpn);
}

class MyPlanXhttpTransport {
  final String preset;
  final bool split;
  final MyPlanXhttpTransportEndpoint? uplink;
  final MyPlanXhttpTransportEndpoint? downlink;

  const MyPlanXhttpTransport({
    this.preset = 'auto',
    this.split = false,
    this.uplink,
    this.downlink,
  });

  factory MyPlanXhttpTransport.preset(String preset) {
    final normalized = normalizeMyPlanXhttpPreset(preset);
    return MyPlanXhttpTransport(
      preset: normalized,
      split: false,
    );
  }

  factory MyPlanXhttpTransport.single({
    required String kind,
    String alpn = 'auto',
  }) {
    final endpoint = MyPlanXhttpTransportEndpoint(
      kind: normalizeMyPlanXhttpDownlinkKind(kind),
      alpn: normalizeMyPlanXhttpAlpn(alpn),
    );
    return MyPlanXhttpTransport(
      preset: 'custom',
      split: false,
      uplink: endpoint,
      downlink: endpoint,
    );
  }

  factory MyPlanXhttpTransport.split({
    required MyPlanXhttpTransportEndpoint uplink,
    required MyPlanXhttpTransportEndpoint downlink,
  }) {
    final safeDownlink = downlink.kind == 'relay_node'
        ? MyPlanXhttpTransportEndpoint(
            kind: 'direct_tls',
            alpn: downlink.effectiveAlpn,
          )
        : MyPlanXhttpTransportEndpoint(
            kind: normalizeMyPlanXhttpDownlinkKind(downlink.kind),
            alpn: downlink.effectiveAlpn,
          );
    return MyPlanXhttpTransport(
      preset: 'custom',
      split: true,
      uplink: uplink,
      downlink: safeDownlink,
    );
  }

  bool get isCustom => preset == 'custom';

  factory MyPlanXhttpTransport.fromJson(Map<String, Object?> json) {
    final rawUplink = json['uplink'];
    final rawDownlink = json['downlink'];
    final rawPreset = json['preset'];
    final preset = rawPreset is String && rawPreset.trim().isNotEmpty
        ? normalizeMyPlanXhttpPreset(rawPreset)
        : (rawUplink is Map || rawDownlink is Map || json['split'] == true
              ? 'custom'
              : 'auto');
    final split = preset == 'custom' && json['split'] == true;
    final uplink = rawUplink is Map
        ? MyPlanXhttpTransportEndpoint.fromJson(
            Map<String, Object?>.from(rawUplink),
          )
        : null;
    final downlink = rawDownlink is Map
        ? MyPlanXhttpTransportEndpoint.fromJson(
            Map<String, Object?>.from(rawDownlink),
          )
        : null;
    return MyPlanXhttpTransport(
      preset: preset,
      split: split,
      uplink: uplink,
      downlink: downlink,
    );
  }

  Map<String, Object?> toJson() => {
    'preset': preset,
    'split': split,
    if (uplink case final up?) 'uplink': up.toJson(),
    if (downlink case final down?) 'downlink': down.toJson(),
  };

  MyPlanXhttpTransport copyWith({
    String? preset,
    bool? split,
    MyPlanXhttpTransportEndpoint? uplink,
    bool clearUplink = false,
    MyPlanXhttpTransportEndpoint? downlink,
    bool clearDownlink = false,
  }) {
    final nextPreset = preset != null
        ? normalizeMyPlanXhttpPreset(preset)
        : this.preset;
    final nextSplit = nextPreset == 'custom' && (split ?? this.split);
    return MyPlanXhttpTransport(
      preset: nextPreset,
      split: nextSplit,
      uplink: clearUplink ? null : (uplink ?? this.uplink),
      downlink: clearDownlink ? null : (downlink ?? this.downlink),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanXhttpTransport &&
        other.preset == preset &&
        other.split == split &&
        other.uplink == uplink &&
        other.downlink == downlink;
  }

  @override
  int get hashCode => Object.hash(preset, split, uplink, downlink);
}

bool isEntryPlanIntent(String id) =>
    id == entryPlanIntentAuto ||
    id == entryPlanIntentDirect ||
    id == entryPlanIntentRelay;

String entryPlanCategory(MyPlanEntryPlan plan) =>
    plan.uploadSource == 'direct' && plan.downloadSource == 'direct'
    ? 'direct'
    : 'relay';

typedef MyPlanEntryPlan = ({
  String id,
  String label,
  String inboundId,
  String protocol,
  bool allowCustomSources,
  bool allowExternalRelay,
  String uploadSource,
  String downloadSource,
});

typedef MyPlanTransportSource = ({String planId, String address, int port});

typedef MyPlanTransportDirections = ({
  String inboundId,
  MyPlanTransportSource upload,
  MyPlanTransportSource download,
});

typedef MyPlanOutboundTransport = ({
  String planId,
  MyPlanTransportDirections? directions,
});

const followEntryPlan = (planId: '', directions: null);

MyPlanTransportSource planSource(String id) =>
    (planId: id, address: '', port: 0);

extension MyPlanEntrySources on List<MyPlanEntryPlan> {
  List<MyPlanEntryPlan> get customSources => [
    for (final plan in this)
      if (plan.protocol == 'xhttp' &&
          plan.allowCustomSources &&
          plan.inboundId.isNotEmpty)
        plan,
  ];

  String? validateTransport(
    MyPlanOutboundTransport choice, {
    required bool zh,
  }) {
    final directions = choice.directions;
    if (directions == null) {
      if (choice.planId.isEmpty) return null;
      if (choice.planId == entryPlanIntentAuto) {
        return isNotEmpty ? null : (zh ? '原方案已不可用，请重新选择' : 'Select an available plan.');
      }
      if (choice.planId == entryPlanIntentDirect) {
        return any((plan) => entryPlanCategory(plan) == 'direct')
            ? null
            : (zh ? '当前节点暂无直连方案' : 'No direct plan available.');
      }
      if (choice.planId == entryPlanIntentRelay) {
        return any((plan) => entryPlanCategory(plan) == 'relay')
            ? null
            : (zh ? '当前节点暂无中转方案' : 'No relay plan available.');
      }
      if (any((plan) => plan.id == choice.planId)) {
        return null;
      }
      return zh ? '原方案已不可用，请重新选择' : 'Select an available plan.';
    }
    final allowed = customSources.where(
      (plan) => plan.inboundId == directions.inboundId,
    );
    for (final source in [directions.upload, directions.download]) {
      if (source.planId.isNotEmpty) {
        if (allowed.any((plan) => plan.id == source.planId)) continue;
        return zh ? '原来源已不可用，请重新选择' : 'Select an available source.';
      }
      if (!allowed.any((plan) => plan.allowExternalRelay)) {
        return zh
            ? '此入站未开放自有中转'
            : 'Personal relays are unavailable for this inbound.';
      }
      if (source.address.isEmpty ||
          source.address.contains(RegExp(r'[\s/@?#]')) ||
          source.port < 1 ||
          source.port > 65535) {
        return zh ? '请填写中转地址和有效端口' : 'Enter a relay host and a valid port.';
      }
    }
    return null;
  }
}

MyPlanEntryPlan readEntryPlan(Map json) => (
  id: json['id'] as String,
  label: json['label'] as String? ?? json['id'] as String,
  inboundId: json['inbound_id'] as String? ?? '',
  protocol: json['protocol'] as String,
  allowCustomSources: json['allow_custom_sources'] == true,
  allowExternalRelay: json['allow_external_relay'] == true,
  uploadSource: json['upload_source'] as String? ?? '',
  downloadSource: json['download_source'] as String? ?? '',
);

Map<String, Object> describeEntryPlan(MyPlanEntryPlan plan) => {
  'id': plan.id,
  'label': plan.label,
  'inbound_id': plan.inboundId,
  'protocol': plan.protocol,
  'allow_custom_sources': plan.allowCustomSources,
  'allow_external_relay': plan.allowExternalRelay,
  'upload_source': plan.uploadSource,
  'download_source': plan.downloadSource,
};

MyPlanOutboundTransport readOutboundTransport(Map json) {
  final id = json['entry_plan_id'] as String? ?? '';
  final directions = json['xhttp_directions'] as Map?;
  if (directions == null) return (planId: id, directions: null);
  if (id.isNotEmpty) throw const FormatException('Conflicting entry choices');
  MyPlanTransportSource source(Map raw) {
    final plan = raw['plan_id'] as String? ?? '';
    if (plan.isNotEmpty) return planSource(plan);
    return (
      planId: '',
      address: raw['address'] as String,
      port: raw['port'] as int,
    );
  }

  return (
    planId: '',
    directions: (
      inboundId: directions['inbound_id'] as String,
      upload: source(directions['upload'] as Map),
      download: source(directions['download'] as Map),
    ),
  );
}

Map<String, Object> encodeOutboundTransport(MyPlanOutboundTransport transport) {
  Map<String, Object> source(MyPlanTransportSource value) =>
      value.planId.isNotEmpty
      ? {'plan_id': value.planId}
      : {'address': value.address, 'port': value.port};
  return {
    if (transport.directions case final directions?)
      'xhttp_directions': {
        'inbound_id': directions.inboundId,
        'upload': source(directions.upload),
        'download': source(directions.download),
      }
    else if (transport.planId.isNotEmpty)
      'entry_plan_id': transport.planId,
  };
}
