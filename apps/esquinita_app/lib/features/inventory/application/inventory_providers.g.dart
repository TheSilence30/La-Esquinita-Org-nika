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

@ProviderFor(countStore)
final countStoreProvider = CountStoreProvider._();

final class CountStoreProvider
    extends $FunctionalProvider<CountStore, CountStore, CountStore>
    with $Provider<CountStore> {
  CountStoreProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'countStoreProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$countStoreHash();

  @$internal
  @override
  $ProviderElement<CountStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  CountStore create(Ref ref) {
    return countStore(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(CountStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<CountStore>(value),
    );
  }
}

String _$countStoreHash() => r'a97c646bd77bb1a2968b4b13ab74230f2ab363ba';

/// The count open on this device, if any.

@ProviderFor(openCount)
final openCountProvider = OpenCountProvider._();

/// The count open on this device, if any.

final class OpenCountProvider
    extends
        $FunctionalProvider<
          AsyncValue<OpenCountRow>,
          OpenCountRow,
          Stream<OpenCountRow>
        >
    with $FutureModifier<OpenCountRow>, $StreamProvider<OpenCountRow> {
  /// The count open on this device, if any.
  OpenCountProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'openCountProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$openCountHash();

  @$internal
  @override
  $StreamProviderElement<OpenCountRow> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<OpenCountRow> create(Ref ref) {
    return openCount(ref);
  }
}

String _$openCountHash() => r'c141011f700dc34128c6b0f445020022791073b6';

@ProviderFor(countedLines)
final countedLinesProvider = CountedLinesFamily._();

final class CountedLinesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<CountedView>>,
          List<CountedView>,
          Stream<List<CountedView>>
        >
    with
        $FutureModifier<List<CountedView>>,
        $StreamProvider<List<CountedView>> {
  CountedLinesProvider._({
    required CountedLinesFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'countedLinesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$countedLinesHash();

  @override
  String toString() {
    return r'countedLinesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<CountedView>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<CountedView>> create(Ref ref) {
    final argument = this.argument as String;
    return countedLines(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CountedLinesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$countedLinesHash() => r'f30412e60f6e4468e72bab2ecf1044d6c19a0ee8';

final class CountedLinesFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<CountedView>>, String> {
  CountedLinesFamily._()
    : super(
        retry: null,
        name: r'countedLinesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CountedLinesProvider call(String countId) =>
      CountedLinesProvider._(argument: countId, from: this);

  @override
  String toString() => r'countedLinesProvider';
}

/// Products of the scope ([scope] and [categoryId]) not counted yet.

@ProviderFor(missingProducts)
final missingProductsProvider = MissingProductsFamily._();

/// Products of the scope ([scope] and [categoryId]) not counted yet.

final class MissingProductsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<MissingProduct>>,
          List<MissingProduct>,
          Stream<List<MissingProduct>>
        >
    with
        $FutureModifier<List<MissingProduct>>,
        $StreamProvider<List<MissingProduct>> {
  /// Products of the scope ([scope] and [categoryId]) not counted yet.
  MissingProductsProvider._({
    required MissingProductsFamily super.from,
    required (String, String, String?) super.argument,
  }) : super(
         retry: null,
         name: r'missingProductsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$missingProductsHash();

  @override
  String toString() {
    return r'missingProductsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $StreamProviderElement<List<MissingProduct>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<MissingProduct>> create(Ref ref) {
    final argument = this.argument as (String, String, String?);
    return missingProducts(ref, argument.$1, argument.$2, argument.$3);
  }

  @override
  bool operator ==(Object other) {
    return other is MissingProductsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$missingProductsHash() => r'e96728eb8392872258e408241c3f388c1580422c';

/// Products of the scope ([scope] and [categoryId]) not counted yet.

final class MissingProductsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          Stream<List<MissingProduct>>,
          (String, String, String?)
        > {
  MissingProductsFamily._()
    : super(
        retry: null,
        name: r'missingProductsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Products of the scope ([scope] and [categoryId]) not counted yet.

  MissingProductsProvider call(
    String countId,
    String scope,
    String? categoryId,
  ) => MissingProductsProvider._(
    argument: (countId, scope, categoryId),
    from: this,
  );

  @override
  String toString() => r'missingProductsProvider';
}
