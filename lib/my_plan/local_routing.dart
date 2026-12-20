import 'dart:io';

import 'package:collection/collection.dart';
import 'package:fl_clash/models/core.dart';

import 'models.dart';
import 'profile_models.dart';

const myPlanMetaRulesCommit = 'c8c1a27018377ec8a7f60c320efb3023681909eb';

const myPlanLocalAiModes = <String>['inherit', 'proxy', 'direct', 'reject'];
const myPlanAppRouteModes = <String>['rule', 'direct', 'global'];
const myPlanAndroidGlobalOverrides = <String>[
  'rule',
  'global_with_exceptions',
  'direct_with_exceptions',
];

const myPlanSshProcessNames = <String>[
  'ssh',
  'scp',
  'sftp',
  'ssh.exe',
  'scp.exe',
  'sftp.exe',
];

const _aiSlotRuleProviders = <String, ({String provider, String geosite})>{
  'anthropic': (provider: 'anthropic', geosite: 'anthropic'),
  'openai': (provider: 'openai', geosite: 'openai'),
  'gemini': (provider: 'google-gemini', geosite: 'google-gemini'),
  'others': (provider: 'ai', geosite: 'category-ai-chat-!cn'),
};

const _antiLoopPrivateCidrs = <String>{
  '10.0.0.0/8',
  '100.64.0.0/10',
  '127.0.0.0/8',
  '169.254.0.0/16',
  '172.16.0.0/12',
  '192.168.0.0/16',
  '::1/128',
  'fc00::/7',
  'fe80::/10',
};

const _listEq = ListEquality<String>();
const _mapEq = MapEquality<String, String>();
const _profileRuleEq = ListEquality<MyPlanRoutingProfileRule>();

class MyPlanLocalRouting {
  final String anthropicMode;
  final String openaiMode;
  final String geminiMode;
  final String othersMode;
  final bool sshProcessDirect;
  final List<String> localDirectEntries;
  final List<String> localProxyEntries;
  final Map<String, String> appRoutingModes;
  final String? activeProfileSlug;
  final List<MyPlanRoutingProfileRule> activeProfileRules;
  final Map<String, String> nodeDisplayNames;
  final String androidGlobalOverride;
  final List<String> androidGlobalDirectExceptions;
  final List<String> androidDirectProxyExceptions;
  final bool syncExceptionsWithPortsAndLocal;

  const MyPlanLocalRouting({
    this.anthropicMode = 'inherit',
    this.openaiMode = 'inherit',
    this.geminiMode = 'inherit',
    this.othersMode = 'inherit',
    this.sshProcessDirect = false,
    this.localDirectEntries = const [],
    this.localProxyEntries = const [],
    this.appRoutingModes = const {},
    this.activeProfileSlug,
    this.activeProfileRules = const [],
    this.nodeDisplayNames = const {},
    this.androidGlobalOverride = 'rule',
    this.androidGlobalDirectExceptions = const [],
    this.androidDirectProxyExceptions = const [],
    this.syncExceptionsWithPortsAndLocal = true,
  });

  bool get hasAnyAiOverride =>
      anthropicMode != 'inherit' ||
      openaiMode != 'inherit' ||
      geminiMode != 'inherit' ||
      othersMode != 'inherit';

  int get activeAiOverrideCount => [
    anthropicMode,
    openaiMode,
    geminiMode,
    othersMode,
  ].where((mode) => mode != 'inherit').length;

  bool get hasActiveProfileRules =>
      activeProfileRules.any((rule) => rule.enabled);

  bool get hasActiveAndroidPackageRules =>
      appRoutingModes.isNotEmpty ||
      activeProfileRules.any(
        (rule) => rule.enabled && rule.type == 'ANDROID-PACKAGE',
      );

  bool get hasActiveAndroidGlobalOverride =>
      androidGlobalOverride == 'global_with_exceptions' ||
      androidGlobalOverride == 'direct_with_exceptions';

  bool get hasAnyActiveRule =>
      sshProcessDirect ||
      hasAnyAiOverride ||
      localDirectEntries.isNotEmpty ||
      localProxyEntries.isNotEmpty ||
      appRoutingModes.isNotEmpty ||
      hasActiveProfileRules ||
      hasActiveAndroidGlobalOverride;

