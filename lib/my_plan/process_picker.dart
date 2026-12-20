import 'dart:async';
import 'dart:io';

import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

import 'profile_rule_compiler.dart';

typedef MyPlanProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

enum MyPlanProcessPlatform { macos, linux, windows, mobile }

const _noisyUnixExactNames = <String>{
  'comm',
  'command',
  'launchd',
  'xpcproxy',
  'cfprefsd',
  'distnoted',
  'trustd',
  'notifyd',
  'windowserver',
  'loginwindow',
  'logd',
  'syslogd',
  'rsyslogd',
  'mdworker',
  'mdworker_shared',
  'mds',
  'mds_stores',
  'udevd',
  'init',
  'ps',
  'tasklist',
};

const _noisyUnixPrefixes = <String>[
  'kernel',
  'kworker',
  'kthreadd',
  'ksoftirqd',
  'kswapd',
  'migration',
  'rcu_',
  'daemon',
  'systemd-',
  'com.apple.',
];

bool isNoisyUnixProcessName(String name) {
  final lower = name.trim().toLowerCase();
  if (lower.isEmpty) {
    return true;
  }
  if (_noisyUnixExactNames.contains(lower)) {
    return true;
  }
  for (final prefix in _noisyUnixPrefixes) {
    if (lower.startsWith(prefix)) {
      return true;
    }
  }
  return false;
}

List<String> parseUnixPsProcesses(String stdout) {
  final unique = <String>{};
  for (final rawLine in stdout.split(RegExp(r'\r?\n'))) {
    var line = rawLine.trim();
    if (line.isEmpty) {
      continue;
    }
    if ((line.startsWith('[') && line.endsWith(']')) ||
        (line.startsWith('(') && line.endsWith(')'))) {
      continue;
    }
    while (line.endsWith('/') && line.length > 1) {
      line = line.substring(0, line.length - 1);
    }
    final lastSlash = line.lastIndexOf('/');
    var base = lastSlash >= 0 ? line.substring(lastSlash + 1).trim() : line;
    if (base.startsWith('-') && base.length > 1) {
      base = base.substring(1).trim();
    }
    if (validateMyPlanProfileRuleValue('PROCESS-NAME', base) != null) {
      continue;
    }
    if (isNoisyUnixProcessName(base)) {
      continue;
    }
    unique.add(base);
  }
  final sorted = unique.toList()
    ..sort((a, b) {
      final cmp = a.toLowerCase().compareTo(b.toLowerCase());
      return cmp != 0 ? cmp : a.compareTo(b);
    });
  return List.unmodifiable(sorted);
}

List<String> parseWindowsTasklistCsv(String stdout) {
  final unique = <String>{};
  for (final rawLine in stdout.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty ||
        line.startsWith('INFO:') ||
        line.startsWith('信息:')) {
      continue;
    }
    final firstField = _extractFirstCsvColumn(line);
    if (firstField == null) {
      continue;
    }
    final lastBackslash = firstField.lastIndexOf('\\');
    final lastSlash = firstField.lastIndexOf('/');
    final splitAt = lastBackslash > lastSlash ? lastBackslash : lastSlash;
    final image = splitAt >= 0
        ? firstField.substring(splitAt + 1).trim()
        : firstField.trim();
    if (!image.toLowerCase().endsWith('.exe') ||
        validateMyPlanProfileRuleValue('PROCESS-NAME', image) != null) {
      continue;
    }
    if (image.toLowerCase() == 'tasklist.exe') {
      continue;
    }
    unique.add(image);
  }
  final sorted = unique.toList()
    ..sort((a, b) {
      final cmp = a.toLowerCase().compareTo(b.toLowerCase());
      return cmp != 0 ? cmp : a.compareTo(b);
    });
  return List.unmodifiable(sorted);
}

