import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../app/providers.dart';
import '../../../data/local/catalog_store.dart';
import '../../sync/application/sync_providers.dart';
import 'catalog_client.dart';

part 'catalog_providers.g.dart';

@Riverpod(keepAlive: true)
CatalogStore catalogStore(Ref ref) =>
    CatalogStore(ref.watch(appDatabaseProvider));

/// The Administrador's online edits; a sync round follows each one.
@Riverpod(keepAlive: true)
CatalogClient catalogClient(Ref ref) => CatalogClient(
  ref.watch(serverSyncProvider),
  afterChange: () => ref.read(syncEngineProvider).syncNow(),
);

/// The product list for [query] (name, internal code or barcode).
@riverpod
Stream<List<ProductSummary>> productSearch(Ref ref, String query) =>
    ref.watch(catalogStoreProvider).watchProducts(query);

@riverpod
Stream<ProductDetail?> productDetail(Ref ref, String productId) =>
    ref.watch(catalogStoreProvider).watchProduct(productId);

/// Categories, brands and units for the product form.
@riverpod
Future<CatalogOptions> catalogOptions(Ref ref) =>
    ref.watch(catalogStoreProvider).options();

/// Every category and brand, deactivated ones too.
@riverpod
Stream<CatalogNames> catalogNames(Ref ref) =>
    ref.watch(catalogStoreProvider).watchNames();

/// The price history of [productId], from the server (needs a connection).
@riverpod
Future<List<PriceChange>> priceHistory(Ref ref, String productId) =>
    ref.watch(catalogClientProvider).priceChanges(productId);
