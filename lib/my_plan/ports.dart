import 'package:collection/collection.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/clash_config.dart';

import 'cf_directions.dart';
import 'cf_settings.dart';
import 'local_routing.dart';

export 'cf_settings.dart';
export 'local_routing.dart';

const myPlanPortsPreferenceKey = 'myPlanPortSettings';
const defaultMyPlanGlobalPort = 17891;
const defaultMyPlanRulePort = 17892;
const defaultMyPlanDirectPort = 17893;
const myPlanGlobalPortSubRuleName = 'my-plan-global-sub';
const myPlanDirectPortSubRuleName = 'my-plan-direct-sub';

const _minExclusivePort = 1024;
const _maxExclusivePort = 49151;
const _portListEq = ListEquality<String>();
const _strMapEq = MapEquality<String, String>();

enum MyPlanPortKind { global, rule, direct }

class MyPlanPortSettings {
  final bool globalEnabled;
  final int globalPort;
  final bool ruleEnabled;
  final int rulePort;
  final bool directEnabled;
  final int directPort;
  final List<String> globalPortDirectExceptions;
  final List<String> directPortProxyExceptions;
  final List<CfPreference> cfPreferences;
  final CfOptimizerSettings cfOptimizerSettings;
  final Map<String, String> nodeIpVersionOverrides;
  final MyPlanLocalRouting localRouting;

  const MyPlanPortSettings({
    this.globalEnabled = false,
    this.globalPort = defaultMyPlanGlobalPort,
    this.ruleEnabled = false,
    this.rulePort = defaultMyPlanRulePort,
    this.directEnabled = false,
    this.directPort = defaultMyPlanDirectPort,
    this.globalPortDirectExceptions = const [],
    this.directPortProxyExceptions = const [],
    this.cfPreferences = const [],
    this.cfOptimizerSettings = const CfOptimizerSettings(),
    this.nodeIpVersionOverrides = const {},
    this.localRouting = const MyPlanLocalRouting(),
  });

  bool get hasAnyEnabled => globalEnabled || ruleEnabled || directEnabled;

  bool get hasAnyActiveOverlay =>
      hasAnyEnabled ||
      localRouting.hasAnyActiveRule ||
      cfOptimizerSettings.hasAnyProfileSelection ||
      nodeIpVersionOverrides.isNotEmpty ||
      cfPreferences.any(
        (choice) => choice.upload != null || choice.download != null,
      );

  MyPlanPortSettings withNodeIpVersionOverride(
    String nodeId,
    String? ipVersion,
  ) {
    final key = nodeId.trim();
    if (key.isEmpty) return this;
    final next = Map<String, String>.from(nodeIpVersionOverrides);
    final cleaned = ipVersion?.trim() ?? '';
    if (cleaned.isEmpty || !allowedNodeIpVersions.contains(cleaned)) {
      next.remove(key);
    } else {
      next[key] = cleaned;
    }
    return copyWith(nodeIpVersionOverrides: next);
  }

  CfPreference? choiceFor(int profileId, CfPlan plan) =>
      cfPreferences.firstWhereOrNull(
        (c) =>
            c.profileId == profileId &&
            c.plan == plan.plan &&
            c.revision == plan.revision,
      );

  MyPlanPortSettings withCfChoice(CfPreference choice) {
    if (cfPreferences.contains(choice)) return this;
    return copyWith(
      cfPreferences: [
        for (final current in cfPreferences)
          if (current.profileId != choice.profileId ||
              current.plan != choice.plan)
            current,
        choice,
      ],
    );
  }

  bool isEnabled(MyPlanPortKind kind) {
    return switch (kind) {
      MyPlanPortKind.global => globalEnabled,
      MyPlanPortKind.rule => ruleEnabled,
      MyPlanPortKind.direct => directEnabled,
    };
  }

  int portOf(MyPlanPortKind kind) {
    return switch (kind) {
      MyPlanPortKind.global => globalPort,
      MyPlanPortKind.rule => rulePort,
      MyPlanPortKind.direct => directPort,
    };
  }

  MyPlanPortSettings withEnabled(MyPlanPortKind kind, bool enabled) {
    return switch (kind) {
      MyPlanPortKind.global => copyWith(globalEnabled: enabled),
      MyPlanPortKind.rule => copyWith(ruleEnabled: enabled),
      MyPlanPortKind.direct => copyWith(directEnabled: enabled),
    };
  }