  String aiModeOf(String slot) {
    return switch (slot) {
      'anthropic' => anthropicMode,
      'openai' => openaiMode,
      'gemini' => geminiMode,
      'others' => othersMode,
      _ => 'inherit',
    };
  }

  String appModeOf(String packageName) {
    final mode = appRoutingModes[packageName];
    if (mode == 'direct' || mode == 'global') {
      return mode!;
    }
    return 'rule';
  }

  MyPlanLocalRouting withAiMode(String slot, String mode) {
    final validMode = myPlanLocalAiModes.contains(mode) ? mode : 'inherit';
    return switch (slot) {
      'anthropic' => copyWith(anthropicMode: validMode),
      'openai' => copyWith(openaiMode: validMode),
      'gemini' => copyWith(geminiMode: validMode),
      'others' => copyWith(othersMode: validMode),
      _ => this,
    };
  }

  MyPlanLocalRouting withAppRoutingMode(String packageName, String mode) {
    final trimmed = packageName.trim();
    if (trimmed.isEmpty) {
      return this;
    }
    final next = Map<String, String>.from(appRoutingModes);
    if (mode == 'direct' || mode == 'global') {
      next[trimmed] = mode;
    } else {
      next.remove(trimmed);
    }
    return copyWith(appRoutingModes: Map.unmodifiable(next));
  }

  /// 将激活的二层 Profile 同步到本地分流配置，并把其中 `ANDROID-PACKAGE`
  /// 类型规则同步到 `appRoutingModes`，保障与 Android VPN 访问控制横幅及应用分流联动。
  MyPlanLocalRouting withActiveProfile(
    MyPlanRoutingProfile? profile, {
    Map<String, String>? nodeDisplayNames,
  }) {
    final nextAppModes = Map<String, String>.from(appRoutingModes);
    for (final prev in activeProfileRules) {
      if (prev.type == 'ANDROID-PACKAGE') {
        nextAppModes.remove(prev.value.trim());
      }
    }
    final nextRules = profile?.rules ?? const <MyPlanRoutingProfileRule>[];
    for (final rule in nextRules) {
      if (!rule.enabled || rule.type != 'ANDROID-PACKAGE') {
        continue;
      }
      final pkg = rule.value.trim();
      if (pkg.isEmpty) {
        continue;
      }
      if (rule.action == 'DIRECT') {
        nextAppModes[pkg] = 'direct';
      } else if (rule.action != 'REJECT') {
        nextAppModes[pkg] = 'global';
      }
    }
    return MyPlanLocalRouting(
      anthropicMode: anthropicMode,
      openaiMode: openaiMode,
      geminiMode: geminiMode,
      othersMode: othersMode,
      sshProcessDirect: sshProcessDirect,
      localDirectEntries: localDirectEntries,
      localProxyEntries: localProxyEntries,
      appRoutingModes: Map.unmodifiable(nextAppModes),
      activeProfileSlug: profile?.slug,
      activeProfileRules: List.unmodifiable(nextRules),
      nodeDisplayNames: nodeDisplayNames != null
          ? Map.unmodifiable(_cleanNodeDisplayNames(nodeDisplayNames))
          : this.nodeDisplayNames,
      androidGlobalOverride: androidGlobalOverride,
      androidGlobalDirectExceptions: androidGlobalDirectExceptions,
      androidDirectProxyExceptions: androidDirectProxyExceptions,
      syncExceptionsWithPortsAndLocal: syncExceptionsWithPortsAndLocal,
    );
  }

