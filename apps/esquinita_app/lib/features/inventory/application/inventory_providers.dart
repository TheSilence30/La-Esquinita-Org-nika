import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../app/providers.dart';
import '../../../data/local/inventory_store.dart';
import '../../sync/application/sync_providers.dart';
import 'kardex.dart';

part 'inventory_providers.g.dart';

@Riverpod(keepAlive: true)
InventoryStore inventoryStore(Ref ref) =>
    InventoryStore(ref.watch(appDatabaseProvider));

@Riverpod(keepAlive: true)
KardexReader kardexReader(Ref ref) {
  final db = ref.watch(appDatabaseProvider);
  final outbox = ref.watch(outboxStoreProvider);
  return KardexReader(
    ref.watch(serverSyncProvider),
    ref.watch(inventoryStoreProvider),
    deviceName: () async {
      final id = await outbox.deviceId();
      return (await (db.select(
        db.devices,
      )..where((d) => d.id.equals(id))).getSingleOrNull())?.name;
    },
  );
}

/// The first page of [productId]'s kardex (refresh to read it again).
@riverpod
Future<KardexView> kardex(Ref ref, String productId) =>
    ref.watch(kardexReaderProvider).kardex(productId);
