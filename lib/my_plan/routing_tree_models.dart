import 'package:collection/collection.dart';

import 'outbound_transport.dart';

const myPlanRoutingTreeSceneKeys = <String>[
  'AdBlock',
  'CN-Direct',
  'AI-Anthropic',
  'AI-OpenAI',
  'AI-Gemini',
  'AI-Others',
  'YouTube',
  'Google',
  'GitHub',
  'Academic',
  'CDN',
  'Telegram',
  'Social',
  'Media',
  'Games',
];

const myPlanLegacyIgnoredSceneKeys = <String>{'Apple', 'Microsoft'};

const myPlanNormalAiGroupScenes = <String>[
  'AI-Anthropic',
  'AI-OpenAI',
  'AI-Gemini',
  'AI-Others',
];

const myPlanNormalGoogleGroupScenes = <String>['YouTube', 'Google'];

const myPlanNormalWorkDevGroupScenes = <String>['GitHub', 'Academic', 'CDN'];

const myPlanNormalSocialMediaGroupScenes = <String>[
  'Telegram',
  'Social',
  'Media',
  'Games',
];

const myPlanNormalHiddenSceneKeys = <String>{
  'CN-Direct',
  'AI-Anthropic',
  'AI-OpenAI',
  'AI-Gemini',
  'AI-Others',
  'Google',
  'GitHub',
  'Academic',
  'Telegram',
  'Social',
  'Games',
};

const myPlanRoutingTreeSceneActions = <String>[
  'inherit',
  'custom',
  'direct',
  'reject',
];

const myPlanRoutingTreeSimpleActions = <String>[
  'inherit',
  'direct',
  'reject',
];

const myPlanRoutingTreeProtocols = <String>[
  'auto',
  'xhttp',
  'xhttp-h3',
  'xhttp-cf',
  'mieru',
];

const kMyPlanOutboundXhttpModes = <String>[
  'default',
  'local',
  'h3',
  'cf_cdn',
  'remote_host',
];

const myPlanOutboundXhttpModes = <String>[
  '',
  ...kMyPlanOutboundXhttpModes,
];

const myPlanRoutingTreeExitModes = <String>[
  'direct',
  'warp',
  'egress',
];

const myPlanOutboundEntryKinds = <String>[
  'managed',
  'external',
];

const myPlanExternalProtocols = <String>[
  'vless',
  'vmess',
  'trojan',
  'ss',
  'hysteria2',
  'tuic',
  'wireguard',
  'socks5',
  'http',
];

const myPlanExternalUdpRelayProtocols = <String>{
  'hysteria2',
  'tuic',
  'wireguard',
  'ss',
  'socks5',
};

const myPlanExternalVlessNetworks = <String>[
  '',
  'tcp',
  'ws',
  'grpc',
  'xhttp',
  'http',
  'h2',
];

const myPlanExternalVmessNetworks = <String>[
  '',
  'tcp',
  'ws',
  'grpc',
  'http',
  'h2',
];

const myPlanExternalTrojanNetworks = <String>[
  '',
  'tcp',
  'ws',
  'grpc',
];

const myPlanExternalVmessCiphers = <String>[
  'auto',
  'aes-128-gcm',
  'chacha20-poly1305',
  'none',
  'zero',
];

const myPlanExternalSsCiphers = <String>[
  'aes-128-gcm',
  'aes-256-gcm',
  'chacha20-ietf-poly1305',
  'xchacha20-ietf-poly1305',
  '2022-blake3-aes-128-gcm',
  '2022-blake3-aes-256-gcm',
  '2022-blake3-chacha20-poly1305',
];

const myPlanExternalHy2ObfsModes = <String>['', 'salamander'];

const myPlanExternalTuicCongestionControllers = <String>[
  '',
  'bbr',
  'cubic',
  'new_reno',
];

const myPlanExternalTuicUdpRelayModes = <String>['', 'native', 'quic'];

const myPlanCustomRuleFormats = <String>['srs', 'mrs', 'list'];

const myPlanCustomRuleBehaviors = <String>['domain', 'ipcidr', 'classical'];

const myPlanCustomRuleParentGroups = <String>[
  '',
  'ai',
  'overseas',
  'AdBlock',
  'CN-Direct',
  'YouTube',
  'Google',
  'GitHub',
  'Academic',
  'CDN',
  'Telegram',
  'Social',
  'Media',
  'Games',
];

const myPlanCfPolicyModes = <String>[
  'off',
  'opt_in',
  'force_global',
];

final _idRegex = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$');
final _forbiddenRuleCharsRegex = RegExp(r'[,\s\u0000-\u001F\u007F-\u009F]');

bool isValidMyPlanResourceId(String value) => _idRegex.hasMatch(value.trim());

String inferMyPlanCustomRuleFormat(String rawUrl) {
  final lower = rawUrl.trim().toLowerCase().split('?').first;
  if (lower.endsWith('.mrs')) {
    return 'mrs';
  }
  if (lower.endsWith('.list') ||
      lower.endsWith('.txt') ||
      lower.endsWith('.conf')) {
    return 'list';
  }
  return 'srs';
}

const _stringListEq = ListEquality<String>();
const _stringMapEq = MapEquality<String, String>();
const _sceneMapEq = MapEquality<String, MyPlanSceneRoute>();
const _customRuleGroupListEq = ListEquality<MyPlanCustomRuleGroup>();
const _nodeOptionListEq = ListEquality<MyPlanRoutingTreeNodeOption>();
const _outboundProfileListEq = ListEquality<MyPlanOutboundProfile>();
const _fallbackExitListEq = ListEquality<MyPlanFallbackExitRef>();
const _externalNodeListEq = ListEquality<MyPlanExternalNode>();

String normalizeMyPlanRoutingProtocol(Object? raw) {
  if (raw is String && myPlanRoutingTreeProtocols.contains(raw.trim())) {
    return raw.trim();
  }
  return 'auto';
}

bool isMyPlanXhttpProtocol(String protocol) {
  final normalized = protocol.trim().toLowerCase();
  return normalized == 'xhttp' ||
      normalized == 'xhttp-h3' ||
      normalized == 'xhttp-cf';
}

String normalizeMyPlanOutboundXhttpMode(Object? raw) {
  if (raw is String) {
    final val = raw.trim().toLowerCase();
    if (myPlanOutboundXhttpModes.contains(val)) {
      return val;
    }
  }
  return '';
}

({String protocol, String xhttpMode}) normalizeMyPlanOutboundDraftTransport({
  required Object? protocol,
  required Object? xhttpMode,
}) {
  final normalizedProtocol = normalizeMyPlanRoutingProtocol(protocol);
  if (normalizedProtocol == 'xhttp-h3') {
    return (protocol: 'xhttp', xhttpMode: 'h3');
  }
  if (normalizedProtocol == 'xhttp-cf') {
    return (protocol: 'xhttp', xhttpMode: 'cf_cdn');
  }
  if (normalizedProtocol == 'xhttp') {
    return (
      protocol: 'xhttp',
      xhttpMode: normalizeMyPlanOutboundXhttpMode(xhttpMode),
    );
  }
  return (protocol: normalizedProtocol, xhttpMode: '');
}

String normalizeMyPlanRoutingExitMode(Object? raw) {
  if (raw is String && myPlanRoutingTreeExitModes.contains(raw.trim())) {
    return raw.trim();
  }
  return 'direct';
}

String normalizeMyPlanOutboundEntryKind(Object? raw) {
  if (raw is String) {
    final val = raw.trim().toLowerCase();
    if (val == 'managed' || val == 'external') {
      return val;
    }
  }
  return 'managed';
}

MyPlanSceneRoute defaultMyPlanSceneRouteForKey(String sceneKey) {
  return switch (sceneKey) {
    'AdBlock' => const MyPlanSceneRoute(action: 'reject'),
    'CN-Direct' => const MyPlanSceneRoute(action: 'direct'),
    _ => const MyPlanSceneRoute(),
  };
}

class MyPlanCfPolicy {
  final String effectiveMode;
  final String globalMode;
  final Map<String, String> nodeModes;
  final List<String> customCfCidrs;

  const MyPlanCfPolicy({
    this.effectiveMode = 'off',
    this.globalMode = 'off',
    this.nodeModes = const {},
    this.customCfCidrs = const [],
  });

  bool get isSelectable =>
      effectiveMode == 'opt_in' || effectiveMode == 'force_global';