  MyPlanLocalRouting copyWith({
    String? anthropicMode,
    String? openaiMode,
    String? geminiMode,
    String? othersMode,
    bool? sshProcessDirect,
    List<String>? localDirectEntries,
    List<String>? localProxyEntries,
    Map<String, String>? appRoutingModes,
    String? activeProfileSlug,
    bool clearActiveProfileSlug = false,
    List<MyPlanRoutingProfileRule>? activeProfileRules,
    Map<String, String>? nodeDisplayNames,
    String? androidGlobalOverride,
    List<String>? androidGlobalDirectExceptions,
    List<String>? androidDirectProxyExceptions,
    bool? syncExceptionsWithPortsAndLocal,
  }) {
    return MyPlanLocalRouting(
      anthropicMode: _validAiMode(anthropicMode ?? this.anthropicMode),
      openaiMode: _validAiMode(openaiMode ?? this.openaiMode),
      geminiMode: _validAiMode(geminiMode ?? this.geminiMode),
      othersMode: _validAiMode(othersMode ?? this.othersMode),
      sshProcessDirect: sshProcessDirect ?? this.sshProcessDirect,
      localDirectEntries: localDirectEntries != null
          ? List.unmodifiable(localDirectEntries)
          : this.localDirectEntries,
      localProxyEntries: localProxyEntries != null
          ? List.unmodifiable(localProxyEntries)
          : this.localProxyEntries,
      appRoutingModes: appRoutingModes != null
          ? Map.unmodifiable(_cleanAppModes(appRoutingModes))
          : this.appRoutingModes,
      activeProfileSlug: clearActiveProfileSlug
          ? null
          : (activeProfileSlug ?? this.activeProfileSlug),
      activeProfileRules: activeProfileRules != null
          ? List.unmodifiable(activeProfileRules)
          : this.activeProfileRules,
      nodeDisplayNames: nodeDisplayNames != null
          ? Map.unmodifiable(_cleanNodeDisplayNames(nodeDisplayNames))
          : this.nodeDisplayNames,
      androidGlobalOverride: _validAndroidGlobalOverride(
        androidGlobalOverride ?? this.androidGlobalOverride,
      ),
      androidGlobalDirectExceptions: androidGlobalDirectExceptions != null
          ? List.unmodifiable(androidGlobalDirectExceptions)
          : this.androidGlobalDirectExceptions,
      androidDirectProxyExceptions: androidDirectProxyExceptions != null
          ? List.unmodifiable(androidDirectProxyExceptions)
          : this.androidDirectProxyExceptions,
      syncExceptionsWithPortsAndLocal:
          syncExceptionsWithPortsAndLocal ??
          this.syncExceptionsWithPortsAndLocal,
    );
  }

  Map<String, Object?> toJson() => {
    'aiOverrides': {
      'anthropic': anthropicMode,
      'openai': openaiMode,
      'gemini': geminiMode,
      'others': othersMode,
    },
    'sshProcessDirect': sshProcessDirect,
    'localDirectEntries': localDirectEntries,
    'localProxyEntries': localProxyEntries,
    'appRoutingModes': appRoutingModes,
    if (activeProfileSlug != null && activeProfileSlug!.isNotEmpty)
      'activeProfileSlug': activeProfileSlug,
    if (activeProfileRules.isNotEmpty)
      'activeProfileRules': [for (final r in activeProfileRules) r.toJson()],
    if (nodeDisplayNames.isNotEmpty) 'nodeDisplayNames': nodeDisplayNames,
    if (androidGlobalOverride != 'rule')
      'androidGlobalOverride': androidGlobalOverride,
    if (androidGlobalDirectExceptions.isNotEmpty)
      'androidGlobalDirectExceptions': androidGlobalDirectExceptions,
    if (androidDirectProxyExceptions.isNotEmpty)
      'androidDirectProxyExceptions': androidDirectProxyExceptions,
    if (!syncExceptionsWithPortsAndLocal)
      'syncExceptionsWithPortsAndLocal': false,
  };

  factory MyPlanLocalRouting.fromJson(Map<String, Object?> json) {
    final aiRaw = json['aiOverrides'];
    final aiMap = aiRaw is Map ? Map<String, Object?>.from(aiRaw) : const {};
    final rawSlug = json['activeProfileSlug'];
    final slug = rawSlug is String && rawSlug.trim().isNotEmpty
        ? rawSlug.trim()
        : null;
    return MyPlanLocalRouting(
      anthropicMode: _validAiMode(aiMap['anthropic']),
      openaiMode: _validAiMode(aiMap['openai']),
      geminiMode: _validAiMode(aiMap['gemini']),
      othersMode: _validAiMode(aiMap['others']),
      sshProcessDirect: json['sshProcessDirect'] == true,
      localDirectEntries: List.unmodifiable(
        _stringList(json['localDirectEntries']),
      ),
      localProxyEntries: List.unmodifiable(
        _stringList(json['localProxyEntries']),
      ),
      appRoutingModes: Map.unmodifiable(
        _cleanAppModes(json['appRoutingModes']),
      ),
      activeProfileSlug: slug,
      activeProfileRules: List.unmodifiable(
        _cleanProfileRules(json['activeProfileRules']),
      ),
      nodeDisplayNames: Map.unmodifiable(
        _cleanNodeDisplayNames(json['nodeDisplayNames']),
      ),
      androidGlobalOverride: _validAndroidGlobalOverride(
        json['androidGlobalOverride'],
      ),
      androidGlobalDirectExceptions: List.unmodifiable(
        _stringList(json['androidGlobalDirectExceptions']),
      ),
      androidDirectProxyExceptions: List.unmodifiable(
        _stringList(json['androidDirectProxyExceptions']),
      ),
      syncExceptionsWithPortsAndLocal:
          json['syncExceptionsWithPortsAndLocal'] is bool
          ? json['syncExceptionsWithPortsAndLocal'] as bool
          : true,
    );
  }

