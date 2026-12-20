import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:fl_clash/models/core.dart';

import 'ports.dart';
import 'profile_rule_compiler.dart';

export 'profile_rule_compiler.dart';

String? compileMyPlanProfileRule(
  MyPlanRoutingProfileRule rule, {
  required String globalTarget,
  required Map<dynamic, dynamic> rawConfig,
  Map<String, String> nodeDisplayNames = const {},
  List<ProfileProxyMeta> proxyMeta = const [],
}) {
  if (!rule.enabled || rule.type == 'ANDROID-PACKAGE') {
    return null;
  }
  if (validateMyPlanProfileRuleValue(rule.type, rule.value) != null ||
      !isValidMyPlanProfileAction(rule.action)) {
    return null;
  }

  final normalizedValue = normalizeMyPlanProfileRuleValue(
    rule.type,
    rule.value,
  );
  final action = rule.action.trim();
  final String target;
  if (action == 'DIRECT' ||
      action == 'REJECT' ||
      action.startsWith('AI-')) {
    target = action;
  } else if (action == 'PROXY') {
    target = globalTarget;
  } else if (action.startsWith('node:')) {
    final nodeKey = action.substring(5).trim();
    target =
        resolveMyPlanProxyName(
          nodeKey,
          rawConfig,
          nodeDisplayNames: nodeDisplayNames,
          proxyMeta: proxyMeta,
        ) ??
        globalTarget;
  } else {
    target = globalTarget;
  }

  return switch (rule.type) {
    'DOMAIN' ||
    'DOMAIN-SUFFIX' ||
    'DOMAIN-KEYWORD' ||
    'DST-PORT' ||
    'PROCESS-NAME' => '${rule.type},$normalizedValue,$target',
    'IP-CIDR' => switch (compileIpOrCidrAtom(normalizedValue)) {
      final atom? => '${atom.ruleType},${atom.cidr},$target,no-resolve',
      null => null,
    },
    _ => null,
  };
}

class MyPlanRoutingProfileRule {
  final String id;
  final String type;
  final String value;
  final String action;
  final bool enabled;
  final String comment;

  const MyPlanRoutingProfileRule({
    required this.id,
    required this.type,
    required this.value,
    required this.action,
    this.enabled = true,
    this.comment = '',
  });

