import 'package:drift/native.dart';
import 'package:esquinita_app/app/providers.dart';
import 'package:esquinita_app/data/local/database.dart';
import 'package:esquinita_app/devices/screen/screen_awake.dart';
import 'package:esquinita_app/features/settings/application/device_settings.dart';
import 'package:esquinita_app/features/settings/widgets/device_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// "Mantener pantalla encendida" (user, 2026-12-01): on by default on
// Android, kept on the device, sent to ScreenChannel.kt.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late List<bool> calls;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ScreenAwake.channel, (call) async {
          expect(call.method, 'keepOn');
          calls.add((call.arguments as Map)['on'] as bool);
          return null;
        });
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ScreenAwake.channel, null);
    await db.close();
  });

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('Android: on by default and applied at start; turned off it stays '
      'off after a restart', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final first = container();
    expect(await first.read(keepScreenOnProvider.future), isTrue);
    expect(calls, [true]);
    await first.read(keepScreenOnProvider.notifier).set(on: false);
    expect(first.read(keepScreenOnProvider).value, isFalse);
    expect(calls, [true, false]);

    final restarted = container(); // the app opened again
    expect(await restarted.read(keepScreenOnProvider.future), isFalse);
    expect(calls, [true, false, false]);
  });

  test('Windows: off and never touches the channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(await container().read(keepScreenOnProvider.future), isFalse);
    expect(calls, isEmpty);
  });

  testWidgets('the switch in Ajustes → Este equipo turns it off', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: Scaffold(body: DeviceView())),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('keep-screen-on'));
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    await tester.tap(tile);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    expect(calls.last, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });
}