  static String _validAndroidGlobalOverride(Object? raw) {
    if (raw is String && myPlanAndroidGlobalOverrides.contains(raw)) {
      return raw;
    }
    return 'rule';
  }

  static String _validAiMode(Object? raw) {
    if (raw is String && myPlanLocalAiModes.contains(raw)) {
      return raw;
    }
    return 'inherit';
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) {
      return const [];
    }
    return [
      for (final item in raw)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
  }

  static Map<String, String> _cleanAppModes(Object? raw) {
    if (raw is! Map) {
      return const {};
    }
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is String &&
          key.trim().isNotEmpty &&
          (value == 'direct' || value == 'global')) {
        result[key.trim()] = value as String;
      }
    }
    return result;
  }

  static Map<String, String> _cleanNodeDisplayNames(Object? raw) {
    if (raw is! Map) {
      return const {};
    }
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is String &&
          value is String &&
          key.trim().isNotEmpty &&
          value.trim().isNotEmpty) {
        result[key.trim()] = value.trim();
      }
    }
    return result;
  }

  static List<MyPlanRoutingProfileRule> _cleanProfileRules(Object? raw) {
    if (raw is! List) {
      return const [];
    }
    final rules = <MyPlanRoutingProfileRule>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        continue;
      }
      try {
        rules.add(
          MyPlanRoutingProfileRule.fromJson(
            Map<String, Object?>.from(item),
            index: i,
          ),
        );
      } on FormatException {
        // 迁移旧数据或读取异常条目时跳过损坏规则，防止影响整体配置
      }
    }
    return rules;
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanLocalRouting &&
        other.anthropicMode == anthropicMode &&
        other.openaiMode == openaiMode &&
        other.geminiMode == geminiMode &&
        other.othersMode == othersMode &&
        other.sshProcessDirect == sshProcessDirect &&
        _listEq.equals(other.localDirectEntries, localDirectEntries) &&
        _listEq.equals(other.localProxyEntries, localProxyEntries) &&
        _mapEq.equals(other.appRoutingModes, appRoutingModes) &&
        other.activeProfileSlug == activeProfileSlug &&
        _profileRuleEq.equals(other.activeProfileRules, activeProfileRules) &&
        _mapEq.equals(other.nodeDisplayNames, nodeDisplayNames) &&
        other.androidGlobalOverride == androidGlobalOverride &&
        _listEq.equals(
          other.androidGlobalDirectExceptions,
          androidGlobalDirectExceptions,
        ) &&
        _listEq.equals(
          other.androidDirectProxyExceptions,
          androidDirectProxyExceptions,
        ) &&
        other.syncExceptionsWithPortsAndLocal ==
            syncExceptionsWithPortsAndLocal;
  }

  @override
  int get hashCode => Object.hash(
    anthropicMode,
    openaiMode,
    geminiMode,
    othersMode,
    sshProcessDirect,
    _listEq.hash(localDirectEntries),
    _listEq.hash(localProxyEntries),
    _mapEq.hash(appRoutingModes),
    activeProfileSlug,
    _profileRuleEq.hash(activeProfileRules),
    _mapEq.hash(nodeDisplayNames),
    androidGlobalOverride,
    _listEq.hash(androidGlobalDirectExceptions),
    _listEq.hash(androidDirectProxyExceptions),
    syncExceptionsWithPortsAndLocal,
  );
}

List<String> parseMyPlanEntryLines(String raw) {
  final seen = <String>{};
  final result = <String>[];
  for (final token in raw.split(RegExp(r'[\r\n,]+'))) {
    final trimmed = token.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      result.add(trimmed);
    }
  }
  return result;
}