  MyPlanRoutingProfileRule copyWith({
    String? id,
    String? type,
    String? value,
    String? action,
    bool? enabled,
    String? comment,
  }) {
    return MyPlanRoutingProfileRule(
      id: id ?? this.id,
      type: type ?? this.type,
      value: value ?? this.value,
      action: action ?? this.action,
      enabled: enabled ?? this.enabled,
      comment: comment ?? this.comment,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type,
    'value': value,
    'action': action,
    'enabled': enabled,
    'comment': comment,
  };

  factory MyPlanRoutingProfileRule.fromJson(
    Map<String, Object?> json, {
    int? index,
  }) {
    final prefix = index == null ? '规则' : '第 ${index + 1} 条规则';
    final rawId = json['id'];
    if (rawId != null && rawId is! String) {
      throw FormatException('$prefix的 id 字段必须为字符串');
    }
    final trimmedId = (rawId as String?)?.trim() ?? '';
    final String id;
    if (trimmedId.isEmpty) {
      id = 'rule-${(index ?? 0) + 1}';
    } else {
      final idError = validateMyPlanProfileRuleId(trimmedId);
      if (idError != null) {
        throw FormatException('$prefix校验失败：$idError');
      }
      id = trimmedId;
    }
    final type = _requireNonEmptyString(
      json['type'],
      '$prefix缺少规则类型 type',
    ).trim().toUpperCase();
    if (!myPlanProfileRuleTypes.contains(type)) {
      throw FormatException('$prefix的规则类型无效：$type');
    }
    final rawValue = _requireNonEmptyString(
      json['value'],
      '$prefix缺少匹配值 value',
    );
    final valueError = validateMyPlanProfileRuleValue(type, rawValue);
    if (valueError != null) {
      throw FormatException('$prefix校验失败：$valueError');
    }
    final action = _requireNonEmptyString(
      json['action'],
      '$prefix缺少目标动作 action',
    );
    final actionError = validateMyPlanProfileAction(action);
    if (actionError != null) {
      throw FormatException('$prefix校验失败：$actionError');
    }
    final rawEnabled = json['enabled'];
    if (rawEnabled != null && rawEnabled is! bool) {
      throw FormatException('$prefix的 enabled 字段必须为布尔值');
    }
    final rawComment = json['comment'];
    if (rawComment != null && rawComment is! String) {
      throw FormatException('$prefix的 comment 字段必须为字符串');
    }
    var comment = (rawComment as String? ?? '')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('\u0000', '')
        .trim();
    if (comment.runes.length > myPlanProfileMaxCommentRunes) {
      comment = String.fromCharCodes(
        comment.runes.take(myPlanProfileMaxCommentRunes),
      );
    }

    return MyPlanRoutingProfileRule(
      id: id,
      type: type,
      value: normalizeMyPlanProfileRuleValue(type, rawValue),
      action: action.trim(),
      enabled: rawEnabled as bool? ?? true,
      comment: comment,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanRoutingProfileRule &&
        other.id == id &&
        other.type == type &&
        other.value == value &&
        other.action == action &&
        other.enabled == enabled &&
        other.comment == comment;
  }

  @override
  int get hashCode => Object.hash(id, type, value, action, enabled, comment);
}

class MyPlanProfilePortSettings {
  final bool globalEnabled;
  final int globalPort;
  final bool ruleEnabled;
  final int rulePort;
  final bool directEnabled;
  final int directPort;

  const MyPlanProfilePortSettings({
    this.globalEnabled = false,
    this.globalPort = defaultMyPlanGlobalPort,
    this.ruleEnabled = false,
    this.rulePort = defaultMyPlanRulePort,
    this.directEnabled = false,
    this.directPort = defaultMyPlanDirectPort,
  });

  factory MyPlanProfilePortSettings.fromPortSettings(MyPlanPortSettings ports) {
    return MyPlanProfilePortSettings(
      globalEnabled: ports.globalEnabled,
      globalPort: ports.globalPort,
      ruleEnabled: ports.ruleEnabled,
      rulePort: ports.rulePort,
      directEnabled: ports.directEnabled,
      directPort: ports.directPort,
    );
  }

  MyPlanPortSettings applyTo(MyPlanPortSettings current) {
    return current.copyWith(
      globalEnabled: globalEnabled,
      globalPort: globalPort,
      ruleEnabled: ruleEnabled,
      rulePort: rulePort,
      directEnabled: directEnabled,
      directPort: directPort,
    );
  }

  Map<String, Object?> toJson() => {
    'global_enabled': globalEnabled,
    'global_port': globalPort,
    'rule_enabled': ruleEnabled,
    'rule_port': rulePort,
    'direct_enabled': directEnabled,
    'direct_port': directPort,
  };

  factory MyPlanProfilePortSettings.fromJson(Map<String, Object?> json) {
    final globalEnabled = _readOptionalBool(
      json['global_enabled'] ?? json['globalEnabled'],
      'port_settings.global_enabled 必须为布尔值',
      false,
    );
    final ruleEnabled = _readOptionalBool(
      json['rule_enabled'] ?? json['ruleEnabled'],
      'port_settings.rule_enabled 必须为布尔值',
      false,
    );
    final directEnabled = _readOptionalBool(
      json['direct_enabled'] ?? json['directEnabled'],
      'port_settings.direct_enabled 必须为布尔值',
      false,
    );
    final globalPort = _readValidPort(
      json['global_port'] ?? json['globalPort'],
      'global_port',
      defaultMyPlanGlobalPort,
    );
    final rulePort = _readValidPort(
      json['rule_port'] ?? json['rulePort'],
      'rule_port',
      defaultMyPlanRulePort,
    );
    final directPort = _readValidPort(
      json['direct_port'] ?? json['directPort'],
      'direct_port',
      defaultMyPlanDirectPort,
    );
    if ({globalPort, rulePort, directPort}.length != 3) {
      throw const FormatException('独占端口配置冲突：全局、规则、直连端口不能重复');
    }
    return MyPlanProfilePortSettings(
      globalEnabled: globalEnabled,
      globalPort: globalPort,
      ruleEnabled: ruleEnabled,
      rulePort: rulePort,
      directEnabled: directEnabled,
      directPort: directPort,
    );
  }

  static int _readValidPort(Object? raw, String field, int fallback) {
    if (raw == null) {
      return fallback;
    }
    if (raw is! int || raw < 1024 || raw > 65535) {
      throw FormatException('port_settings.$field 必须是 1024～65535 之间的整数');
    }
    return raw;
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanProfilePortSettings &&
        other.globalEnabled == globalEnabled &&
        other.globalPort == globalPort &&
        other.ruleEnabled == ruleEnabled &&
        other.rulePort == rulePort &&
        other.directEnabled == directEnabled &&
        other.directPort == directPort;
  }

  @override
  int get hashCode => Object.hash(
    globalEnabled,
    globalPort,
    ruleEnabled,
    rulePort,
    directEnabled,
    directPort,
  );
}

const _ruleListEquality = ListEquality<MyPlanRoutingProfileRule>();

class MyPlanRoutingProfile {
  final String id;
  final String slug;
  final String name;
  final int schemaVersion;
  final bool isDefault;
  final List<MyPlanRoutingProfileRule> rules;
  final MyPlanProfilePortSettings portSettings;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const MyPlanRoutingProfile({
    required this.id,
    required this.slug,
    required this.name,
    this.schemaVersion = myPlanProfileSchemaVersion,
    this.isDefault = false,
    this.rules = const [],
    this.portSettings = const MyPlanProfilePortSettings(),
    this.createdAt,
    this.updatedAt,
  });

  MyPlanRoutingProfile copyWith({
    String? id,
    String? slug,
    String? name,
    int? schemaVersion,
    bool? isDefault,
    List<MyPlanRoutingProfileRule>? rules,
    MyPlanProfilePortSettings? portSettings,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return MyPlanRoutingProfile(
      id: id ?? this.id,
      slug: slug ?? this.slug,
      name: name ?? this.name,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      isDefault: isDefault ?? this.isDefault,
      rules: rules != null
          ? List<MyPlanRoutingProfileRule>.unmodifiable(rules)
          : this.rules,
      portSettings: portSettings ?? this.portSettings,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'slug': slug,
    'name': name,
    'schema_version': schemaVersion,
    'is_default': isDefault,
    'rules': [for (final rule in rules) rule.toJson()],
    'port_settings': portSettings.toJson(),
    if (createdAt != null) 'created_at': createdAt!.toUtc().toIso8601String(),
    if (updatedAt != null) 'updated_at': updatedAt!.toUtc().toIso8601String(),
  };

  String toExportJsonString({bool pretty = true}) {
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(toJson())
        : jsonEncode(toJson());
  }

  factory MyPlanRoutingProfile.fromImportJsonString(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('导入内容为空，请粘贴完整的 Profile JSON');
    }
    final Object? decoded;
    try {
      decoded = json.decode(trimmed);
    } on FormatException catch (e) {
      throw FormatException('JSON 语法格式错误：${e.message}');
    }
    if (decoded is! Map) {
      throw const FormatException('Profile JSON 顶层必须是 JSON 对象（{...}）');
    }
    final map = Map<String, Object?>.from(decoded);
    final nestedProfile = map['profile'];
    final targetMap = nestedProfile is Map && map.length == 1
        ? Map<String, Object?>.from(nestedProfile)
        : map;
    return MyPlanRoutingProfile.fromJson(targetMap);
  }

  factory MyPlanRoutingProfile.fromJson(Map<String, Object?> json) {
    final rawSchema = json['schema_version'] ?? json['schemaVersion'];
    final int schemaVersion;
    if (rawSchema == null) {
      schemaVersion = myPlanProfileSchemaVersion;
    } else if (rawSchema is int && rawSchema == myPlanProfileSchemaVersion) {
      schemaVersion = rawSchema;
    } else {
      throw FormatException(
        '不支持的 Profile 协议版本（schema_version=$rawSchema），当前仅支持版本 $myPlanProfileSchemaVersion',
      );
    }

    final rawSlug = _requireNonEmptyString(json['slug'], 'Profile 缺少有效的 slug');
    final slug = rawSlug.trim();
    if (!isValidMyPlanProfileSlug(slug)) {
      throw FormatException(
        'Profile 标识（slug="$rawSlug"）无效：仅支持小写字母、数字、连字符（-）与下划线（_）',
      );
    }
    final rawId = json['id'];
    if (rawId != null && rawId is! String) {
      throw const FormatException('Profile 的 id 字段必须为字符串');
    }
    final trimmedId = (rawId as String?)?.trim() ?? '';
    final id = trimmedId.isEmpty ? 'local-$slug' : trimmedId;

    final rawName = _requireNonEmptyString(json['name'], 'Profile 名称（name）不能为空');
    final nameError = validateMyPlanProfileName(rawName);
    if (nameError != null) {
      throw FormatException(nameError);
    }
    final name = rawName.trim();

    final isDefault = _readOptionalBool(
      json['is_default'] ?? json['isDefault'],
      'is_default 必须为布尔值',
      false,
    );

    final rawRules = json['rules'];
    if (rawRules is! List) {
      throw const FormatException('Profile 缺少 rules 数组或格式不是列表');
    }
    if (rawRules.length > myPlanProfileMaxRules) {
      throw const FormatException('规则数量不能超过 $myPlanProfileMaxRules 条');
    }
    final parsedRules = <MyPlanRoutingProfileRule>[];
    for (var i = 0; i < rawRules.length; i++) {
      final item = rawRules[i];
      if (item is! Map) {
        throw FormatException('第 ${i + 1} 条规则不是有效的 JSON 对象');
      }
      parsedRules.add(
        MyPlanRoutingProfileRule.fromJson(
          Map<String, Object?>.from(item),
          index: i,
        ),
      );
    }

    final rawPorts = json['port_settings'] ?? json['portSettings'];
    final MyPlanProfilePortSettings portSettings;
    if (rawPorts == null) {
      portSettings = const MyPlanProfilePortSettings();
    } else if (rawPorts is Map) {
      portSettings = MyPlanProfilePortSettings.fromJson(
        Map<String, Object?>.from(rawPorts),
      );
    } else {
      throw const FormatException('port_settings 格式无效，必须为 JSON 对象');
    }

    final createdAt = _readOptionalDateTime(
      json['created_at'] ?? json['createdAt'],
      'created_at',
    );
    final updatedAt = _readOptionalDateTime(
      json['updated_at'] ?? json['updatedAt'],
      'updated_at',
    );

    return MyPlanRoutingProfile(
      id: id,
      slug: slug,
      name: name,
      schemaVersion: schemaVersion,
      isDefault: isDefault,
      rules: List<MyPlanRoutingProfileRule>.unmodifiable(parsedRules),
      portSettings: portSettings,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanRoutingProfile &&
        other.id == id &&
        other.slug == slug &&
        other.name == name &&
        other.schemaVersion == schemaVersion &&
        other.isDefault == isDefault &&
        _ruleListEquality.equals(other.rules, rules) &&
        other.portSettings == portSettings &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    slug,
    name,
    schemaVersion,
    isDefault,
    _ruleListEquality.hash(rules),
    portSettings,
    createdAt,
    updatedAt,
  );
}

String _requireNonEmptyString(Object? value, String errorMessage) {
  if (value is! String || value.trim().isEmpty) {
    throw FormatException(errorMessage);
  }
  return value;
}

bool _readOptionalBool(Object? value, String errorMessage, bool fallback) {
  if (value == null) {
    return fallback;
  }
  if (value is! bool) {
    throw FormatException(errorMessage);
  }
  return value;
}

DateTime? _readOptionalDateTime(Object? value, String field) {
  if (value == null) {
    return null;
  }
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$field 时间字段必须为 ISO8601 字符串');
  }
  final parsed = DateTime.tryParse(value.trim());
  if (parsed == null) {
    throw FormatException('$field 时间格式无效：$value');
  }
  return parsed;
}