String? _extractFirstCsvColumn(String line) {
  if (line.startsWith('"')) {
    final buffer = StringBuffer();
    var i = 1;
    while (i < line.length) {
      final char = line[i];
      if (char == '"') {
        if (i + 1 < line.length && line[i + 1] == '"') {
          buffer.write('"');
          i += 2;
          continue;
        }
        final rest = line.substring(i + 1).trimLeft();
        if (!rest.startsWith(',')) {
          return null;
        }
        return buffer.toString().trim();
      }
      buffer.write(char);
      i++;
    }
    return null;
  }
  final comma = line.indexOf(',');
  if (comma <= 0) {
    return null;
  }
  return line.substring(0, comma).trim();
}

class MyPlanProcessPickResult {
  final List<String> processes;
  final bool isSupportedPlatform;
  final String? unsupportedMessage;
  final String? errorMessage;

  const MyPlanProcessPickResult({
    required this.processes,
    required this.isSupportedPlatform,
    this.unsupportedMessage,
    this.errorMessage,
  });
}

class MyPlanProcessPicker {
  final MyPlanProcessRunner _runProcess;
  final MyPlanProcessPlatform? _platformOverride;

  MyPlanProcessPicker({
    MyPlanProcessRunner? runProcess,
    MyPlanProcessPlatform? platformOverride,
  }) : _runProcess = runProcess ?? Process.run,
       _platformOverride = platformOverride;

  MyPlanProcessPlatform get effectivePlatform {
    if (_platformOverride != null) {
      return _platformOverride;
    }
    if (Platform.isMacOS) return MyPlanProcessPlatform.macos;
    if (Platform.isLinux) return MyPlanProcessPlatform.linux;
    if (Platform.isWindows) return MyPlanProcessPlatform.windows;
    return MyPlanProcessPlatform.mobile;
  }

  Future<MyPlanProcessPickResult> listRunningProcesses() async {
    final platform = effectivePlatform;
    if (platform == MyPlanProcessPlatform.mobile) {
      return const MyPlanProcessPickResult(
        processes: [],
        isSupportedPlatform: false,
        unsupportedMessage:
            '运行中进程一键拾取仅支持桌面端（macOS / Linux / Windows），移动端请使用 Android 应用包名规则',
      );
    }

    try {
      switch (platform) {
        case MyPlanProcessPlatform.macos:
        case MyPlanProcessPlatform.linux:
          final result = await _runProcess('ps', const ['-axo', 'comm=']);
          if (result.exitCode != 0) {
            return MyPlanProcessPickResult(
              processes: const [],
              isSupportedPlatform: true,
              errorMessage: '读取系统进程列表失败（退出码 ${result.exitCode}）',
            );
          }
          return MyPlanProcessPickResult(
            processes: parseUnixPsProcesses('${result.stdout}'),
            isSupportedPlatform: true,
          );
        case MyPlanProcessPlatform.windows:
          final result = await _runProcess('tasklist', const [
            '/FO',
            'CSV',
            '/NH',
          ]);
          if (result.exitCode != 0) {
            return MyPlanProcessPickResult(
              processes: const [],
              isSupportedPlatform: true,
              errorMessage: '读取 Windows 进程列表失败（退出码 ${result.exitCode}）',
            );
          }
          return MyPlanProcessPickResult(
            processes: parseWindowsTasklistCsv('${result.stdout}'),
            isSupportedPlatform: true,
          );
        case MyPlanProcessPlatform.mobile:
          return const MyPlanProcessPickResult(
            processes: [],
            isSupportedPlatform: false,
            unsupportedMessage:
                '运行中进程一键拾取仅支持桌面端（macOS / Linux / Windows）',
          );
      }
    } catch (error) {
      return MyPlanProcessPickResult(
        processes: const [],
        isSupportedPlatform: true,
        errorMessage: '无法枚举当前运行进程：$error',
      );
    }
  }
}

final myPlanProcessPickerProvider = Provider<MyPlanProcessPicker>(
  (ref) => MyPlanProcessPicker(),
);

class MyPlanProcessPickerSheet extends ConsumerStatefulWidget {
  final MyPlanProcessPicker? picker;
  final String? initialQuery;

  const MyPlanProcessPickerSheet({
    super.key,
    this.picker,
    this.initialQuery,
  });

  @override
  ConsumerState<MyPlanProcessPickerSheet> createState() =>
      _MyPlanProcessPickerSheetState();
}

