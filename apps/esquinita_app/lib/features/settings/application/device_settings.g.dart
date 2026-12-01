// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'device_settings.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// "Mantener pantalla encendida" on this device (Android only; on by
/// default): with the screen off Android pauses the app and it stops
/// syncing, so a new price would wait until someone wakes the tablet
/// (user, 2026-12-01). Kept in the device's local settings.

@ProviderFor(KeepScreenOn)
final keepScreenOnProvider = KeepScreenOnProvider._();

/// "Mantener pantalla encendida" on this device (Android only; on by
/// default): with the screen off Android pauses the app and it stops
/// syncing, so a new price would wait until someone wakes the tablet
/// (user, 2026-12-01). Kept in the device's local settings.
final class KeepScreenOnProvider
    extends $AsyncNotifierProvider<KeepScreenOn, bool> {
  /// "Mantener pantalla encendida" on this device (Android only; on by
  /// default): with the screen off Android pauses the app and it stops
  /// syncing, so a new price would wait until someone wakes the tablet
  /// (user, 2026-12-01). Kept in the device's local settings.
  KeepScreenOnProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'keepScreenOnProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$keepScreenOnHash();

  @$internal
  @override
  KeepScreenOn create() => KeepScreenOn();
}

String _$keepScreenOnHash() => r'99db51232a945b3ff84baa6007db3727d52ad3b8';

/// "Mantener pantalla encendida" on this device (Android only; on by
/// default): with the screen off Android pauses the app and it stops
/// syncing, so a new price would wait until someone wakes the tablet
/// (user, 2026-12-01). Kept in the device's local settings.

abstract class _$KeepScreenOn extends $AsyncNotifier<bool> {
  FutureOr<bool> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<bool>, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<bool>, bool>,
              AsyncValue<bool>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
