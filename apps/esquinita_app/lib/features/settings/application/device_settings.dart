import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../app/providers.dart';
import '../../../data/local/database.dart';
import '../../../devices/screen/screen_awake.dart';

part 'device_settings.g.dart';

/// "Mantener pantalla encendida" on this device (Android only; on by
/// default): with the screen off Android pauses the app and it stops
/// syncing, so a new price would wait until someone wakes the tablet
/// (user, 2026-12-01). Kept in the device's local settings.
@Riverpod(keepAlive: true)
class KeepScreenOn extends _$KeepScreenOn {
  static const key = 'device.keep_screen_on';

  @override
  Future<bool> build() async {
    final db = ref.watch(appDatabaseProvider);
    final row = await (db.select(
      db.localSettings,
    )..where((s) => s.key.equals(key))).getSingleOrNull();
    final on = switch (row?.value) {
      'true' => true,
      'false' => false,
      _ => defaultTargetPlatform == TargetPlatform.android,
    };
    await ScreenAwake.keepOn(on: on);
    return on;
  }

  Future<void> set({required bool on}) async {
    final db = ref.read(appDatabaseProvider);
    await db
        .into(db.localSettings)
        .insertOnConflictUpdate(
          LocalSettingsCompanion.insert(key: key, value: '$on'),
        );
    await ScreenAwake.keepOn(on: on);
    state = AsyncData(on);
  }
}
