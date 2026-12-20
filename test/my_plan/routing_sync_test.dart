import 'dart:async';

import 'package:fl_clash/my_plan/routing_sync.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:test/test.dart';

void main() {
  const draft = MyPlanRoutingTree(defaultOutboundId: 'a');
  const saved = MyPlanRoutingTree(defaultOutboundId: 'a', updatedAt: 'v2');
  late MyPlanRoutingSync sync;
  late List<String> calls;

  setUp(() {
    sync = MyPlanRoutingSync();
    calls = [];
  });

  void accept(MyPlanRoutingTree tree) => calls.add('accept ${tree.updatedAt}');

  Future<MyPlanRoutingTree> read() async {
    calls.add('read');
    return saved;
  }

  Future<MyPlanRoutingResult> update() async {
    calls.add('update');
    return MyPlanRoutingResult.updated;
  }

  test(
    'a failed local update retries locally without another PUT or GET',
    () async {
      await sync.save(
        draft,
        write: () async {
          calls.add('write');
          return saved;
        },
        read: read,
        accept: accept,
        updateLocal: () async {
          calls.add('failed');
          throw StateError('download failed');
        },
      );
      expect(sync.result, MyPlanRoutingResult.localFailed);
      await sync.retry(read: read, accept: accept, updateLocal: update);
      expect(sync.result, MyPlanRoutingResult.updated);
      expect(calls, ['write', 'accept v2', 'failed', 'update']);
    },
  );

  test(
    'unknown writes are read back before offering subscription import',
    () async {
      await sync.save(
        draft,
        write: () async {
          calls.add('write');
          throw TimeoutException('no response');
        },
        read: () async {
          calls.add('offline');
          throw TimeoutException('offline');
        },
        accept: accept,
        updateLocal: update,
      );
      expect(sync.result, MyPlanRoutingResult.unknown);
      await sync.retry(
        read: read,
        accept: accept,
        updateLocal: () async => MyPlanRoutingResult.importNeeded,
      );
      expect(sync.result, MyPlanRoutingResult.importNeeded);
      expect(calls, ['write', 'offline', 'read', 'accept v2']);
    },
  );

  test(
    'different cloud settings are displayed without updating the device',
    () async {
      await sync.save(
        const MyPlanRoutingTree(defaultOutboundId: 'b'),
        write: () async => throw TimeoutException('no response'),
        read: read,
        accept: accept,
        updateLocal: update,
      );
      expect(sync.result, MyPlanRoutingResult.different);
      expect(calls, ['read', 'accept v2']);
    },
  );
}
