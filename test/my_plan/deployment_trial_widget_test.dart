import 'package:fl_clash/my_plan/deployment_trial.dart';
import 'package:fl_clash/my_plan/deployment_trial_widget.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/subscription_sync.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

final _session = MyPlanSession(
  server: Uri.parse('https://example.invalid'),
  username: 'demo',
  userAccessToken: 'test',
  plan: null,
);

DeploymentTrial _trial({bool waiting = false, bool expired = false}) =>
    DeploymentTrial(
      planId: 'test-plan',
      revision: 1,
      nodeId: 'edge',
      name: 'Test edge',
      expiresAt: DateTime.now().add(Duration(minutes: expired ? -1 : 10)),
      managedAvailable: !waiting,
    );

class _Controller extends ActiveTrialNotifier {
  _Controller([this.initial]);

  final ActiveTrial? initial;
  int syncs = 0;

  @override
  Future<ActiveTrial?> build() async => initial;

  @override
  Future<void> enter(MyPlanSession session, DeploymentTrial trial) async {
    syncs++;
    state = AsyncData(
      ActiveTrial(
        profileId: 2,
        previousProfileId: null,
        trial: trial,
        accountKey: myPlanAccountKey(session),
      ),
    );
  }

  @override
  Future<void> exit() async {
    state = const AsyncData(null);
  }
}

Widget _view(_Controller controller, List<DeploymentTrial> Function() load) =>
    TestApp(
      locale: const Locale('zh'),
      overrides: [
        activeTrialProvider.overrideWith(() => controller),
        deploymentTrialsProvider(_session).overrideWith((_) async => load()),
        profilesProvider.overrideWith(() => TestProfiles()),
      ],
      child: SingleChildScrollView(
        child: DeploymentTrialWidget(
          session: _session,
          advanced: false,
          busy: false,
        ),
      ),
    );

void main() {
  testWidgets('a failed list can be retried before entering a trial', (
    tester,
  ) async {
    var fail = true;
    await tester.pumpWidget(
      _view(_Controller(), () {
        if (fail) throw StateError('offline');
        return [_trial()];
      }),
    );
    await tester.pumpAndSettle();
    fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('试用'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('no trial controls for an ordinary account', (tester) async {
    await tester.pumpWidget(_view(_Controller(), () => []));
    await tester.pumpAndSettle();
    expect(find.text('测试线路'), findsNothing);
  });

  testWidgets('refresh, try, sync and exit without an ordinary profile', (
    tester,
  ) async {
    final controller = _Controller();
    var waiting = true;
    await tester.pumpWidget(
      _view(controller, () => [_trial(waiting: waiting)]),
    );
    await tester.pumpAndSettle();
    expect(find.text('等待开放'), findsOneWidget);
    waiting = false;
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('试用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动同步'));
    await tester.pumpAndSettle();
    expect(controller.syncs, 2);
    await tester.tap(find.text('退出试用'));
    await tester.pumpAndSettle();
    expect(find.text('试用'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a removed trial no longer offers manual sync', (tester) async {
    final controller = _Controller(
      ActiveTrial(
        profileId: 2,
        previousProfileId: null,
        trial: _trial(),
        accountKey: myPlanAccountKey(_session),
      ),
    );
    await tester.pumpWidget(_view(controller, () => []));
    await tester.pumpAndSettle();
    expect(find.text('试用已结束'), findsOneWidget);
    expect(find.text('手动同步'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('expired trial can exit but cannot sync', (tester) async {
    final controller = _Controller(
      ActiveTrial(
        profileId: 2,
        previousProfileId: null,
        trial: _trial(expired: true),
        accountKey: myPlanAccountKey(_session),
      ),
    );
    await tester.pumpWidget(_view(controller, () => []));
    await tester.pumpAndSettle();
    expect(find.text('已过期'), findsOneWidget);
    expect(find.text('手动同步'), findsNothing);
    await tester.tap(find.text('退出试用'));
    await tester.pumpAndSettle();
    expect(find.text('测试线路'), findsNothing);
  });
}
