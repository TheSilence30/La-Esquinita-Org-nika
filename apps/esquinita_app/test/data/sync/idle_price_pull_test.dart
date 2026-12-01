import 'package:drift/native.dart';
import 'package:esquinita_app/data/local/catalog_store.dart';
import 'package:esquinita_app/data/local/database.dart';
import 'package:esquinita_app/data/sync/outbox_store.dart';
import 'package:esquinita_app/data/sync/replica_store.dart';
import 'package:esquinita_app/data/sync/sync_client.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Nothing to push: the device is idle.
class _NoPush implements PushTransport {
  @override
  Future<List<PushResult>> push(
    List<SyncCommand> commands, {
    required int pendingOps,
  }) async => [];
}

// User, 2026-12-01: a price the Administrador changes reaches an idle
// device (nothing pending, nobody touching it) on its next idle round. The
// round is every 60 s with someone logged in; shortened here.
void main() {
  const product = '019ac000-0000-7000-8000-0000000000a1';
  const base = '019ac000-0000-7000-8000-0000000000b1';

  test(
    'an idle device gets the new price by itself on the next round',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final replicas = ReplicaStore(db);
      Map<String, Object?> page(int cents, int version) => {
        'cursor': version,
        'more': false,
        'changes': {
          if (version == 10) ...{
            'units': [
              {
                'id': '019abb00-0000-7000-8000-000000000001',
                'code': 'und',
                'name': 'Unidad',
                'kind': 'count',
                'active': true,
                'version': 1,
              },
            ],
            'products': [
              {
                'id': product,
                'internal_code': 'P1-000007',
                'name': 'Quinua',
                'description': null,
                'category_id': '019abb00-0000-7000-8000-000000000011',
                'brand_id': null,
                'base_unit_id': '019abb00-0000-7000-8000-000000000001',
                'tracks_lots': false,
                'min_stock_milli': 0,
                'active': true,
                'version': 2,
              },
            ],
          },
          'product_presentations': [
            {
              'id': base,
              'product_id': product,
              'name': 'Unidad',
              'factor_milli': 1000,
              'is_base': true,
              'retail_price_cents': cents,
              'wholesale_price_cents': null,
              'wholesale_min_milli': null,
              'active': true,
              'version': version,
            },
          ],
        },
      };
      await replicas.apply(page(1200, 10));

      // The server: after the PC's edit, the pull brings the new price.
      var serverPrice = 1200;
      var pulls = 0;
      final engine = SyncScheduler(
        SyncClient(OutboxStore(db), _NoPush()),
        pull: () async {
          pulls++;
          await replicas.apply(
            page(serverPrice, serverPrice == 1200 ? 10 : 30),
          );
        },
        idleInterval: const Duration(milliseconds: 50),
        loggedIn: () => true,
      );
      addTearDown(engine.dispose);
      final catalog = CatalogStore(db);
      Future<int> price() async => (await catalog.watchProduct(product).first)!
          .presentations
          .single
          .presentation
          .retailPriceCents;

      await engine.syncNow(); // the login round
      expect(await OutboxStore(db).pendingCount(), 0);
      expect(await price(), 1200);

      serverPrice = 1350; // the Administrador saves S/ 13.50 on the PC
      final next = engine.states.firstWhere((s) => !s.running && pulls >= 2);
      await next.timeout(const Duration(seconds: 5));
      expect(await price(), 1350); // nobody asked for a sync here
    },
  );
}
