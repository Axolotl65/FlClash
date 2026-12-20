import 'package:fl_clash/enum/enum.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cf_directions.dart';

/// Only new dials count. Traffic updates and close events are never samples.
class CfAutoQuality {
  int _badDials = 0;
  int _badDelays = 0;

  bool dial(ConnectionFailureKind? failure) {
    _badDials = switch (failure) {
      ConnectionFailureKind.timeout ||
      ConnectionFailureKind.unreachable ||
      ConnectionFailureKind.refused => _badDials + 1,
      _ => 0,
    };
    return _badDials >= 3;
  }

  static bool degradedDelay(int milliseconds) =>
      milliseconds == -1 || milliseconds > 1000;

  bool delay(int milliseconds) {
    _badDelays = degradedDelay(milliseconds) ? _badDelays + 1 : 0;
    return _badDelays >= 3;
  }
}

/// A reconnect, restart or plan revision must not restart the 24-hour budget.
class CfAutoBudget {
  CfAutoBudget(this._prefs, int profileId, CfPlan plan)
    : _key = 'my_plan_cf_last_auto_${profileId}_${plan.plan}';

  final SharedPreferences _prefs;
  final String _key;

  bool due(DateTime now, {required bool degraded}) {
    final last = _prefs.getInt(_key);
    if (last == null) return true;
    return degraded &&
        now.millisecondsSinceEpoch - last >=
            const Duration(days: 1).inMilliseconds;
  }

  Future<void> start(DateTime now) async {
    if (!await _prefs.setInt(_key, now.millisecondsSinceEpoch)) {
      throw StateError('无法保存自动测速时间');
    }
  }
}