String? validateMyPlanHostEntries(Iterable<String> entries) {
  for (final entry in entries) {
    final trimmed = entry.trim();
    if (trimmed.isEmpty) {
      continue;
    }
    if (compileMyPlanHostEntry(trimmed, 'DIRECT') == null) {
      return trimmed;
    }
  }
  return null;
}

String? validateMyPlanExceptionEntries(
  Iterable<String> entries, {
  bool allowGeosite = true,
}) {
  for (final entry in entries) {
    final trimmed = entry.trim();
    if (trimmed.isEmpty) {
      continue;
    }
    if (compileMyPlanExceptionEntry(
          trimmed,
          'DIRECT',
          allowGeosite: allowGeosite,
        ) ==
        null) {
      return trimmed;
    }
  }
  return null;
}

String? compileMyPlanExceptionEntry(
  String rawEntry,
  String target, {
  bool allowGeosite = true,
}) {
  final trimmed = rawEntry.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  if (allowGeosite) {
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('geosite:') || lower.startsWith('geosite,')) {
      final site = trimmed.substring(8).trim().toLowerCase();
      if (site.isNotEmpty && RegExp(r'^[a-z0-9_!-]+$').hasMatch(site)) {
        return 'GEOSITE,$site,$target';
      }
      return null;
    }
    if (lower.startsWith('geoip:') || lower.startsWith('geoip,')) {
      final country = trimmed.substring(6).trim().toLowerCase();
      if (country.isNotEmpty && RegExp(r'^[a-z0-9_!-]+$').hasMatch(country)) {
        return 'GEOIP,$country,$target,no-resolve';
      }
      return null;
    }
  }
  return compileMyPlanHostEntry(trimmed, target);
}

bool isValidAndroidPackageName(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.length > 255) {
    return false;
  }
  return RegExp(
    r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$',
  ).hasMatch(trimmed);
}

String? compileMyPlanHostEntry(String rawEntry, String target) {
  final trimmed = rawEntry.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  String hostPart = trimmed;
  int? port;

  if (trimmed.startsWith('[')) {
    final closeIdx = trimmed.indexOf(']');
    if (closeIdx <= 1) {
      return null;
    }
    hostPart = trimmed.substring(1, closeIdx);
    final rest = trimmed.substring(closeIdx + 1);
    if (rest.isNotEmpty) {
      if (!rest.startsWith(':')) {
        return null;
      }
      port = _parseValidPort(rest.substring(1));
      if (port == null) {
        return null;
      }
    }
    final parsedV6 = _parseIpOrCidr(hostPart, requireV6: true);
    if (parsedV6 == null) {
      return null;
    }
    return port == null
        ? '$parsedV6,$target,no-resolve'
        : 'AND,(($parsedV6),(DST-PORT,$port)),$target';
  }

  final firstColon = trimmed.indexOf(':');
  final lastColon = trimmed.lastIndexOf(':');
  if (firstColon > 0 && firstColon == lastColon) {
    hostPart = trimmed.substring(0, firstColon);
    port = _parseValidPort(trimmed.substring(firstColon + 1));
    if (port == null) {
      return null;
    }
  }

  final ipAtom = _parseIpOrCidr(hostPart);
  if (ipAtom != null) {
    return port == null
        ? '$ipAtom,$target,no-resolve'
        : 'AND,(($ipAtom),(DST-PORT,$port)),$target';
  }

  if (hostPart.contains('/') || hostPart.contains(':')) {
    return null;
  }
  final domain = _normalizeDomain(hostPart);
  if (domain == null) {
    return null;
  }
  final domainAtom = 'DOMAIN-SUFFIX,$domain';
  return port == null
      ? '$domainAtom,$target'
      : 'AND,(($domainAtom),(DST-PORT,$port)),$target';
}

int? _parseValidPort(String raw) {
  if (!RegExp(r'^\d{1,5}$').hasMatch(raw)) {
    return null;
  }
  final value = int.tryParse(raw);
  if (value == null || value < 1 || value > 65535) {
    return null;
  }
  return value;
}

