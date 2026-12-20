import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/models/core.dart';

import 'local_routing.dart';

const myPlanProfileSchemaVersion = 1;
const myPlanProfileMaxNameRunes = 64;
const myPlanProfileMaxIdBytes = 64;
const myPlanProfileMaxValueBytes = 253;
const myPlanProfileMaxRules = 512;
const myPlanProfileMaxCommentRunes = 128;

const myPlanProfileRuleTypes = <String>[
  'DOMAIN',
  'DOMAIN-SUFFIX',
  'DOMAIN-KEYWORD',
  'IP-CIDR',
  'DST-PORT',
  'PROCESS-NAME',
  'ANDROID-PACKAGE',
];

const myPlanProfileRuleBuiltInActions = <String>[
  'DIRECT',
  'PROXY',
  'REJECT',
  'AI-Anthropic',
  'AI-OpenAI',
  'AI-Gemini',
  'AI-Others',
];

final _slugPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');
final _portRangePattern = RegExp(r'^(\d{1,5})(?:-(\d{1,5}))?$');
final _domainLabelPattern = RegExp(r'^[A-Za-z0-9-]+$');
final _forbiddenRuleCharPattern = RegExp(r'[,\s\u0000-\u001F\u007F-\u009F]');

bool hasForbiddenMyPlanProfileRuleChars(String value) {
  return _forbiddenRuleCharPattern.hasMatch(value);
}

String? validateMyPlanProfileName(String rawName) {
  final trimmed = rawName.trim();
  if (trimmed.isEmpty) {
    return 'Profile 名称（name）不能为空';
  }
  if (trimmed.contains('\n') ||
      trimmed.contains('\r') ||
      trimmed.contains('\u0000') ||
      trimmed.runes.length > myPlanProfileMaxNameRunes) {
    return 'Profile 名称不能包含换行或控制字符，且长度不能超过 $myPlanProfileMaxNameRunes 个字符';
  }
  return null;
}

String? validateMyPlanProfileRuleId(String rawId) {
  final trimmed = rawId.trim();
  if (trimmed.isEmpty) {
    return '规则 id 不能为空';
  }
  if (utf8.encode(trimmed).length > myPlanProfileMaxIdBytes ||
      hasForbiddenMyPlanProfileRuleChars(trimmed)) {
    return '规则 id 最长 $myPlanProfileMaxIdBytes 字节且不能包含逗号、空格、制表符或控制字符';
  }
  return null;
}

bool isValidMyPlanProfileSlug(String slug) {
  final trimmed = slug.trim();
  return _slugPattern.hasMatch(trimmed);
}

String suggestMyPlanProfileSlug(String name) {
  final lowered = name.trim().toLowerCase();
  final sanitized = lowered
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
  if (sanitized.isEmpty) {
    return 'profile-${DateTime.now().millisecondsSinceEpoch}';
  }
  return sanitized.length > 64 ? sanitized.substring(0, 64) : sanitized;
}

bool isValidMyPlanProfileAction(String action) {
  final trimmed = action.trim();
  if (trimmed.isEmpty || hasForbiddenMyPlanProfileRuleChars(trimmed)) {
    return false;
  }
  if (myPlanProfileRuleBuiltInActions.contains(trimmed)) {
    return true;
  }
  if (trimmed.startsWith('node:')) {
    final nodeId = trimmed.substring(5).trim();
    return nodeId.isNotEmpty &&
        utf8.encode(nodeId).length <= myPlanProfileMaxIdBytes &&
        !hasForbiddenMyPlanProfileRuleChars(nodeId);
  }
  return false;
}

String? validateMyPlanProfileAction(String action) {
  final trimmed = action.trim();
  if (trimmed.isEmpty) {
    return '请选择规则目标动作';
  }
  if (trimmed.contains(',') ||
      trimmed.contains('\n') ||
      trimmed.contains('\r')) {
    return '规则目标动作不能包含逗号或换行符';
  }
  if (!isValidMyPlanProfileAction(trimmed)) {
    return '不支持的规则动作：$trimmed（可选 DIRECT/PROXY/REJECT/AI-* 或 node:<节点ID>，且节点 ID 不超过 $myPlanProfileMaxIdBytes 字节、不含空白）';
  }
  return null;
}