  MyPlanPortSettings copyWith({
    bool? globalEnabled,
    int? globalPort,
    bool? ruleEnabled,
    int? rulePort,
    bool? directEnabled,
    int? directPort,
    List<String>? globalPortDirectExceptions,
    List<String>? directPortProxyExceptions,
    List<CfPreference>? cfPreferences,
    CfOptimizerSettings? cfOptimizerSettings,
    Map<String, String>? nodeIpVersionOverrides,
    MyPlanLocalRouting? localRouting,
  }) {
    return MyPlanPortSettings(
      globalEnabled: globalEnabled ?? this.globalEnabled,
      globalPort: globalPort ?? this.globalPort,
      ruleEnabled: ruleEnabled ?? this.ruleEnabled,
      rulePort: rulePort ?? this.rulePort,
      directEnabled: directEnabled ?? this.directEnabled,
      directPort: directPort ?? this.directPort,
      globalPortDirectExceptions: globalPortDirectExceptions != null
          ? List.unmodifiable(_cleanEntryList(globalPortDirectExceptions))
          : this.globalPortDirectExceptions,
      directPortProxyExceptions: directPortProxyExceptions != null
          ? List.unmodifiable(_cleanEntryList(directPortProxyExceptions))
          : this.directPortProxyExceptions,
      cfPreferences: cfPreferences == null
          ? this.cfPreferences
          : List.unmodifiable(cfPreferences),
      cfOptimizerSettings: cfOptimizerSettings ?? this.cfOptimizerSettings,
      nodeIpVersionOverrides: nodeIpVersionOverrides == null
          ? this.nodeIpVersionOverrides
          : Map.unmodifiable(nodeIpVersionOverrides),
      localRouting: localRouting ?? this.localRouting,
    );
  }

  Map<String, Object?> toJson() => {
    'globalEnabled': globalEnabled,
    'globalPort': globalPort,
    'ruleEnabled': ruleEnabled,
    'rulePort': rulePort,
    'directEnabled': directEnabled,
    'directPort': directPort,
    if (globalPortDirectExceptions.isNotEmpty)
      'globalPortDirectExceptions': globalPortDirectExceptions,
    if (directPortProxyExceptions.isNotEmpty)
      'directPortProxyExceptions': directPortProxyExceptions,
    if (cfPreferences.isNotEmpty)
      'cfPreferences': cfPreferences.map(encodeCfPreference).toList(),
    if (cfOptimizerSettings != const CfOptimizerSettings())
      'cfOptimizerSettings': cfOptimizerSettings.toJson(),
    if (nodeIpVersionOverrides.isNotEmpty)
      'nodeIpVersionOverrides': nodeIpVersionOverrides,
    'localRouting': localRouting.toJson(),
  };

  factory MyPlanPortSettings.fromJson(Map<String, Object?> json) {
    final rawLocalRouting = json['localRouting'];
    final rawOptimizer = json['cfOptimizerSettings'];
    final choices = json['cfPreferences'];
    final rawIpVersions = json['nodeIpVersionOverrides'];
    final parsedIpVersions = <String, String>{};
    if (rawIpVersions is Map) {
      for (final entry in rawIpVersions.entries) {
        final key = entry.key.toString().trim();
        final val = entry.value?.toString().trim() ?? '';
        if (key.isNotEmpty && allowedNodeIpVersions.contains(val)) {
          parsedIpVersions[key] = val;
        }
      }
    }
    return MyPlanPortSettings(
      globalEnabled: json['globalEnabled'] == true,
      globalPort: _validPort(json['globalPort'], defaultMyPlanGlobalPort),
      ruleEnabled: json['ruleEnabled'] == true,
      rulePort: _validPort(json['rulePort'], defaultMyPlanRulePort),
      directEnabled: json['directEnabled'] == true,
      directPort: _validPort(json['directPort'], defaultMyPlanDirectPort),
      globalPortDirectExceptions: List.unmodifiable(
        _cleanEntryList(json['globalPortDirectExceptions']),
      ),
      directPortProxyExceptions: List.unmodifiable(
        _cleanEntryList(json['directPortProxyExceptions']),
      ),
      cfPreferences: choices is List
          ? List.unmodifiable(choices.cast<Map>().map(parseCfPreference))
          : const [],
      cfOptimizerSettings: rawOptimizer is Map
          ? CfOptimizerSettings.fromJson(
              Map<String, Object?>.from(rawOptimizer),
            )
          : const CfOptimizerSettings(),
      nodeIpVersionOverrides: Map.unmodifiable(parsedIpVersions),
      localRouting: rawLocalRouting is Map
          ? MyPlanLocalRouting.fromJson(
              Map<String, Object?>.from(rawLocalRouting),
            )
          : const MyPlanLocalRouting(),
    );
  }