String? _parseIpOrCidr(String raw, {bool requireV6 = false}) {
  if (raw.contains('/')) {
    final parts = raw.split('/');
    if (parts.length != 2) {
      return null;
    }
    final ipPart = parts[0];
    final prefix = int.tryParse(parts[1]);
    if (prefix == null || !RegExp(r'^\d{1,3}$').hasMatch(parts[1])) {
      return null;
    }
    if (!requireV6 && _isStrictIpv4(ipPart)) {
      if (prefix < 0 || prefix > 32) {
        return null;
      }
      return 'IP-CIDR,$ipPart/$prefix';
    }
    final addr = InternetAddress.tryParse(ipPart);
    if (addr != null && addr.type == InternetAddressType.IPv6) {
      if (prefix < 0 || prefix > 128) {
        return null;
      }
      return 'IP-CIDR6,$ipPart/$prefix';
    }
    return null;
  }

  if (!requireV6 && _isStrictIpv4(raw)) {
    return 'IP-CIDR,$raw/32';
  }
  final addr = InternetAddress.tryParse(raw);
  if (addr != null && addr.type == InternetAddressType.IPv6) {
    return 'IP-CIDR6,$raw/128';
  }
  return null;
}

bool _isStrictIpv4(String raw) {
  final parts = raw.split('.');
  if (parts.length != 4) {
    return false;
  }
  for (final part in parts) {
    if (!RegExp(r'^\d{1,3}$').hasMatch(part)) {
      return false;
    }
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) {
      return false;
    }
  }
  return true;
}

String? _normalizeDomain(String raw) {
  final stripped = raw.startsWith('.') ? raw.substring(1) : raw;
  if (stripped.isEmpty || stripped.length > 253) {
    return null;
  }
  final labels = stripped.split('.');
  for (final label in labels) {
    if (label.isEmpty || label.length > 63) {
      return null;
    }
    if (label.startsWith('-') || label.endsWith('-')) {
      return null;
    }
    if (!RegExp(r'^[A-Za-z0-9-]+$').hasMatch(label)) {
      return null;
    }
  }
  if (RegExp(r'^\d+$').hasMatch(labels.last)) {
    return null;
  }
  return stripped.toLowerCase();
}

String myPlanMetaRuleProviderUrl(String geosite) =>
    'https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/$myPlanMetaRulesCommit/geo/geosite/$geosite.mrs';

/// 判定单条规则是否属于必须置于头部的一层防回环“受管节点 IP / 私有网络直连”规则。
bool isMyPlanAntiLoopDirectRule(String rawRule) {
  final trimmed = rawRule.trim();
  if (trimmed.isEmpty) {
    return false;
  }
  final parts = [for (final part in trimmed.split(',')) part.trim()];
  if (parts.length < 3 || parts.length > 4) {
    return false;
  }
  final ruleType = parts[0].toUpperCase();
  final matcher = parts[1];
  final target = parts[2].toUpperCase();
  if (target != 'DIRECT') {
    return false;
  }
  if (parts.length == 4 && parts[3].toLowerCase() != 'no-resolve') {
    return false;
  }
  if ((ruleType == 'GEOSITE' || ruleType == 'GEOIP') &&
      matcher.toLowerCase() == 'private') {
    return true;
  }
  if (ruleType == 'IP-CIDR') {
    final cidrParts = matcher.split('/');
    if (cidrParts.length != 2 || !_isStrictIpv4(cidrParts[0])) {
      return false;
    }
    final prefix = int.tryParse(cidrParts[1]);
    if (prefix == 32) {
      return true;
    }
    return _antiLoopPrivateCidrs.contains(matcher.toLowerCase());
  }
  if (ruleType == 'IP-CIDR6') {
    final cidrParts = matcher.split('/');
    if (cidrParts.length != 2) {
      return false;
    }
    final addr = InternetAddress.tryParse(cidrParts[0]);
    if (addr == null || addr.type != InternetAddressType.IPv6) {
      return false;
    }
    final prefix = int.tryParse(cidrParts[1]);
    if (prefix == 128) {
      return true;
    }
    return _antiLoopPrivateCidrs.contains(matcher.toLowerCase());
  }
  return false;
}

/// 扫描 `baseRules` 头部连续前置的防回环规则数量，确保二层规则严格插入到其后。
int countMyPlanAntiLoopPrefixRules(List<String> baseRules) {
  var count = 0;
  while (count < baseRules.length &&
      isMyPlanAntiLoopDirectRule(baseRules[count])) {
    count++;
  }
  return count;
}

