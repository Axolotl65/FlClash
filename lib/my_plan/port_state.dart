import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/method_channel_shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'ports.dart';

Future<SharedPreferences?> _safePortPreferences() async {
  if (Platform.environment.containsKey('FLUTTER_TEST') &&
      SharedPreferencesStorePlatform.instance
          is MethodChannelSharedPreferencesStore) {
    return null;
  }
  try {
    return await SharedPreferences.getInstance();
  } catch (_) {
    return null;
  }
}

Future<MyPlanPortSettings> loadMyPlanPortSettings() async {
  try {
    final prefs = await _safePortPreferences();
    final raw = prefs?.getString(myPlanPortsPreferenceKey);
    if (raw == null) {
      return const MyPlanPortSettings();
    }
    final decoded = json.decode(raw);
    if (decoded is Map) {
      return MyPlanPortSettings.fromJson(Map<String, Object?>.from(decoded));
    }
    return const MyPlanPortSettings();
  } catch (e) {
    commonPrint.log(
      'loadMyPlanPortSettings error ${e.toString()}',
      logLevel: LogLevel.warning,
    );
    return const MyPlanPortSettings();
  }
}

Future<void> saveMyPlanPortSettings(MyPlanPortSettings settings) async {
  try {
    final prefs = await _safePortPreferences();
    await prefs?.setString(
      myPlanPortsPreferenceKey,
      json.encode(settings.toJson()),
    );
  } catch (e) {
    commonPrint.log(
      'saveMyPlanPortSettings error ${e.toString()}',
      logLevel: LogLevel.warning,
    );
  }
}

class MyPlanPortSettingsNotifier extends Notifier<MyPlanPortSettings> {
  final MyPlanPortSettings _initial;

  MyPlanPortSettingsNotifier([this._initial = const MyPlanPortSettings()]);

  @override
  MyPlanPortSettings build() => _initial;

  void hydrate(MyPlanPortSettings settings) {
    if (settings == state) {
      return;
    }
    state = settings;
  }

  void update(MyPlanPortSettings Function(MyPlanPortSettings) builder) {
    final next = builder(state);
    if (next == state) {
      return;
    }
    state = next;
    unawaited(saveMyPlanPortSettings(next));
  }
}

final myPlanPortSettingsProvider =
    NotifierProvider<MyPlanPortSettingsNotifier, MyPlanPortSettings>(
      MyPlanPortSettingsNotifier.new,
    );