  static int _validPort(Object? raw, int fallback) {
    if (raw is int && raw >= _minExclusivePort && raw <= _maxExclusivePort) {
      return raw;
    }
    return fallback;
  }

  static List<String> _cleanEntryList(Object? raw) {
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
    return out;
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanPortSettings &&
        other.globalEnabled == globalEnabled &&
        other.globalPort == globalPort &&
        other.ruleEnabled == ruleEnabled &&
        other.rulePort == rulePort &&
        other.directEnabled == directEnabled &&
        other.directPort == directPort &&
        _portListEq.equals(
          other.globalPortDirectExceptions,
          globalPortDirectExceptions,
        ) &&
        _portListEq.equals(
          other.directPortProxyExceptions,
          directPortProxyExceptions,
        ) &&
        const ListEquality<CfPreference>().equals(
          other.cfPreferences,
          cfPreferences,
        ) &&
        other.cfOptimizerSettings == cfOptimizerSettings &&
        _strMapEq.equals(
          other.nodeIpVersionOverrides,
          nodeIpVersionOverrides,
        ) &&
        other.localRouting == localRouting;
  }

  @override
  int get hashCode => Object.hash(
    globalEnabled,
    globalPort,
    ruleEnabled,
    rulePort,
    directEnabled,
    directPort,
    _portListEq.hash(globalPortDirectExceptions),
    _portListEq.hash(directPortProxyExceptions),
    const ListEquality<CfPreference>().hash(cfPreferences),
    cfOptimizerSettings,
    _strMapEq.hash(nodeIpVersionOverrides),
    localRouting,
  );
}

List<String> buildMyPlanGlobalPortSubRules({
  required String globalTarget,
  List<String> antiLoopRules = const [],
  List<String> directExceptions = const [],
}) {
  final rules = <String>[];
  final seen = <String>{};
  void addUnique(String line) {
    if (seen.add(line)) {
      rules.add(line);
    }
  }

  for (final line in extractMyPlanManagedIpAntiLoopRules(antiLoopRules)) {
    addUnique(line);
  }
  addUnique('GEOSITE,private,DIRECT');
  addUnique('GEOIP,private,DIRECT,no-resolve');
  for (final entry in directExceptions) {
    final compiled = compileMyPlanExceptionEntry(entry, 'DIRECT');
    if (compiled != null) {
      addUnique(compiled);
    }
  }
  addUnique('MATCH,$globalTarget');
  return rules;
}

List<String> buildMyPlanDirectPortSubRules({
  required String globalTarget,
  List<String> proxyExceptions = const [],
}) {
  final rules = <String>[];
  final seen = <String>{};
  void addUnique(String line) {
    if (seen.add(line)) {
      rules.add(line);
    }
  }

  for (final entry in proxyExceptions) {
    final compiled = compileMyPlanExceptionEntry(entry, globalTarget);
    if (compiled != null) {
      addUnique(compiled);
    }
  }
  addUnique('MATCH,DIRECT');
  return rules;
}

Map<MyPlanPortKind, String> validateMyPlanPorts({
  required Map<MyPlanPortKind, String> inputs,
  required Map<MyPlanPortKind, String> labels,
  required PatchClashConfig clashConfig,
  required AppLocalizations appLocalizations,
}) {
  final corePorts = {
    clashConfig.mixedPort,
    clashConfig.port,
    clashConfig.socksPort,
    clashConfig.redirPort,
    clashConfig.tproxyPort,
  }.where((port) => port > 0).toSet();

  final parsed = <MyPlanPortKind, int?>{
    for (final kind in MyPlanPortKind.values)
      kind: int.tryParse((inputs[kind] ?? '').trim()),
  };

  final issues = <MyPlanPortKind, String>{};
  for (final kind in MyPlanPortKind.values) {
    final raw = (inputs[kind] ?? '').trim();
    final label = labels[kind] ?? kind.name;
    if (raw.isEmpty) {
      issues[kind] = appLocalizations.emptyTip(label);
      continue;
    }
    final port = parsed[kind];
    if (port == null) {
      issues[kind] = appLocalizations.numberTip(label);
      continue;
    }
    if (port < _minExclusivePort || port > _maxExclusivePort) {
      issues[kind] = appLocalizations.portTip(label);
      continue;
    }
    final duplicateOther = MyPlanPortKind.values.any(
      (other) => other != kind && parsed[other] == port,
    );
    if (duplicateOther || corePorts.contains(port)) {
      issues[kind] = appLocalizations.portConflictTip;
    }
  }
  return issues;
}
