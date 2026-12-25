import 'package:shared_preferences/shared_preferences.dart';

import 'cf_directions.dart';

/// Compare only like-for-like delay results. Dial evidence from multiple
/// destinations is required before scanning candidate addresses.
class CfAutoQuality {
  final _history = <int>[];
  int _bad = 0;
  DateTime? _last;

  int? get baseline {
    if (_history.length < 5 ||
        DateTime.now().difference(_last!) > const Duration(minutes: 3)) {
      return null;
    }
    final ordered = _history.toList()..sort();
    return ordered[ordered.length ~/ 2];
  }

  bool delay(int milliseconds) {
    final now = DateTime.now();
    if (_last != null && now.difference(_last!) > const Duration(minutes: 3)) {
      _history.clear();
      _bad = 0;
    }
    _last = now;
    final base = baseline;
    if (milliseconds < 0 ||
        (base != null &&
            milliseconds >= 2 * base &&
            milliseconds >= base + 150)) {
      return ++_bad >= 3;
    }
    _bad = 0;
    if (milliseconds > 0) {
      if (_history.length == 8) _history.removeAt(0);
      _history.add(milliseconds);
    }
    return false;
  }
}

/// A reconnect, restart or plan revision must not restart the auto-probe cooldown.
class CfAutoBudget {
  CfAutoBudget(
    this._prefs,
    int profileId,
    CfPlan plan, {
    this.cooldown = const Duration(hours: 1),
  }) : _key = 'my_plan_cf_last_auto_${profileId}_${plan.plan}';

  final SharedPreferences _prefs;
  final String _key;
  final Duration cooldown;

  bool due(DateTime now, {required bool degraded}) {
    if (!degraded) return false;
    final last = _prefs.getInt(_key);
    if (last == null) return true;
    return now.millisecondsSinceEpoch - last >= cooldown.inMilliseconds;
  }

  Future<void> start(DateTime now) async {
    if (!await _prefs.setInt(_key, now.millisecondsSinceEpoch)) {
      throw StateError('无法保存自动测速时间');
    }
  }
}