String? validateMyPlanProfileRuleValue(String type, String rawValue) {
  if (!myPlanProfileRuleTypes.contains(type)) {
    return '不支持的规则类型：$type';
  }
  if (rawValue.contains('\n') || rawValue.contains('\r')) {
    return '单条规则匹配值不能包含换行符，请逐条添加';
  }
  if (rawValue.contains(',')) {
    return '匹配值不能包含英文逗号（,），防止破坏分流规则格式';
  }
  if (rawValue.contains('\t')) {
    return '匹配值不能包含制表符（Tab）';
  }
  final trimmed = rawValue.trim();
  if (trimmed.isEmpty) {
    return '规则匹配值不能为空';
  }
  if (utf8.encode(trimmed).length > myPlanProfileMaxValueBytes) {
    return '规则匹配值长度不能超过 $myPlanProfileMaxValueBytes 字节';
  }

  final typeError = switch (type) {
    'DOMAIN' => _validateDomain(trimmed, allowLeadingDot: false),
    'DOMAIN-SUFFIX' => _validateDomain(trimmed, allowLeadingDot: true),
    'DOMAIN-KEYWORD' => _validateDomainKeyword(trimmed),
    'IP-CIDR' => _validateIpOrCidr(trimmed),
    'DST-PORT' => _validatePortOrRange(trimmed),
    'PROCESS-NAME' => _validateProcessName(trimmed),
    'ANDROID-PACKAGE' => isValidAndroidPackageName(trimmed)
        ? null
        : '请输入合法的 Android 应用包名（例如 com.termux）',
    _ => '不支持的规则类型：$type',
  };
  if (typeError != null) {
    return typeError;
  }
  if (hasForbiddenMyPlanProfileRuleChars(trimmed)) {
    return '匹配值不能包含空白字符或控制字符';
  }
  return null;
}

String normalizeMyPlanProfileRuleValue(String type, String rawValue) {
  final trimmed = rawValue.trim();
  return switch (type) {
    'DOMAIN' => trimmed.toLowerCase(),
    'DOMAIN-SUFFIX' =>
      (trimmed.startsWith('.') ? trimmed.substring(1) : trimmed).toLowerCase(),
    'IP-CIDR' => compileIpOrCidrAtom(trimmed)?.cidr ?? trimmed,
    _ => trimmed,
  };
}

String? _validateDomain(String raw, {required bool allowLeadingDot}) {
  if (!allowLeadingDot && raw.startsWith('.')) {
    return '精确域名不能以点（.）开头，如需后缀匹配请使用 DOMAIN-SUFFIX';
  }
  final normalized = allowLeadingDot && raw.startsWith('.')
      ? raw.substring(1)
      : raw;
  if (normalized.isEmpty ||
      normalized.length > 253 ||
      normalized.contains('/') ||
      normalized.contains(':') ||
      normalized.contains('*') ||
      RegExp(r'\s').hasMatch(normalized)) {
    return '请输入合法的域名（例如 api.openai.com，不含协议或端口）';
  }
  final labels = normalized.split('.');
  if (labels.length < 2 && normalized.toLowerCase() != 'localhost') {
    return '请输入完整域名（至少包含顶级域名，如 example.com）';
  }
  for (final label in labels) {
    if (label.isEmpty ||
        label.length > 63 ||
        label.startsWith('-') ||
        label.endsWith('-') ||
        !_domainLabelPattern.hasMatch(label)) {
      return '域名格式无效：$raw';
    }
  }
  if (RegExp(r'^\d+$').hasMatch(labels.last)) {
    return '域名格式无效（疑似 IP 地址，请选择 IP-CIDR 类型）：$raw';
  }
  return null;
}

String? _validateDomainKeyword(String raw) {
  if (RegExp(r'\s').hasMatch(raw) || raw.contains('/') || raw.contains(':')) {
    return '域名关键词不能包含空格、斜杠（/）或冒号（:）';
  }
  return null;
}

String? _validateIpOrCidr(String raw) {
  if (compileIpOrCidrAtom(raw) == null) {
    return '请输入合法的 IPv4/IPv6 地址或 CIDR 网段（例如 10.0.0.0/8 或 2001:db8::/32）';
  }
  return null;
}

String? _validatePortOrRange(String raw) {
  final match = _portRangePattern.firstMatch(raw);
  if (match == null) {
    return '端口号必须是 1～65535 之间的整数或范围（例如 443 或 8000-9000）';
  }
  final start = int.tryParse(match.group(1)!);
  final endGroup = match.group(2);
  final end = endGroup == null ? start : int.tryParse(endGroup);
  if (start == null ||
      end == null ||
      start < 1 ||
      start > 65535 ||
      end < 1 ||
      end > 65535 ||
      start > end) {
    return '端口号必须在 1～65535 之间，且起始端口不能大于结束端口';
  }
  return null;
}

String? _validateProcessName(String raw) {
  if (raw.contains('/') || raw.contains('\\')) {
    return '请填写进程名称（例如 ssh、chrome.exe），不要包含路径分隔符';
  }
  if (hasForbiddenMyPlanProfileRuleChars(raw)) {
    return '进程名称不能包含空格、制表符、逗号或控制字符';
  }
  return null;
}

