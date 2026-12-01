// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'inventory_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(inventoryStore)
final inventoryStoreProvider = InventoryStoreProvider._();

final class InventoryStoreProvider
    extends $FunctionalProvider<InventoryStore, InventoryStore, InventoryStore>
    with $Provider<InventoryStore> {
  InventoryStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inventoryStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$inventoryStoreHash();

  @$internal
  @override
  $ProviderElement<InventoryStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  InventoryStore create(Ref ref) {
    return inventoryStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(InventoryStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<InventoryStore>(value),
    );
  }
}

String _$inventoryStoreHash() => r'6b1e241575fb641812a7931cb66a74f93d571d70';

@ProviderFor(kardexReader)
final kardexReaderProvider = KardexReaderProvider._();

final class KardexReaderProvider
    extends $FunctionalProvider<KardexReader, KardexReader, KardexReader>
    with $Provider<KardexReader> {
  KardexReaderProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'kardexReaderProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$kardexReaderHash();

  @$internal
  @override
  $ProviderElement<KardexReader> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  KardexReader create(Ref ref) {
    return kardexReader(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(KardexReader value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<KardexReader>(value),
    );
  }
}

String _$kardexReaderHash() => r'e9a1036b05b92fbeeed7ec02b5c6cd517922a25d';

/// The first page of [productId]'s kardex (refresh to read it again).

@ProviderFor(kardex)
final kardexProvider = KardexFamily._();

/// The first page of [productId]'s kardex (refresh to read it again).

final class KardexProvider
    extends
        $FunctionalProvider<
          AsyncValue<KardexView>,
          KardexView,
          FutureOr<KardexView>
        >
    with $FutureModifier<KardexView>, $FutureProvider<KardexView> {
  /// The first page of [productId]'s kardex (refresh to read it again).
  KardexProvider._({
    required KardexFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'kardexProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$kardexHash();

  @override
  String toString() {
    return r'kardexProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<KardexView> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<KardexView> create(Ref ref) {
    final argument = this.argument as String;
    return kardex(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is KardexProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$kardexHash() => r'780572da324ecfeb0dbb97717693613e006337de';

/// The first page of [productId]'s kardex (refresh to read it again).

final class KardexFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<KardexView>, String> {
  KardexFamily._()
    : super(
        retry: null,
        name: r'kardexProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The first page of [productId]'s kardex (refresh to read it again).

  KardexProvider call(String productId) =>
      KardexProvider._(argument: productId, from: this);

  @override
  String toString() => r'kardexProvider';
}
