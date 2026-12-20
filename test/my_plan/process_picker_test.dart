import 'dart:io';

import 'package:fl_clash/my_plan/process_picker.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  ProviderContainer buildScope(WidgetTester tester) {
    const size = Size(480, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).update((_) => size);
    return container;
  }

  group('MyPlanProcessPicker parsing & platform behavior', () {
    test('parses macOS/Linux ps output: extracts basename, filters spaces/forbidden chars & noise, deduplicates, sorts', () async {
      final calls = <(String, List<String>)>[];
      final picker = MyPlanProcessPicker(
        platformOverride: MyPlanProcessPlatform.macos,
        runProcess: (exe, args) async {
          calls.add((exe, args));
          return ProcessResult(
            0,
            0,
            '''
COMMAND
/Applications/Google Chrome.app/Contents/MacOS/Google Chrome
/usr/bin/bad,proc
/usr/bin/tab\tproc
/usr/bin/${List.filled(254, 'x').join()}
/usr/bin/ssh
-zsh
/usr/sbin/kernel_task
/System/Library/CoreServices/launchd
com.apple.WebKit.Networking
[kworker/0:1]
daemon-helper
/usr/local/bin/curl
/usr/bin/ssh

''',
            '',
          );
        },
      );

      final result = await picker.listRunningProcesses();
      expect(calls, hasLength(1));
      expect(calls.single.$1, 'ps');
      expect(calls.single.$2, ['-axo', 'comm=']);
      expect(result.isSupportedPlatform, isTrue);
      expect(result.errorMessage, isNull);
      expect(result.processes, ['curl', 'ssh', 'zsh']);
    });

    test('parses Windows tasklist CSV output: extracts .exe image names, filters spaces/forbidden chars, deduplicates and sorts', () async {
      final calls = <(String, List<String>)>[];
      final picker = MyPlanProcessPicker(
        platformOverride: MyPlanProcessPlatform.windows,
        runProcess: (exe, args) async {
          calls.add((exe, args));
          return ProcessResult(
            0,
            0,
            '''
"System Idle Process","0","Services","0","8 K"
"System","4","Services","0","128 K"
"Google Chrome.exe","1200","Console","1","180,000 K"
"bad,app.exe","1201","Console","1","12,000 K"
"tab\tapp.exe","1202","Console","1","12,000 K"
"ssh.exe","2400","Console","1","10,240 K"
"chrome.exe","3300","Console","1","234,000 K"
"chrome.exe","3301","Console","1","54,000 K"
"Code.exe","4120","Console","1","120,000 K"
"tasklist.exe","4900","Console","1","4,000 K"
INFO: No more data.
''',
            '',
          );
        },
      );

      final result = await picker.listRunningProcesses();
      expect(calls, hasLength(1));
      expect(calls.single.$1, 'tasklist');
      expect(calls.single.$2, ['/FO', 'CSV', '/NH']);
      expect(result.isSupportedPlatform, isTrue);
      expect(result.processes, ['chrome.exe', 'Code.exe', 'ssh.exe']);
    });

    test('returns empty list with desktop-only notice on mobile platforms', () async {
      var invoked = false;
      final picker = MyPlanProcessPicker(
        platformOverride: MyPlanProcessPlatform.mobile,
        runProcess: (_, _) async {
          invoked = true;
          return ProcessResult(0, 0, '', '');
        },
      );

      final result = await picker.listRunningProcesses();
      expect(invoked, isFalse);
      expect(result.isSupportedPlatform, isFalse);
      expect(result.processes, isEmpty);
      expect(result.unsupportedMessage, contains('桌面端'));
    });

    test('handles process command failure gracefully', () async {
      final picker = MyPlanProcessPicker(
        platformOverride: MyPlanProcessPlatform.linux,
        runProcess: (_, _) async => ProcessResult(0, 1, '', 'permission denied'),
      );

      final result = await picker.listRunningProcesses();
      expect(result.isSupportedPlatform, isTrue);
      expect(result.processes, isEmpty);
      expect(result.errorMessage, contains('退出码 1'));
    });
  });

  group('MyPlanProcessPickerSheet UI', () {
    testWidgets('filters processes via search box and pops selected process name', (tester) async {
      String? picked;
      final container = buildScope(tester);
      final picker = MyPlanProcessPicker(
        platformOverride: MyPlanProcessPlatform.macos,
        runProcess: (_, _) async => ProcessResult(
          0,
          0,
          '/usr/bin/ssh\n/usr/local/bin/curl\n/Applications/Google Chrome.app/Contents/MacOS/Google Chrome\n',
          '',
        ),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            locale: const Locale('zh'),
            child: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () async {
                    picked = await Navigator.of(context).push<String>(
                      HostPageRoute(
                        builder: (_) => MyPlanProcessPickerSheet(picker: picker),
                      ),
                    );
                  },
                  child: const Text('打开拾取器'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('打开拾取器'));
      await tester.pumpAndSettle();

      expect(find.text('Google Chrome'), findsNothing);
      expect(find.text('ssh'), findsOneWidget);
      expect(find.text('curl'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('my_plan_process_search')),
        'ss',
      );
      await tester.pumpAndSettle();

      expect(find.text('ssh'), findsOneWidget);
      expect(find.text('curl'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('my_plan_process_item_ssh')));
      await tester.pumpAndSettle();

      expect(picked, 'ssh');
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows desktop-only hint on mobile platform', (tester) async {
      final container = buildScope(tester);
      final picker = MyPlanProcessPicker(
        platformOverride: MyPlanProcessPlatform.mobile,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            locale: const Locale('zh'),
            child: MyPlanProcessPickerSheet(picker: picker),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('桌面端'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