class _MyPlanProcessPickerSheetState
    extends ConsumerState<MyPlanProcessPickerSheet> {
  late final TextEditingController _searchController;
  MyPlanProcessPickResult? _result;
  var _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery ?? '';
    _searchController = TextEditingController(text: _query);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final MyPlanProcessPicker picker =
        widget.picker ?? ref.read(myPlanProcessPickerProvider);
    final loaded = await picker.listRunningProcesses();
    if (!mounted) {
      return;
    }
    setState(() {
      _result = loaded;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isZh =
        (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase() ==
        'zh';
    final result = _result;
    final lowerQuery = _query.trim().toLowerCase();
    final filtered = result == null
        ? const <String>[]
        : [
            for (final proc in result.processes)
              if (lowerQuery.isEmpty ||
                  proc.toLowerCase().contains(lowerQuery))
                proc,
          ];

    return Scaffold(
      isLoading: _loading,
      title: isZh ? '选择运行中的进程' : 'Pick Running Process',
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.refresh,
          tooltip: isZh ? '刷新进程列表' : 'Refresh',
          onPressed: _loading ? null : () => unawaited(_refresh()),
        ),
      ],
      body: Builder(
        builder: (bodyContext) {
          final colorScheme = bodyContext.colorScheme;
          return Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  bodyContext.contentTopPadding,
                  16,
                  8,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: TextField(
                    key: const ValueKey('my_plan_process_search'),
                    controller: _searchController,
                    autocorrect: false,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: InputDecoration(
                      prefixIcon: const Padding(
                        padding: EdgeInsets.all(12),
                        child: GlyphIcon(AppGlyphs.search, size: 18),
                      ),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: isZh ? '清空' : 'Clear',
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _query = '');
                              },
                              icon: const GlyphIcon(AppGlyphs.close, size: 16),
                            ),
                      hintText: isZh
                          ? '搜索进程名称（如 ssh、chrome、Code）'
                          : 'Filter process name (e.g. ssh, chrome)',
                      filled: true,
                      fillColor: colorScheme.surfaceContainerHigh,
                      border: const NoInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: _buildContent(
                  bodyContext,
                  result: result,
                  filtered: filtered,
                  isZh: isZh,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildContent(
    BuildContext context, {
    required MyPlanProcessPickResult? result,
    required List<String> filtered,
    required bool isZh,
  }) {
    if (_loading && result == null) {
      return const SizedBox.shrink();
    }
    if (result != null && !result.isSupportedPlatform) {
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          NullStatus(
            label:
                result.unsupportedMessage ??
                (isZh
                    ? '该能力为桌面端专属'
                    : 'Running process picker is desktop-only'),
            illustration: NullStatusIllustration.rules,
          ),
        ],
      );
    }
    if (result?.errorMessage case final err?) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ErrorBanner(message: err),
        ],
      );
    }
    if (filtered.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          NullStatus(
            label: isZh ? '没有匹配的运行中进程' : 'No matching running processes',
            illustration: NullStatusIllustration.rules,
          ),
        ],
      );
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        16 + context.bottomInset,
      ),
      children: [
        generateSection(
          last: true,
          footer: isZh
              ? '共 ${filtered.length} 个兼容进程（已自动过滤含空格或特殊字符的进程），点击条目即可一键填入'
              : '${filtered.length} compatible processes found (names with spaces/special chars filtered), tap to fill',
          items: [
            for (final processName in filtered)
              ListItem(
                key: ValueKey('my_plan_process_item_$processName'),
                leading: const GlyphIcon(AppGlyphs.logs),
                title: Text(
                  processName,
                  style: const TextStyle(fontFamily: 'JetBrainsMono'),
                ),
                trailing: TonalChip(
                  label: isZh ? '选用' : 'Select',
                  color: context.colorScheme.primaryContainer,
                  foregroundColor: context.colorScheme.onPrimaryContainer,
                ),
                onTap: () => Navigator.of(context).pop(processName),
              ),
          ],
        ),
      ],
    );
  }
}