({String ruleType, String cidr})? compileIpOrCidrAtom(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  if (trimmed.contains('/')) {
    final parts = trimmed.split('/');
    if (parts.length != 2) {
      return null;
    }
    final ipPart = parts[0];
    final prefixRaw = parts[1];
    if (!RegExp(r'^\d{1,3}$').hasMatch(prefixRaw)) {
      return null;
    }
    final prefix = int.tryParse(prefixRaw);
    if (prefix == null) {
      return null;
    }
    if (_isStrictIpv4(ipPart)) {
      if (prefix < 0 || prefix > 32) {
        return null;
      }
      return (ruleType: 'IP-CIDR', cidr: '$ipPart/$prefix');
    }
    final addr = InternetAddress.tryParse(ipPart);
    if (addr != null && addr.type == InternetAddressType.IPv6) {
      if (prefix < 0 || prefix > 128) {
        return null;
      }
      return (ruleType: 'IP-CIDR6', cidr: '$ipPart/$prefix');
    }
    return null;
  }

  if (_isStrictIpv4(trimmed)) {
    return (ruleType: 'IP-CIDR', cidr: '$trimmed/32');
  }
  final addr = InternetAddress.tryParse(trimmed);
  if (addr != null && addr.type == InternetAddressType.IPv6) {
    return (ruleType: 'IP-CIDR6', cidr: '$trimmed/128');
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

String? resolveMyPlanProxyName(
  String nodeIdOrName,
  Map<dynamic, dynamic> rawConfig, {
  Map<String, String> nodeDisplayNames = const {},
  List<ProfileProxyMeta> proxyMeta = const [],
}) {
  final query = nodeIdOrName.trim();
  if (query.isEmpty) {
    return null;
  }
  final entries = <({String name, String? id})>[];
  final proxiesRaw = rawConfig['proxies'];
  if (proxiesRaw is List) {
    for (final item in proxiesRaw) {
      if (item is! Map) {
        continue;
      }
      final rawName = item['name'];
      if (rawName is! String || rawName.trim().isEmpty) {
        continue;
      }
      final rawId = item['id'] ?? item['node_id'] ?? item['nodeId'];
      entries.add((
        name: rawName.trim(),
        id: rawId is String && rawId.trim().isNotEmpty ? rawId.trim() : null,
      ));
    }
  }
  if (entries.isEmpty && proxyMeta.isNotEmpty) {
    for (final meta in proxyMeta) {
      final name = meta.name.trim();
      if (name.isEmpty) {
        continue;
      }
      final rawId = meta.id.trim().isNotEmpty
          ? meta.id.trim()
          : (meta.nodeId.trim().isNotEmpty ? meta.nodeId.trim() : null);
      entries.add((name: name, id: rawId));
    }
  }
  if (entries.isEmpty) {
    return null;
  }

  for (final entry in entries) {
    if (entry.name == query || entry.id == query) {
      return entry.name;
    }
  }

  final candidateNames = <String>[
    query,
    if (nodeDisplayNames[query] case final mapped?
        when mapped.trim().isNotEmpty)
      mapped.trim(),
  ];

  for (final candidate in candidateNames) {
    final lowerCandidate = candidate.toLowerCase();
    for (final entry in entries) {
      if (entry.name == candidate ||
          entry.name.toLowerCase() == lowerCandidate) {
        return entry.name;
      }
      final stripped = _stripLeadingEmojiPrefix(entry.name);
      if (stripped == candidate || stripped.toLowerCase() == lowerCandidate) {
        return entry.name;
      }
    }
    for (final entry in entries) {
      final stripped = _stripLeadingEmojiPrefix(entry.name);
      if (_matchesNodePrefixSeparator(entry.name, candidate) ||
          _matchesNodePrefixSeparator(stripped, candidate)) {
        return entry.name;
      }
    }
  }

  return null;
}

bool _matchesNodePrefixSeparator(String name, String candidate) {
  final legacySeparator = String.fromCharCode(0x00B7);
  return name.startsWith('$candidate - ') ||
      name.startsWith('$candidate / ') ||
      name.startsWith('$candidate $legacySeparator ');
}

String _stripLeadingEmojiPrefix(String name) {
  final idx = name.indexOf(' ');
  if (idx <= 0 || idx > 8) {
    return name;
  }
  final prefix = name.substring(0, idx);
  if (!RegExp(r'[A-Za-z0-9]').hasMatch(prefix)) {
    return name.substring(idx + 1).trimLeft();
  }
  return name;
}