/// 从防回环规则列表中提取受管节点 IP / 网段直连规则（`IP-CIDR` / `IP-CIDR6`）。
List<String> extractMyPlanManagedIpAntiLoopRules(List<String> rules) {
  final result = <String>[];
  final seen = <String>{};
  for (final raw in rules) {
    final trimmed = raw.trim();
    if (!isMyPlanAntiLoopDirectRule(trimmed)) {
      continue;
    }
    final upper = trimmed.toUpperCase();
    if (upper.startsWith('IP-CIDR,') || upper.startsWith('IP-CIDR6,')) {
      if (seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
  }
  return result;
}

List<String> applyMyPlanLocalRoutingOverlay({
  required MyPlanLocalRouting localRouting,
  required List<String> baseRules,
  required String globalTarget,
  required Map<dynamic, dynamic> rawConfig,
  required String Function(String providerName, String url)
  resolveRuleProviderPath,
  Map<String, String> nodeDisplayNames = const {},
  List<String> baseAntiLoopRules = const [],
  List<ProfileProxyMeta> proxyMeta = const [],
  List<String> globalPortDirectExceptions = const [],
  List<String> directPortProxyExceptions = const [],
}) {
  if (!localRouting.hasAnyActiveRule) {
    return baseRules;
  }

  final effectiveNodeNames = {
    ...localRouting.nodeDisplayNames,
    ...nodeDisplayNames,
  };

  final antiLoopCount = countMyPlanAntiLoopPrefixRules(baseRules);

  if (localRouting.hasActiveAndroidGlobalOverride) {
    final existingPrefix = antiLoopCount > 0
        ? baseRules.take(antiLoopCount).toList()
        : baseAntiLoopRules;
    final overrideRules = <String>[];
    final seenOverride = <String>{};
    void addOverrideRule(String line) {
      if (seenOverride.add(line)) {
        overrideRules.add(line);
      }
    }

    for (final line in extractMyPlanManagedIpAntiLoopRules(existingPrefix)) {
      addOverrideRule(line);
    }
    for (final line in existingPrefix) {
      if (line.toUpperCase().startsWith('GEOSITE,PRIVATE') ||
          line.toUpperCase().startsWith('GEOIP,PRIVATE')) {
        addOverrideRule(line);
      }
    }
    addOverrideRule('GEOSITE,private,DIRECT');
    addOverrideRule('GEOIP,private,DIRECT,no-resolve');

    if (localRouting.androidGlobalOverride == 'global_with_exceptions') {
      final exceptionSources = [
        ...localRouting.androidGlobalDirectExceptions,
        if (localRouting.syncExceptionsWithPortsAndLocal) ...[
          ...globalPortDirectExceptions,
          ...localRouting.localDirectEntries,
        ],
      ];
      for (final entry in exceptionSources) {
        final compiled = compileMyPlanExceptionEntry(entry, 'DIRECT');
        if (compiled != null) {
          addOverrideRule(compiled);
        }
      }
      if (localRouting.sshProcessDirect) {
        for (final proc in myPlanSshProcessNames) {
          addOverrideRule('PROCESS-NAME,$proc,DIRECT');
        }
      }
      for (final entry in localRouting.appRoutingModes.entries) {
        final pkg = entry.key.trim();
        if (pkg.isNotEmpty && entry.value == 'direct') {
          addOverrideRule('PROCESS-NAME,$pkg,DIRECT');
        }
      }
      addOverrideRule('MATCH,$globalTarget');
    } else {
      final exceptionSources = [
        ...localRouting.androidDirectProxyExceptions,
        if (localRouting.syncExceptionsWithPortsAndLocal) ...[
          ...directPortProxyExceptions,
          ...localRouting.localProxyEntries,
        ],
      ];
      for (final entry in exceptionSources) {
        final compiled = compileMyPlanExceptionEntry(entry, globalTarget);
        if (compiled != null) {
          addOverrideRule(compiled);
        }
      }
      for (final entry in localRouting.appRoutingModes.entries) {
        final pkg = entry.key.trim();
        if (pkg.isNotEmpty && entry.value == 'global') {
          addOverrideRule('PROCESS-NAME,$pkg,$globalTarget');
        }
      }
      addOverrideRule('MATCH,DIRECT');
    }

    return [
      ...overrideRules,
      ...baseRules.skip(antiLoopCount),
    ];
  }

  final injectedRules = <String>[];
  final seenInjected = <String>{};
  void addRule(String line) {
    if (seenInjected.add(line)) {
      injectedRules.add(line);
    }
  }

  for (final rule in localRouting.activeProfileRules) {
    final compiled = compileMyPlanProfileRule(
      rule,
      globalTarget: globalTarget,
      rawConfig: rawConfig,
      nodeDisplayNames: effectiveNodeNames,
      proxyMeta: proxyMeta,
    );
    if (compiled != null) {
      addRule(compiled);
    }
  }

  for (final entry in localRouting.appRoutingModes.entries) {
    final pkg = entry.key.trim();
    if (pkg.isEmpty) {
      continue;
    }
    switch (entry.value) {
      case 'direct':
        addRule('PROCESS-NAME,$pkg,DIRECT');
      case 'global':
        addRule('PROCESS-NAME,$pkg,$globalTarget');
    }
  }

  if (localRouting.sshProcessDirect) {
    for (final proc in myPlanSshProcessNames) {
      addRule('PROCESS-NAME,$proc,DIRECT');
    }
  }

  for (final entry in localRouting.localDirectEntries) {
    final compiled = compileMyPlanExceptionEntry(entry, 'DIRECT');
    if (compiled != null) {
      addRule(compiled);
    }
  }

  for (final entry in localRouting.localProxyEntries) {
    final compiled = compileMyPlanExceptionEntry(entry, globalTarget);
    if (compiled != null) {
      addRule(compiled);
    }
  }

  final requiredProviders = <({String provider, String geosite})>[];
  for (final slot in myPlanAiSlotKeys) {
    final mode = localRouting.aiModeOf(slot);
    if (mode == 'inherit') {
      continue;
    }
    final target = switch (mode) {
      'proxy' => globalTarget,
      'direct' => 'DIRECT',
      'reject' => 'REJECT',
      _ => null,
    };
    final spec = _aiSlotRuleProviders[slot];
    if (target == null || spec == null) {
      continue;
    }
    addRule('RULE-SET,${spec.provider},$target');
    requiredProviders.add(spec);
  }

  if (requiredProviders.isNotEmpty) {
    final existingRaw = rawConfig['rule-providers'];
    final ruleProviders = existingRaw is Map
        ? Map<String, dynamic>.from(existingRaw)
        : <String, dynamic>{};
    var changed = false;
    for (final spec in requiredProviders) {
      if (ruleProviders[spec.provider] is Map) {
        continue;
      }
      final url = myPlanMetaRuleProviderUrl(spec.geosite);
      ruleProviders[spec.provider] = {
        'type': 'http',
        'behavior': 'domain',
        'format': 'mrs',
        'interval': 86400,
        'url': url,
        'path': resolveRuleProviderPath(spec.provider, url),
      };
      changed = true;
    }
    if (changed) {
      rawConfig['rule-providers'] = ruleProviders;
    }
  }

  if (injectedRules.isEmpty) {
    return baseRules;
  }

  final hasOverlayNonDirectRule = injectedRules.any((rule) {
    final target = _extractClashRuleTarget(rule);
    return target != null && target.toUpperCase() != 'DIRECT';
  });

  final privateGuards = <String>[];
  if (hasOverlayNonDirectRule) {
    final prefixUpper = {
      for (final line in baseRules.take(antiLoopCount))
        line.trim().toUpperCase(),
    };
    if (!prefixUpper.contains('GEOSITE,PRIVATE,DIRECT')) {
      privateGuards.add('GEOSITE,private,DIRECT');
    }
    if (!prefixUpper.contains('GEOIP,PRIVATE,DIRECT,NO-RESOLVE')) {
      privateGuards.add('GEOIP,private,DIRECT,no-resolve');
    }
  }

  // 防回环插入顺序铁律：二层规则必须排在头部连续受管节点 IP / 私有网段直连规则之后
  return [
    ...baseRules.take(antiLoopCount),
    ...privateGuards,
    ...injectedRules,
    ...baseRules.skip(antiLoopCount),
  ];
}

String? _extractClashRuleTarget(String rule) {
  final parts = [for (final part in rule.split(',')) part.trim()];
  if (parts.length < 3) {
    return null;
  }
  final last = parts.last;
  if (last.toUpperCase() == 'NO-RESOLVE' && parts.length >= 4) {
    return parts[parts.length - 2];
  }
  return last;
}