  bool get isForcedGlobal => effectiveMode == 'force_global';

  static String normalizeMode(Object? raw) {
    if (raw is String && myPlanCfPolicyModes.contains(raw.trim())) {
      return raw.trim();
    }
    return 'off';
  }

  static List<String> _cleanCidrs(Object? raw) {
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

  factory MyPlanCfPolicy.fromJson(Map<String, Object?> json) {
    final rawNodeModes = json['node_modes'];
    final cleanedNodeModes = <String, String>{};
    if (rawNodeModes is Map) {
      for (final entry in rawNodeModes.entries) {
        if (entry.key is String && entry.value is String) {
          final k = (entry.key as String).trim();
          final v = normalizeMode(entry.value);
          if (k.isNotEmpty) {
            cleanedNodeModes[k] = v;
          }
        }
      }
    }
    return MyPlanCfPolicy(
      effectiveMode: normalizeMode(json['effective_mode']),
      globalMode: normalizeMode(json['global_mode']),
      nodeModes: Map.unmodifiable(cleanedNodeModes),
      customCfCidrs: _cleanCidrs(json['custom_cidrs'] ?? json['custom_cf_cidrs']),
    );
  }

  Map<String, Object?> toJson() => {
    'effective_mode': effectiveMode,
    'global_mode': globalMode,
    'node_modes': nodeModes,
    if (customCfCidrs.isNotEmpty) 'custom_cidrs': customCfCidrs,
  };

  MyPlanCfPolicy copyWith({
    String? effectiveMode,
    String? globalMode,
    Map<String, String>? nodeModes,
    List<String>? customCfCidrs,
  }) {
    return MyPlanCfPolicy(
      effectiveMode: effectiveMode != null
          ? normalizeMode(effectiveMode)
          : this.effectiveMode,
      globalMode: globalMode != null
          ? normalizeMode(globalMode)
          : this.globalMode,
      nodeModes: nodeModes != null
          ? Map.unmodifiable(nodeModes)
          : this.nodeModes,
      customCfCidrs: customCfCidrs != null
          ? _cleanCidrs(customCfCidrs)
          : this.customCfCidrs,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanCfPolicy &&
        other.effectiveMode == effectiveMode &&
        other.globalMode == globalMode &&
        _stringMapEq.equals(other.nodeModes, nodeModes) &&
        _stringListEq.equals(other.customCfCidrs, customCfCidrs);
  }

  @override
  int get hashCode => Object.hash(
    effectiveMode,
    globalMode,
    _stringMapEq.hash(nodeModes),
    _stringListEq.hash(customCfCidrs),
  );
}

class MyPlanExternalNodeParams {
  final String network;
  final String path;
  final String host;
  final String sni;
  final bool? tls;
  final bool skipCertVerify;
  final List<String> alpn;
  final String fingerprint;
  final String flow;
  final int alterId;
  final String cipher;
  final String wgAddress;
  final int wgMtu;
  final String wgPublicKey;
  final int hy2UpMbps;
  final int hy2DownMbps;
  final String hy2Obfs;
  final String congestionController;
  final String udpRelayMode;
  final String realityPublicKey;
  final String realityShortId;

  const MyPlanExternalNodeParams({
    this.network = '',
    this.path = '',
    this.host = '',
    this.sni = '',
    this.tls,
    this.skipCertVerify = false,
    this.alpn = const [],
    this.fingerprint = '',
    this.flow = '',
    this.alterId = 0,
    this.cipher = '',
    this.wgAddress = '',
    this.wgMtu = 0,
    this.wgPublicKey = '',
    this.hy2UpMbps = 0,
    this.hy2DownMbps = 0,
    this.hy2Obfs = '',
    this.congestionController = '',
    this.udpRelayMode = '',
    this.realityPublicKey = '',
    this.realityShortId = '',
  });

  static String _str(Object? raw) => raw is String ? raw.trim() : '';

  static int _int(Object? raw) => raw is int ? raw : 0;

  factory MyPlanExternalNodeParams.fromJson(Map<String, Object?> json) {
    final rawAlpn = json['alpn'];
    final alpnList = <String>[
      if (rawAlpn is List)
        for (final item in rawAlpn)
          if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
    return MyPlanExternalNodeParams(
      network: _str(json['network']).toLowerCase(),
      path: _str(json['path']),
      host: _str(json['host']),
      sni: _str(json['sni']),
      tls: json['tls'] is bool ? json['tls'] as bool : null,
      skipCertVerify: json['skip_cert_verify'] == true,
      alpn: List.unmodifiable(alpnList),
      fingerprint: _str(json['fingerprint']),
      flow: _str(json['flow']),
      alterId: _int(json['alter_id']),
      cipher: _str(json['cipher']),
      wgAddress: _str(json['wg_address']),
      wgMtu: _int(json['wg_mtu']),
      wgPublicKey: _str(json['wg_public_key']),
      hy2UpMbps: _int(json['hy2_up_mbps']),
      hy2DownMbps: _int(json['hy2_down_mbps']),
      hy2Obfs: _str(json['hy2_obfs']).toLowerCase(),
      congestionController: _str(json['congestion_controller']).toLowerCase(),
      udpRelayMode: _str(json['udp_relay_mode']).toLowerCase(),
      realityPublicKey: _str(json['reality_public_key']),
      realityShortId: _str(json['reality_short_id']),
    );
  }

  Map<String, Object?> toJson() => {
    if (network.isNotEmpty) 'network': network,
    if (path.isNotEmpty) 'path': path,
    if (host.isNotEmpty) 'host': host,
    if (sni.isNotEmpty) 'sni': sni,
    if (tls != null) 'tls': tls,
    if (skipCertVerify) 'skip_cert_verify': skipCertVerify,
    if (alpn.isNotEmpty) 'alpn': alpn,
    if (fingerprint.isNotEmpty) 'fingerprint': fingerprint,
    if (flow.isNotEmpty) 'flow': flow,
    if (alterId != 0) 'alter_id': alterId,
    if (cipher.isNotEmpty) 'cipher': cipher,
    if (wgAddress.isNotEmpty) 'wg_address': wgAddress,
    if (wgMtu != 0) 'wg_mtu': wgMtu,
    if (wgPublicKey.isNotEmpty) 'wg_public_key': wgPublicKey,
    if (hy2UpMbps != 0) 'hy2_up_mbps': hy2UpMbps,
    if (hy2DownMbps != 0) 'hy2_down_mbps': hy2DownMbps,
    if (hy2Obfs.isNotEmpty) 'hy2_obfs': hy2Obfs,
    if (congestionController.isNotEmpty)
      'congestion_controller': congestionController,
    if (udpRelayMode.isNotEmpty) 'udp_relay_mode': udpRelayMode,
    if (realityPublicKey.isNotEmpty) 'reality_public_key': realityPublicKey,
    if (realityShortId.isNotEmpty) 'reality_short_id': realityShortId,
  };

  MyPlanExternalNodeParams copyWith({
    String? network,
    String? path,
    String? host,
    String? sni,
    bool? tls,
    bool clearTls = false,
    bool? skipCertVerify,
    List<String>? alpn,
    String? fingerprint,
    String? flow,
    int? alterId,
    String? cipher,
    String? wgAddress,
    int? wgMtu,
    String? wgPublicKey,
    int? hy2UpMbps,
    int? hy2DownMbps,
    String? hy2Obfs,
    String? congestionController,
    String? udpRelayMode,
    String? realityPublicKey,
    String? realityShortId,
  }) {
    return MyPlanExternalNodeParams(
      network: (network ?? this.network).trim().toLowerCase(),
      path: (path ?? this.path).trim(),
      host: (host ?? this.host).trim(),
      sni: (sni ?? this.sni).trim(),
      tls: clearTls ? null : (tls ?? this.tls),
      skipCertVerify: skipCertVerify ?? this.skipCertVerify,
      alpn: alpn != null ? List.unmodifiable(alpn) : this.alpn,
      fingerprint: (fingerprint ?? this.fingerprint).trim(),
      flow: (flow ?? this.flow).trim(),
      alterId: alterId ?? this.alterId,
      cipher: (cipher ?? this.cipher).trim(),
      wgAddress: (wgAddress ?? this.wgAddress).trim(),
      wgMtu: wgMtu ?? this.wgMtu,
      wgPublicKey: (wgPublicKey ?? this.wgPublicKey).trim(),
      hy2UpMbps: hy2UpMbps ?? this.hy2UpMbps,
      hy2DownMbps: hy2DownMbps ?? this.hy2DownMbps,
      hy2Obfs: (hy2Obfs ?? this.hy2Obfs).trim().toLowerCase(),
      congestionController:
          (congestionController ?? this.congestionController)
              .trim()
              .toLowerCase(),
      udpRelayMode: (udpRelayMode ?? this.udpRelayMode).trim().toLowerCase(),
      realityPublicKey: (realityPublicKey ?? this.realityPublicKey).trim(),
      realityShortId: (realityShortId ?? this.realityShortId).trim(),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanExternalNodeParams &&
        other.network == network &&
        other.path == path &&
        other.host == host &&
        other.sni == sni &&
        other.tls == tls &&
        other.skipCertVerify == skipCertVerify &&
        _stringListEq.equals(other.alpn, alpn) &&
        other.fingerprint == fingerprint &&
        other.flow == flow &&
        other.alterId == alterId &&
        other.cipher == cipher &&
        other.wgAddress == wgAddress &&
        other.wgMtu == wgMtu &&
        other.wgPublicKey == wgPublicKey &&
        other.hy2UpMbps == hy2UpMbps &&
        other.hy2DownMbps == hy2DownMbps &&
        other.hy2Obfs == hy2Obfs &&
        other.congestionController == congestionController &&
        other.udpRelayMode == udpRelayMode &&
        other.realityPublicKey == realityPublicKey &&
        other.realityShortId == realityShortId;
  }

  @override
  int get hashCode => Object.hashAll([
    network,
    path,
    host,
    sni,
    tls,
    skipCertVerify,
    _stringListEq.hash(alpn),
    fingerprint,
    flow,
    alterId,
    cipher,
    wgAddress,
    wgMtu,
    wgPublicKey,
    hy2UpMbps,
    hy2DownMbps,
    hy2Obfs,
    congestionController,
    udpRelayMode,
    realityPublicKey,
    realityShortId,
  ]);
}

class MyPlanExternalNodeCredentialsInput {
  final String uuid;
  final String password;
  final String username;
  final String privateKey;
  final String presharedKey;
  final String obfsPassword;

  const MyPlanExternalNodeCredentialsInput({
    this.uuid = '',
    this.password = '',
    this.username = '',
    this.privateKey = '',
    this.presharedKey = '',
    this.obfsPassword = '',
  });

  bool get isEmpty =>
      uuid.trim().isEmpty &&
      password.trim().isEmpty &&
      username.trim().isEmpty &&
      privateKey.trim().isEmpty &&
      presharedKey.trim().isEmpty &&
      obfsPassword.trim().isEmpty;

  Map<String, Object?> toJson() => {
    if (uuid.trim().isNotEmpty) 'uuid': uuid.trim(),
    if (password.trim().isNotEmpty) 'password': password.trim(),
    if (username.trim().isNotEmpty) 'username': username.trim(),
    if (privateKey.trim().isNotEmpty) 'private_key': privateKey.trim(),
    if (presharedKey.trim().isNotEmpty) 'preshared_key': presharedKey.trim(),
    if (obfsPassword.trim().isNotEmpty) 'obfs_password': obfsPassword.trim(),
  };

  @override
  String toString() => 'MyPlanExternalNodeCredentialsInput(redacted)';

  @override
  bool operator ==(Object other) {
    return other is MyPlanExternalNodeCredentialsInput &&
        other.uuid == uuid &&
        other.password == password &&
        other.username == username &&
        other.privateKey == privateKey &&
        other.presharedKey == presharedKey &&
        other.obfsPassword == obfsPassword;
  }

  @override
  int get hashCode => Object.hash(
    uuid,
    password,
    username,
    privateKey,
    presharedKey,
    obfsPassword,
  );
}

class MyPlanExternalNode {
  final String id;
  final String name;
  final String protocol;
  final String server;
  final int port;
  final bool canActAsEgress;
  final MyPlanExternalNodeParams params;
  final bool hasCredentials;
  final String credentialHint;
  final String? updatedAt;

  const MyPlanExternalNode({
    required this.id,
    required this.name,
    required this.protocol,
    required this.server,
    required this.port,
    this.canActAsEgress = true,
    this.params = const MyPlanExternalNodeParams(),
    this.hasCredentials = false,
    this.credentialHint = '',
    this.updatedAt,
  });

  bool get isUdpRelayProtocol =>
      myPlanExternalUdpRelayProtocols.contains(protocol.trim().toLowerCase());

  bool get requiresCredentials =>
      protocol.trim().toLowerCase() != 'socks5' &&
      protocol.trim().toLowerCase() != 'http';

  String get endpointSummary => '$server:$port';

  factory MyPlanExternalNode.fromJson(Map<String, Object?> json) {
    final rawParams = json['params'];
    final rawUpdated = json['updated_at'];
    return MyPlanExternalNode(
      id: json['id'] is String ? (json['id'] as String).trim() : '',
      name: json['name'] is String ? (json['name'] as String).trim() : '',
      protocol: json['protocol'] is String
          ? (json['protocol'] as String).trim().toLowerCase()
          : '',
      server: json['server'] is String ? (json['server'] as String).trim() : '',
      port: json['port'] is int ? json['port'] as int : 443,
      canActAsEgress: json['can_act_as_egress'] is bool
          ? json['can_act_as_egress'] as bool
          : true,
      params: rawParams is Map
          ? MyPlanExternalNodeParams.fromJson(
              Map<String, Object?>.from(rawParams),
            )
          : const MyPlanExternalNodeParams(),
      hasCredentials: json['has_credentials'] == true,
      credentialHint: json['credential_hint'] is String
          ? (json['credential_hint'] as String).trim()
          : '',
      updatedAt: rawUpdated is String && rawUpdated.trim().isNotEmpty
          ? rawUpdated.trim()
          : null,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'protocol': protocol,
    'server': server,
    'port': port,
    'can_act_as_egress': canActAsEgress,
    'params': params.toJson(),
    'has_credentials': hasCredentials,
    if (credentialHint.isNotEmpty) 'credential_hint': credentialHint,
    if (updatedAt != null) 'updated_at': updatedAt,
  };

  @override
  bool operator ==(Object other) {
    return other is MyPlanExternalNode &&
        other.id == id &&
        other.name == name &&
        other.protocol == protocol &&
        other.server == server &&
        other.port == port &&
        other.canActAsEgress == canActAsEgress &&
        other.params == params &&
        other.hasCredentials == hasCredentials &&
        other.credentialHint == credentialHint &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    protocol,
    server,
    port,
    canActAsEgress,
    params,
    hasCredentials,
    credentialHint,
    updatedAt,
  );
}

class MyPlanExternalNodeInput {
  final String? id;
  final String name;
  final String protocol;
  final String server;
  final int port;
  final bool canActAsEgress;
  final MyPlanExternalNodeParams params;
  final MyPlanExternalNodeCredentialsInput? credentials;
  final bool replaceCredentials;

  const MyPlanExternalNodeInput({
    this.id,
    required this.name,
    required this.protocol,
    required this.server,
    required this.port,
    this.canActAsEgress = true,
    this.params = const MyPlanExternalNodeParams(),
    this.credentials,
    this.replaceCredentials = false,
  });

  Map<String, Object?> toJson() => {
    if (id != null && id!.trim().isNotEmpty) 'id': id!.trim(),
    'name': name.trim(),
    'protocol': protocol.trim().toLowerCase(),
    'server': server.trim(),
    'port': port,
    'can_act_as_egress': canActAsEgress,
    'params': params.toJson(),
    if (credentials != null && !credentials!.isEmpty)
      'credentials': credentials!.toJson(),
    if (replaceCredentials) 'replace_credentials': true,
  };
}

class MyPlanFallbackExitRef {
  final String kind;
  final String id;

  const MyPlanFallbackExitRef({required this.kind, required this.id});

  factory MyPlanFallbackExitRef.fromJson(Map<String, Object?> json) {
    return MyPlanFallbackExitRef(
      kind: normalizeMyPlanOutboundEntryKind(json['kind']),
      id: json['id'] is String ? (json['id'] as String).trim() : '',
    );
  }

  Map<String, Object?> toJson() => {'kind': kind, 'id': id};

  @override
  bool operator ==(Object other) {
    return other is MyPlanFallbackExitRef &&
        other.kind == kind &&
        other.id == id;
  }

  @override
  int get hashCode => Object.hash(kind, id);
}

List<MyPlanFallbackExitRef> normalizeMyPlanFallbackExits(
  Object? raw, {
  required String exitMode,
  String entryKind = 'managed',
  String entryId = '',
  String exitKind = '',
  String exitId = '',
}) {
  if (exitMode != 'egress' || raw is! List) {
    return const [];
  }
  final cleanEntryKind = normalizeMyPlanOutboundEntryKind(entryKind);
  final cleanEntryId = entryId.trim();
  final cleanExitKind = normalizeMyPlanOutboundEntryKind(exitKind);
  final cleanExitId = exitId.trim();
  final seen = <String>{};
  final out = <MyPlanFallbackExitRef>[];
  for (final item in raw) {
    final MyPlanFallbackExitRef parsed;
    if (item is MyPlanFallbackExitRef) {
      parsed = MyPlanFallbackExitRef(
        kind: normalizeMyPlanOutboundEntryKind(item.kind),
        id: item.id.trim(),
      );
    } else if (item is Map) {
      parsed = MyPlanFallbackExitRef.fromJson(Map<String, Object?>.from(item));
    } else {
      continue;
    }
    if (parsed.id.isEmpty) {
      continue;
    }
    if (cleanEntryId.isNotEmpty &&
        parsed.kind == cleanEntryKind &&
        parsed.id == cleanEntryId) {
      continue;
    }
    if (cleanExitId.isNotEmpty &&
        parsed.kind == cleanExitKind &&
        parsed.id == cleanExitId) {
      continue;
    }
    final dedupeKey = '${parsed.kind}:${parsed.id}';
    if (seen.add(dedupeKey)) {
      out.add(parsed);
    }
  }
  return List.unmodifiable(out);
}

class MyPlanOutboundProfile {
  final String id;
  final String name;
  final String entryKind;
  final String entryId;
  final String protocol;
  final String xhttpMode;
  final MyPlanOutboundTransport transport;
  final MyPlanXhttpTransport? xhttpTransport;
  final String exitMode;
  final String exitKind;
  final String exitId;
  final bool egressFallbackEnabled;
  final List<MyPlanFallbackExitRef> fallbackExits;

  const MyPlanOutboundProfile({
    required this.id,
    required this.name,
    this.entryKind = 'managed',
    required this.entryId,
    this.protocol = 'auto',
    this.xhttpMode = '',
    this.transport = followEntryPlan,
    this.xhttpTransport,
    this.exitMode = 'direct',
    this.exitKind = '',
    this.exitId = '',
    this.egressFallbackEnabled = false,
    this.fallbackExits = const [],
  });

  bool get isManagedEntry => entryKind == 'managed';
  bool get isExternalEntry => entryKind == 'external';

  factory MyPlanOutboundProfile.fromJson(Map<String, Object?> json) {
    final entryKind = normalizeMyPlanOutboundEntryKind(json['entry_kind']);
    final entryId = json['entry_id'] is String
        ? (json['entry_id'] as String).trim()
        : '';
    final transport = entryKind == 'managed'
        ? readOutboundTransport(json)
        : followEntryPlan;
    final rawXhttpTransport = entryKind == 'managed'
        ? json['xhttp_transport']
        : null;
    final xhttpTransport = rawXhttpTransport is Map
        ? MyPlanXhttpTransport.fromJson(
            Map<String, Object?>.from(rawXhttpTransport),
          )
        : null;
    final protocol = entryKind != 'managed'
        ? ''
        : (transport != followEntryPlan || xhttpTransport != null)
        ? 'auto'
        : normalizeMyPlanRoutingProtocol(json['protocol']);
    final xhttpMode =
        entryKind == 'managed' &&
            transport == followEntryPlan &&
            xhttpTransport == null &&
            isMyPlanXhttpProtocol(protocol)
        ? normalizeMyPlanOutboundXhttpMode(json['xhttp_mode'])
        : '';
    var exitMode = normalizeMyPlanRoutingExitMode(json['exit_mode']);
    if (entryKind == 'external' && exitMode == 'warp') {
      exitMode = 'direct';
    }
    final exitKind = exitMode == 'egress'
        ? normalizeMyPlanOutboundEntryKind(json['exit_kind'])
        : '';
    final exitId = exitMode == 'egress' && json['exit_id'] is String
        ? (json['exit_id'] as String).trim()
        : '';
    final fallbackEnabled =
        exitMode == 'egress' && json['egress_fallback_enabled'] == true;
    return MyPlanOutboundProfile(
      id: json['id'] is String ? (json['id'] as String).trim() : '',
      name: json['name'] is String ? (json['name'] as String).trim() : '',
      entryKind: entryKind,
      entryId: entryId,
      protocol: protocol,
      transport: transport,
      xhttpTransport: xhttpTransport,
      xhttpMode: xhttpMode,
      exitMode: exitMode,
      exitKind: exitKind,
      exitId: exitId,
      egressFallbackEnabled: fallbackEnabled,
      fallbackExits: normalizeMyPlanFallbackExits(
        json['fallback_exits'],
        exitMode: exitMode,
        entryKind: entryKind,
        entryId: entryId,
        exitKind: exitKind,
        exitId: exitId,
      ),
    );
  }

  Map<String, Object?> toJson() {
    final cleanFallbacks = normalizeMyPlanFallbackExits(
      fallbackExits,
      exitMode: exitMode,
      entryKind: entryKind,
      entryId: entryId,
      exitKind: exitKind,
      exitId: exitId,
    );
    final useLegacyProtocol =
        transport == followEntryPlan && xhttpTransport == null;
    return {
      'id': id,
      'name': name,
      'entry_kind': entryKind,
      'entry_id': entryId,
      if (isManagedEntry) ...{
        'protocol': useLegacyProtocol ? protocol : 'auto',
        if (useLegacyProtocol && xhttpMode.isNotEmpty) 'xhttp_mode': xhttpMode,
        ...encodeOutboundTransport(transport),
        if (xhttpTransport case final xt?) 'xhttp_transport': xt.toJson(),
      },
      'exit_mode': exitMode,
      if (exitMode == 'egress') ...{
        'exit_kind': exitKind,
        'exit_id': exitId,
        'egress_fallback_enabled': egressFallbackEnabled,
        if (cleanFallbacks.isNotEmpty)
          'fallback_exits': [for (final fb in cleanFallbacks) fb.toJson()],
      } else
        'egress_fallback_enabled': false,
    };
  }

  MyPlanOutboundProfile copyWith({
    String? id,
    String? name,
    String? entryKind,
    String? entryId,
    String? protocol,
    String? xhttpMode,
    MyPlanOutboundTransport? transport,
    MyPlanXhttpTransport? xhttpTransport,
    bool clearXhttpTransport = false,
    String? exitMode,
    String? exitKind,
    String? exitId,
    bool? egressFallbackEnabled,
    List<MyPlanFallbackExitRef>? fallbackExits,
  }) {
    final nextEntryKind = entryKind != null
        ? normalizeMyPlanOutboundEntryKind(entryKind)
        : this.entryKind;
    final nextEntryId = (entryId ?? this.entryId).trim();
    final nextTransport =
        nextEntryKind == 'managed' && nextEntryId == this.entryId
        ? transport ?? this.transport
        : followEntryPlan;
    final nextXhttpTransport = nextEntryKind == 'managed'
        ? (clearXhttpTransport
              ? null
              : (xhttpTransport ??
                    (nextEntryId == this.entryId
                        ? this.xhttpTransport
                        : null)))
        : null;
    final nextProtocol = nextEntryKind != 'managed'
        ? ''
        : (nextTransport != followEntryPlan || nextXhttpTransport != null)
        ? 'auto'
        : normalizeMyPlanRoutingProtocol(protocol ?? this.protocol);
    final nextXhttpMode =
        nextEntryKind == 'managed' &&
            nextTransport == followEntryPlan &&
            nextXhttpTransport == null &&
            isMyPlanXhttpProtocol(nextProtocol)
        ? normalizeMyPlanOutboundXhttpMode(xhttpMode ?? this.xhttpMode)
        : '';
    var nextExitMode = exitMode != null
        ? normalizeMyPlanRoutingExitMode(exitMode)
        : this.exitMode;
    if (nextEntryKind == 'external' && nextExitMode == 'warp') {
      nextExitMode = 'direct';
    }
    final nextExitKind = nextExitMode == 'egress'
        ? normalizeMyPlanOutboundEntryKind(exitKind ?? this.exitKind)
        : '';
    final nextExitId = nextExitMode == 'egress'
        ? (exitId ?? this.exitId).trim()
        : '';
    final nextFallbackEnabled =
        nextExitMode == 'egress' &&
        (egressFallbackEnabled ?? this.egressFallbackEnabled);
    return MyPlanOutboundProfile(
      id: (id ?? this.id).trim(),
      name: (name ?? this.name).trim(),
      entryKind: nextEntryKind,
      entryId: nextEntryId,
      protocol: nextProtocol,
      transport: nextTransport,
      xhttpTransport: nextXhttpTransport,
      xhttpMode: nextXhttpMode,
      exitMode: nextExitMode,
      exitKind: nextExitKind,
      exitId: nextExitId,
      egressFallbackEnabled: nextFallbackEnabled,
      fallbackExits: normalizeMyPlanFallbackExits(
        fallbackExits ?? this.fallbackExits,
        exitMode: nextExitMode,
        entryKind: nextEntryKind,
        entryId: nextEntryId,
        exitKind: nextExitKind,
        exitId: nextExitId,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanOutboundProfile &&
        other.id == id &&
        other.name == name &&
        other.entryKind == entryKind &&
        other.entryId == entryId &&
        other.protocol == protocol &&
        other.xhttpMode == xhttpMode &&
        other.transport == transport &&
        other.xhttpTransport == xhttpTransport &&
        other.exitMode == exitMode &&
        other.exitKind == exitKind &&
        other.exitId == exitId &&
        other.egressFallbackEnabled == egressFallbackEnabled &&
        _fallbackExitListEq.equals(other.fallbackExits, fallbackExits);
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    entryKind,
    entryId,
    protocol,
    xhttpMode,
    transport,
    xhttpTransport,
    exitMode,
    exitKind,
    exitId,
    egressFallbackEnabled,
    _fallbackExitListEq.hash(fallbackExits),
  );
}

bool isMyPlanHttpEntryForbiddenExit({
  required String entryKind,
  required String entryExternalProtocol,
  required String exitKind,
  String exitExternalProtocol = '',
}) {
  if (entryKind != 'external' ||
      entryExternalProtocol.trim().toLowerCase() != 'http') {
    return false;
  }
  if (exitKind == 'managed') {
    return true;
  }
  return myPlanExternalUdpRelayProtocols.contains(
    exitExternalProtocol.trim().toLowerCase(),
  );
}

class MyPlanSceneRoute {
  final String action;
  final String outboundId;

  const MyPlanSceneRoute({
    this.action = 'inherit',
    this.outboundId = '',
  });

  static String normalizeAction(Object? raw) {
    if (raw is String && myPlanRoutingTreeSceneActions.contains(raw.trim())) {
      return raw.trim();
    }
    return 'inherit';
  }

  factory MyPlanSceneRoute.fromJson(
    Map<String, Object?> json, {
    String sceneKey = '',
  }) {
    final action = normalizeAction(json['action']);
    final outboundId = action == 'custom' && json['outbound_id'] is String
        ? (json['outbound_id'] as String).trim()
        : '';
    return MyPlanSceneRoute(
      action: action,
      outboundId: outboundId,
    );
  }

  Map<String, Object?> toJson() => {
    'action': action,
    if (action == 'custom' && outboundId.isNotEmpty) 'outbound_id': outboundId,
  };

  MyPlanSceneRoute copyWith({
    String? action,
    String? outboundId,
  }) {
    final nextAction = action != null ? normalizeAction(action) : this.action;
    final nextOutboundId = nextAction == 'custom'
        ? (outboundId ?? this.outboundId).trim()
        : '';
    return MyPlanSceneRoute(
      action: nextAction,
      outboundId: nextOutboundId,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanSceneRoute &&
        other.action == action &&
        other.outboundId == outboundId;
  }

  @override
  int get hashCode => Object.hash(action, outboundId);
}

class MyPlanRoutingTreeNodeOption {
  final String nodeId;
  final String name;
  final String role;
  final bool canActAsEntry;
  final bool canActAsEgress;
  final bool hasSocks5Egress;
  final bool supportsWarp;
  final String defaultPlanId;
  final String fixedPlanId;
  final List<MyPlanEntryPlan>? entryPlans;
  final MyPlanNodeXhttpCapabilities? xhttpCapabilities;

  const MyPlanRoutingTreeNodeOption({
    required this.nodeId,
    required this.name,
    this.role = 'edge',
    this.canActAsEntry = true,
    bool? canActAsEgress,
    this.hasSocks5Egress = false,
    this.supportsWarp = false,
    this.defaultPlanId = '',
    this.fixedPlanId = '',
    this.entryPlans,
    this.xhttpCapabilities,
  }) : canActAsEgress = canActAsEgress ?? role == 'egress';

  bool get isEgressCapable => canActAsEgress;

  bool get isEdgeActingAsEgress =>
      role.trim().toLowerCase() != 'egress' && canActAsEgress;

  factory MyPlanRoutingTreeNodeOption.fromJson(Map<String, Object?> json) {
    final rawId = json['node_id'] is String
        ? (json['node_id'] as String).trim()
        : '';
    final rawName = json['name'] is String
        ? (json['name'] as String).trim()
        : '';
    final rawRole = json['role'] is String
        ? (json['role'] as String).trim().toLowerCase()
        : '';
    final rawCaps = json['xhttp_capabilities'];
    return MyPlanRoutingTreeNodeOption(
      nodeId: rawId,
      name: rawName.isNotEmpty ? rawName : rawId,
      role: rawRole == 'egress' ? 'egress' : 'edge',
      canActAsEntry: json['can_act_as_entry'] != false,
      canActAsEgress: json['can_act_as_egress'] as bool?,
      hasSocks5Egress: json['has_socks5_egress'] == true,
      supportsWarp: json['supports_warp'] == true,
      defaultPlanId: json['default_plan_id'] as String? ?? '',
      fixedPlanId: json['fixed_plan_id'] as String? ?? '',
      entryPlans: json.containsKey('entry_plans')
          ? [
              for (final item in (json['entry_plans'] as List? ?? const []))
                readEntryPlan(item as Map),
            ]
          : null,
      xhttpCapabilities: rawCaps is Map
          ? MyPlanNodeXhttpCapabilities.fromJson(
              Map<String, Object?>.from(rawCaps),
            )
          : null,
    );
  }

  Map<String, Object?> toJson() => {
    'node_id': nodeId,
    'name': name,
    'role': role,
    'can_act_as_entry': canActAsEntry,
    'can_act_as_egress': canActAsEgress,
    'has_socks5_egress': hasSocks5Egress,
    'supports_warp': supportsWarp,
    if (defaultPlanId.isNotEmpty) 'default_plan_id': defaultPlanId,
    if (fixedPlanId.isNotEmpty) 'fixed_plan_id': fixedPlanId,
    if (entryPlans case final plans?)
      'entry_plans': plans.map(describeEntryPlan).toList(),
    if (xhttpCapabilities case final caps?) 'xhttp_capabilities': caps.toJson(),
  };

  MyPlanRoutingTreeNodeOption copyWith({
    String? nodeId,
    String? name,
    String? role,
    bool? canActAsEntry,
    bool? canActAsEgress,
    bool? hasSocks5Egress,
    bool? supportsWarp,
    MyPlanNodeXhttpCapabilities? xhttpCapabilities,
    bool clearXhttpCapabilities = false,
  }) {
    return MyPlanRoutingTreeNodeOption(
      nodeId: nodeId ?? this.nodeId,
      name: name ?? this.name,
      role: role ?? this.role,
      canActAsEntry: canActAsEntry ?? this.canActAsEntry,
      canActAsEgress: canActAsEgress ?? this.canActAsEgress,
      hasSocks5Egress: hasSocks5Egress ?? this.hasSocks5Egress,
      supportsWarp: supportsWarp ?? this.supportsWarp,
      defaultPlanId: defaultPlanId,
      fixedPlanId: fixedPlanId,
      entryPlans: entryPlans,
      xhttpCapabilities: clearXhttpCapabilities
          ? null
          : (xhttpCapabilities ?? this.xhttpCapabilities),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanRoutingTreeNodeOption &&
        other.nodeId == nodeId &&
        other.name == name &&
        other.role == role &&
        other.canActAsEntry == canActAsEntry &&
        other.canActAsEgress == canActAsEgress &&
        other.hasSocks5Egress == hasSocks5Egress &&
        other.supportsWarp == supportsWarp &&
        other.defaultPlanId == defaultPlanId &&
        other.fixedPlanId == fixedPlanId &&
        const ListEquality<MyPlanEntryPlan>().equals(
          other.entryPlans,
          entryPlans,
        ) &&
        other.xhttpCapabilities == xhttpCapabilities;
  }

  @override
  int get hashCode => Object.hash(
    nodeId,
    name,
    role,
    canActAsEntry,
    canActAsEgress,
    hasSocks5Egress,
    supportsWarp,
    defaultPlanId,
    fixedPlanId,
    const ListEquality<MyPlanEntryPlan>().hash(entryPlans),
    xhttpCapabilities,
  );
}

class MyPlanCustomRuleGroup {
  final String id;
  final String name;
  final String parentGroup;
  final String format;
  final String behavior;
  final String url;
  final String sourcePreset;
  final String action;
  final String outboundId;

  const MyPlanCustomRuleGroup({
    required this.id,
    required this.name,
    this.parentGroup = '',
    this.format = 'srs',
    this.behavior = 'domain',
    required this.url,
    this.sourcePreset = '',
    this.action = 'inherit',
    this.outboundId = '',
  });

  factory MyPlanCustomRuleGroup.fromJson(Map<String, Object?> json) {
    final url = json['url'] is String ? (json['url'] as String).trim() : '';
    final rawFormat = json['format'] is String
        ? (json['format'] as String).trim().toLowerCase()
        : '';
    final format = myPlanCustomRuleFormats.contains(rawFormat)
        ? rawFormat
        : inferMyPlanCustomRuleFormat(url);
    final rawBehavior = json['behavior'] is String
        ? (json['behavior'] as String).trim().toLowerCase()
        : '';
    final behavior = myPlanCustomRuleBehaviors.contains(rawBehavior)
        ? rawBehavior
        : 'domain';
    final action = MyPlanSceneRoute.normalizeAction(json['action']);
    final outboundId = action == 'custom' && json['outbound_id'] is String
        ? (json['outbound_id'] as String).trim()
        : '';
    return MyPlanCustomRuleGroup(
      id: json['id'] is String ? (json['id'] as String).trim() : '',
      name: json['name'] is String ? (json['name'] as String).trim() : '',
      parentGroup: json['parent_group'] is String
          ? (json['parent_group'] as String).trim()
          : '',
      format: format,
      behavior: behavior,
      url: url,
      sourcePreset: json['source_preset'] is String
          ? (json['source_preset'] as String).trim()
          : '',
      action: action,
      outboundId: outboundId,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (parentGroup.isNotEmpty) 'parent_group': parentGroup,
    'format': format,
    'behavior': behavior,
    'url': url,
    if (sourcePreset.isNotEmpty) 'source_preset': sourcePreset,
    'action': action,
    if (action == 'custom' && outboundId.isNotEmpty) 'outbound_id': outboundId,
  };

  MyPlanCustomRuleGroup copyWith({
    String? id,
    String? name,
    String? parentGroup,
    String? format,
    String? behavior,
    String? url,
    String? sourcePreset,
    String? action,
    String? outboundId,
  }) {
    final nextAction = action != null
        ? MyPlanSceneRoute.normalizeAction(action)
        : this.action;
    final nextOutboundId = nextAction == 'custom'
        ? (outboundId ?? this.outboundId).trim()
        : '';
    return MyPlanCustomRuleGroup(
      id: (id ?? this.id).trim(),
      name: (name ?? this.name).trim(),
      parentGroup: (parentGroup ?? this.parentGroup).trim(),
      format: (format ?? this.format).trim().toLowerCase(),
      behavior: (behavior ?? this.behavior).trim().toLowerCase(),
      url: (url ?? this.url).trim(),
      sourcePreset: (sourcePreset ?? this.sourcePreset).trim(),
      action: nextAction,
      outboundId: nextOutboundId,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanCustomRuleGroup &&
        other.id == id &&
        other.name == name &&
        other.parentGroup == parentGroup &&
        other.format == format &&
        other.behavior == behavior &&
        other.url == url &&
        other.sourcePreset == sourcePreset &&
        other.action == action &&
        other.outboundId == outboundId;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    parentGroup,
    format,
    behavior,
    url,
    sourcePreset,
    action,
    outboundId,
  );
}

class MyPlanAnthropicGuard {
  final String status;
  final bool autoBlocked;
  final String reason;
  final String effectiveAction;

  const MyPlanAnthropicGuard({
    this.status = 'safe',
    this.autoBlocked = false,
    this.reason = '',
    this.effectiveAction = 'proxy',
  });

  factory MyPlanAnthropicGuard.fromJson(Map<String, Object?> json) {
    final rawStatus = json['status'] is String
        ? (json['status'] as String).trim()
        : 'safe';
    final autoBlocked = json['auto_blocked'] == true;
    final reason = json['reason'] is String
        ? (json['reason'] as String).trim()
        : '';
    final rawEffective = json['effective_action'] is String
        ? (json['effective_action'] as String).trim()
        : (autoBlocked ? 'reject' : 'proxy');
    return MyPlanAnthropicGuard(
      status: rawStatus == 'blocked_unsafe' ? 'blocked_unsafe' : 'safe',
      autoBlocked: autoBlocked,
      reason: reason,
      effectiveAction: rawEffective == 'reject' ? 'reject' : 'proxy',
    );
  }

  Map<String, Object?> toJson() => {
    'status': status,
    'auto_blocked': autoBlocked,
    if (reason.isNotEmpty) 'reason': reason,
    'effective_action': effectiveAction,
  };

  @override
  bool operator ==(Object other) {
    return other is MyPlanAnthropicGuard &&
        other.status == status &&
        other.autoBlocked == autoBlocked &&
        other.reason == reason &&
        other.effectiveAction == effectiveAction;
  }

  @override
  int get hashCode => Object.hash(status, autoBlocked, reason, effectiveAction);
}

class MyPlanAdminRoutingBaseline {
  final String defaultProtocol;
  final String defaultExitMode;
  final Map<String, MyPlanSceneRoute> scenes;
  final String? updatedAt;

  const MyPlanAdminRoutingBaseline({
    this.defaultProtocol = 'auto',
    this.defaultExitMode = 'direct',
    this.scenes = const {},
    this.updatedAt,
  });

  MyPlanSceneRoute sceneOf(String key) =>
      scenes[key] ?? defaultMyPlanSceneRouteForKey(key);

  factory MyPlanAdminRoutingBaseline.fromJson(Map<String, Object?> json) {
    final parsedScenes = <String, MyPlanSceneRoute>{
      for (final key in myPlanRoutingTreeSceneKeys)
        key: defaultMyPlanSceneRouteForKey(key),
    };
    final scenesRaw = json['scenes'];
    if (scenesRaw is Map) {
      for (final entry in scenesRaw.entries) {
        if (entry.key is String && entry.value is Map) {
          final key = (entry.key as String).trim();
          if (key.isNotEmpty && !myPlanLegacyIgnoredSceneKeys.contains(key)) {
            parsedScenes[key] = MyPlanSceneRoute.fromJson(
              Map<String, Object?>.from(entry.value as Map),
              sceneKey: key,
            );
          }
        }
      }
    }
    final rawUpdated = json['updated_at'];
    return MyPlanAdminRoutingBaseline(
      defaultProtocol: normalizeMyPlanRoutingProtocol(json['default_protocol']),
      defaultExitMode: normalizeMyPlanRoutingExitMode(json['default_exit_mode']),
      scenes: Map.unmodifiable(parsedScenes),
      updatedAt: rawUpdated is String && rawUpdated.trim().isNotEmpty
          ? rawUpdated.trim()
          : null,
    );
  }

  Map<String, Object?> toJson() => {
    'default_protocol': defaultProtocol,
    'default_exit_mode': defaultExitMode,
    'scenes': {
      for (final key in myPlanRoutingTreeSceneKeys) key: sceneOf(key).toJson(),
    },
    if (updatedAt != null) 'updated_at': updatedAt,
  };

  @override
  bool operator ==(Object other) {
    return other is MyPlanAdminRoutingBaseline &&
        other.defaultProtocol == defaultProtocol &&
        other.defaultExitMode == defaultExitMode &&
        _sceneMapEq.equals(other.scenes, scenes) &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    defaultProtocol,
    defaultExitMode,
    _sceneMapEq.hash(scenes),
    updatedAt,
  );
}

class MyPlanRoutingTree {
  final String defaultOutboundId;
  final String? routingSource;
  final String? effectiveDefaultProtocol;
  final MyPlanCfPolicy cfPolicy;
  final List<MyPlanOutboundProfile> outboundProfiles;
  final Map<String, MyPlanSceneRoute> scenes;
  final List<MyPlanCustomRuleGroup> customRuleGroups;
  final List<MyPlanRoutingTreeNodeOption>? _nodeOptions;
  bool get hasNodeOptions => _nodeOptions != null;
  List<MyPlanRoutingTreeNodeOption> get nodeOptions => _nodeOptions ?? const [];
  final List<MyPlanExternalNode> externalNodes;
  final MyPlanAdminRoutingBaseline? adminBaseline;
  final MyPlanAnthropicGuard anthropicGuard;
  final String? updatedAt;

  const MyPlanRoutingTree({
    this.defaultOutboundId = '',
    this.routingSource,
    this.effectiveDefaultProtocol,
    this.cfPolicy = const MyPlanCfPolicy(),
    this.outboundProfiles = const [],
    this.scenes = const {},
    this.customRuleGroups = const [],
    List<MyPlanRoutingTreeNodeOption>? nodeOptions,
    this.externalNodes = const [],
    this.adminBaseline,
    this.anthropicGuard = const MyPlanAnthropicGuard(),
    this.updatedAt,
  }) : _nodeOptions = nodeOptions;

  MyPlanOutboundProfile? outboundById(String id) {
    final target = id.trim();
    if (target.isEmpty) {
      return null;
    }
    for (final ob in outboundProfiles) {
      if (ob.id == target) {
        return ob;
      }
    }
    return null;
  }

  MyPlanOutboundProfile? get defaultOutbound {
    final direct = outboundById(defaultOutboundId);
    if (direct != null) {
      return direct;
    }
    return outboundProfiles.isNotEmpty ? outboundProfiles.first : null;
  }

  String get effectiveDefaultOutboundId => defaultOutbound?.id ?? '';

  MyPlanExternalNode? externalNodeById(String id) {
    final target = id.trim();
    if (target.isEmpty) {
      return null;
    }
    for (final node in externalNodes) {
      if (node.id == target) {
        return node;
      }
    }
    return null;
  }

  bool nodeSupportsWarp(String nodeId) {
    final target = nodeId.trim();
    if (target.isEmpty) {
      return false;
    }
    return nodeOptions.any((o) => o.nodeId == target && o.supportsWarp);
  }

  bool get hasAnyWarpCapableNode => nodeOptions.any((o) => o.supportsWarp);

  MyPlanSceneRoute sceneOf(String key) =>
      scenes[key] ?? defaultMyPlanSceneRouteForKey(key);

  List<String> get orderedSceneKeys {
    final result = <String>[...myPlanRoutingTreeSceneKeys];
    for (final key in scenes.keys) {
      if (!result.contains(key)) {
        result.add(key);
      }
    }
    return result;
  }

  int get customizedSceneCount => orderedSceneKeys
      .where((key) => sceneOf(key) != defaultMyPlanSceneRouteForKey(key))
      .length;

  factory MyPlanRoutingTree.fromJson(Map<String, Object?> json) {
    final cfRaw = json['cf_policy'];
    final outboundsRaw = json['outbound_profiles'];
    final scenesRaw = json['scenes'];
    final customGroupsRaw = json['custom_rule_groups'];
    final nodeOptionsRaw = json['node_options'];
    final externalNodesRaw = json['external_nodes'];
    final baselineRaw = json['admin_baseline'];
    final guardRaw = json['anthropic_guard'];
    final rawUpdated = json['updated_at'];

    final parsedOutbounds = <MyPlanOutboundProfile>[
      if (outboundsRaw is List)
        for (final item in outboundsRaw)
          if (item is Map)
            MyPlanOutboundProfile.fromJson(Map<String, Object?>.from(item)),
    ];

    final parsedScenes = <String, MyPlanSceneRoute>{
      for (final key in myPlanRoutingTreeSceneKeys)
        key: defaultMyPlanSceneRouteForKey(key),
    };
    if (scenesRaw is Map) {
      for (final entry in scenesRaw.entries) {
        if (entry.key is String && entry.value is Map) {
          final key = (entry.key as String).trim();
          if (key.isNotEmpty && !myPlanLegacyIgnoredSceneKeys.contains(key)) {
            parsedScenes[key] = MyPlanSceneRoute.fromJson(
              Map<String, Object?>.from(entry.value as Map),
              sceneKey: key,
            );
          }
        }
      }
    }

    final parsedCustomGroups = <MyPlanCustomRuleGroup>[
      if (customGroupsRaw is List)
        for (final item in customGroupsRaw)
          if (item is Map)
            MyPlanCustomRuleGroup.fromJson(Map<String, Object?>.from(item)),
    ];

    final parsedNodeOptions = <MyPlanRoutingTreeNodeOption>[
      if (nodeOptionsRaw is List)
        for (final item in nodeOptionsRaw)
          if (item is Map)
            MyPlanRoutingTreeNodeOption.fromJson(
              Map<String, Object?>.from(item),
            ),
    ];

    final parsedExternalNodes = <MyPlanExternalNode>[
      if (externalNodesRaw is List)
        for (final item in externalNodesRaw)
          if (item is Map)
            MyPlanExternalNode.fromJson(Map<String, Object?>.from(item)),
    ];

    var defaultOutboundId = json['default_outbound_id'] is String
        ? (json['default_outbound_id'] as String).trim()
        : '';
    if (defaultOutboundId.isEmpty && parsedOutbounds.isNotEmpty) {
      defaultOutboundId = parsedOutbounds.first.id;
    }

    return MyPlanRoutingTree(
      defaultOutboundId: defaultOutboundId,
      routingSource: json['routing_source'] as String?,
      effectiveDefaultProtocol: json['effective_default_protocol'] as String?,
      cfPolicy: cfRaw is Map
          ? MyPlanCfPolicy.fromJson(Map<String, Object?>.from(cfRaw))
          : const MyPlanCfPolicy(),
      outboundProfiles: List.unmodifiable(parsedOutbounds),
      scenes: Map.unmodifiable(parsedScenes),
      customRuleGroups: List.unmodifiable(parsedCustomGroups),
      nodeOptions: json.containsKey('node_options')
          ? List.unmodifiable(parsedNodeOptions)
          : null,
      externalNodes: List.unmodifiable(parsedExternalNodes),
      adminBaseline: baselineRaw is Map
          ? MyPlanAdminRoutingBaseline.fromJson(
              Map<String, Object?>.from(baselineRaw),
            )
          : null,
      anthropicGuard: guardRaw is Map
          ? MyPlanAnthropicGuard.fromJson(
              Map<String, Object?>.from(guardRaw),
            )
          : const MyPlanAnthropicGuard(),
      updatedAt: rawUpdated is String && rawUpdated.trim().isNotEmpty
          ? rawUpdated.trim()
          : null,
    );
  }

  Map<String, Object?> toPutJson() => {
    'default_outbound_id': defaultOutboundId,
    'cf_policy': cfPolicy.toJson(),
    'outbound_profiles': [for (final ob in outboundProfiles) ob.toJson()],
    'scenes': {
      for (final key in orderedSceneKeys) key: sceneOf(key).toJson(),
    },
    if (customRuleGroups.isNotEmpty)
      'custom_rule_groups': [
        for (final group in customRuleGroups) group.toJson(),
      ],
  };

  Map<String, Object?> toJson() => {
    ...toPutJson(),
    if (routingSource != null) 'routing_source': routingSource,
    if (effectiveDefaultProtocol != null)
      'effective_default_protocol': effectiveDefaultProtocol,
    if (hasNodeOptions)
      'node_options': [for (final opt in nodeOptions) opt.toJson()],
    if (externalNodes.isNotEmpty)
      'external_nodes': [for (final ext in externalNodes) ext.toJson()],
    if (adminBaseline != null) 'admin_baseline': adminBaseline!.toJson(),
    'anthropic_guard': anthropicGuard.toJson(),
    if (updatedAt != null) 'updated_at': updatedAt,
  };

  MyPlanRoutingTree copyWith({
    String? defaultOutboundId,
    MyPlanCfPolicy? cfPolicy,
    List<MyPlanOutboundProfile>? outboundProfiles,
    Map<String, MyPlanSceneRoute>? scenes,
    List<MyPlanCustomRuleGroup>? customRuleGroups,
    List<MyPlanRoutingTreeNodeOption>? nodeOptions,
    List<MyPlanExternalNode>? externalNodes,
    MyPlanAdminRoutingBaseline? adminBaseline,
    MyPlanAnthropicGuard? anthropicGuard,
    String? updatedAt,
  }) {
    return MyPlanRoutingTree(
      defaultOutboundId: defaultOutboundId?.trim() ?? this.defaultOutboundId,
      routingSource: routingSource,
      effectiveDefaultProtocol: effectiveDefaultProtocol,
      cfPolicy: cfPolicy ?? this.cfPolicy,
      outboundProfiles: outboundProfiles != null
          ? List.unmodifiable(outboundProfiles)
          : this.outboundProfiles,
      scenes: scenes != null ? Map.unmodifiable(scenes) : this.scenes,
      customRuleGroups: customRuleGroups != null
          ? List.unmodifiable(customRuleGroups)
          : this.customRuleGroups,
      nodeOptions: nodeOptions != null
          ? List.unmodifiable(nodeOptions)
          : _nodeOptions,
      externalNodes: externalNodes != null
          ? List.unmodifiable(externalNodes)
          : this.externalNodes,
      adminBaseline: adminBaseline ?? this.adminBaseline,
      anthropicGuard: anthropicGuard ?? this.anthropicGuard,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  MyPlanRoutingTree withDefaultOutbound(String outboundId) {
    return copyWith(defaultOutboundId: outboundId.trim());
  }

  MyPlanRoutingTree withOutboundProfile(
    MyPlanOutboundProfile profile, {
    bool setAsDefault = false,
  }) {
    final next = List<MyPlanOutboundProfile>.from(outboundProfiles);
    final idx = next.indexWhere((item) => item.id == profile.id);
    if (idx >= 0) {
      next[idx] = profile;
    } else {
      next.add(profile);
    }
    final nextDefault = setAsDefault || defaultOutboundId.trim().isEmpty
        ? profile.id
        : defaultOutboundId;
    return copyWith(
      defaultOutboundId: nextDefault,
      outboundProfiles: next,
    );
  }

  MyPlanRoutingTree withoutOutboundProfile(String outboundId) {
    final target = outboundId.trim();
    final nextOutbounds = [
      for (final ob in outboundProfiles)
        if (ob.id != target) ob,
    ];
    var nextDefault = defaultOutboundId;
    if (nextDefault == target) {
      nextDefault = nextOutbounds.isNotEmpty ? nextOutbounds.first.id : '';
    }
    final nextScenes = <String, MyPlanSceneRoute>{};
    for (final key in orderedSceneKeys) {
      final route = sceneOf(key);
      if (route.action == 'custom' && route.outboundId == target) {
        nextScenes[key] = const MyPlanSceneRoute(action: 'inherit');
      } else {
        nextScenes[key] = route;
      }
    }
    final nextGroups = [
      for (final group in customRuleGroups)
        if (group.action == 'custom' && group.outboundId == target)
          group.copyWith(action: 'inherit', outboundId: '')
        else
          group,
    ];
    return copyWith(
      defaultOutboundId: nextDefault,
      outboundProfiles: nextOutbounds,
      scenes: nextScenes,
      customRuleGroups: nextGroups,
    );
  }

  MyPlanRoutingTree withScene(String sceneKey, MyPlanSceneRoute route) {
    final nextScenes = <String, MyPlanSceneRoute>{
      for (final key in orderedSceneKeys) key: sceneOf(key),
      sceneKey: route,
    };
    return copyWith(scenes: nextScenes);
  }

  MyPlanRoutingTree withNormalScenesSimpleUpdate(
    Iterable<String> targetSceneKeys, {
    required String action,
    String? outboundId,
  }) {
    final nextAction = MyPlanSceneRoute.normalizeAction(action);
    final nextScenes = <String, MyPlanSceneRoute>{
      for (final key in orderedSceneKeys) key: sceneOf(key),
    };
    for (final sceneKey in targetSceneKeys) {
      nextScenes[sceneKey] = nextAction == 'custom'
          ? MyPlanSceneRoute(
              action: 'custom',
              outboundId: (outboundId ?? '').trim(),
            )
          : MyPlanSceneRoute(action: nextAction);
    }
    return copyWith(scenes: nextScenes);
  }

  MyPlanRoutingTree withCustomRuleGroup(MyPlanCustomRuleGroup group) {
    final next = List<MyPlanCustomRuleGroup>.from(customRuleGroups);
    final idx = next.indexWhere((item) => item.id == group.id);
    if (idx >= 0) {
      next[idx] = group;
    } else {
      next.add(group);
    }
    return copyWith(customRuleGroups: next);
  }

  MyPlanRoutingTree withoutCustomRuleGroup(String groupId) {
    final target = groupId.trim();
    return copyWith(
      customRuleGroups: [
        for (final group in customRuleGroups)
          if (group.id != target) group,
      ],
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanRoutingTree &&
        other.defaultOutboundId == defaultOutboundId &&
        other.routingSource == routingSource &&
        other.effectiveDefaultProtocol == effectiveDefaultProtocol &&
        other.cfPolicy == cfPolicy &&
        _outboundProfileListEq.equals(
          other.outboundProfiles,
          outboundProfiles,
        ) &&
        _sceneMapEq.equals(other.scenes, scenes) &&
        _customRuleGroupListEq.equals(
          other.customRuleGroups,
          customRuleGroups,
        ) &&
        other.hasNodeOptions == hasNodeOptions &&
        _nodeOptionListEq.equals(other.nodeOptions, nodeOptions) &&
        _externalNodeListEq.equals(other.externalNodes, externalNodes) &&
        other.adminBaseline == adminBaseline &&
        other.anthropicGuard == anthropicGuard &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    defaultOutboundId,
    routingSource,
    effectiveDefaultProtocol,
    cfPolicy,
    _outboundProfileListEq.hash(outboundProfiles),
    _sceneMapEq.hash(scenes),
    _customRuleGroupListEq.hash(customRuleGroups),
    hasNodeOptions,
    _nodeOptionListEq.hash(nodeOptions),
    _externalNodeListEq.hash(externalNodes),
    adminBaseline,
    anthropicGuard,
    updatedAt,
  );
}

bool isSafeMyPlanExternalNodeName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || trimmed.runes.length > 64) {
    return false;
  }
  return !RegExp(r'''[,\r\n\t"'\u0000-\u001F\u007F-\u009F]''').hasMatch(
    trimmed,
  );
}

bool isSafeMyPlanCustomRuleGroupName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || trimmed.runes.length > 64) {
    return false;
  }
  return !RegExp(
    r'''[,"':#\{\}\[\]&*!|><`$\\\r\n\t\u0000-\u001F\u007F-\u009F]''',
  ).hasMatch(trimmed);
}

bool isReservedMyPlanCustomRuleGroupName(String name) {
  final upper = name.trim().toUpperCase();
  if (upper.startsWith('FALLBACK-')) {
    return true;
  }
  if (const {
    'DIRECT',
    'REJECT',
    'PASS',
    'COMPATIBLE',
    'FINAL',
    'PROXY',
    'AI',
  }.contains(upper)) {
    return true;
  }
  for (final key in myPlanRoutingTreeSceneKeys) {
    if (key.toUpperCase() == upper) {
      return true;
    }
  }
  return false;
}

bool isValidMyPlanCustomRuleGroupUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty ||
      trimmed.length > 1024 ||
      _forbiddenRuleCharsRegex.hasMatch(trimmed) ||
      trimmed.contains('"') ||
      trimmed.contains("'") ||
      trimmed.contains('`') ||
      trimmed.contains(r'\')) {
    return false;
  }
  final parsed = Uri.tryParse(trimmed);
  return parsed != null &&
      parsed.scheme.toLowerCase() == 'https' &&
      parsed.host.trim().isNotEmpty;
}
