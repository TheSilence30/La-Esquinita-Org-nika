import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:esquinita_app/data/local/catalog_store.dart';
import 'package:esquinita_app/data/local/database.dart';
import 'package:esquinita_app/data/local/inventory_store.dart';
import 'package:esquinita_app/data/remote/server_api.dart';
import 'package:esquinita_app/data/sync/outbox_store.dart';
import 'package:esquinita_app/data/sync/replica_store.dart';
import 'package:esquinita_app/data/sync/server_sync.dart';
import 'package:esquinita_app/features/inventory/application/kardex.dart';
import 'package:esquinita_core/esquinita_core.dart' hide LotStock;
import 'package:flutter_test/flutter_test.dart';

const _und = '019abb00-0000-7000-8000-000000000001';
const _cat = '019abb00-0000-7000-8000-000000000011';
const _user = '019abb00-0000-7000-8000-0000000000e1';

/// Answers the kardex route with [movements], or fails like a dropped
/// connection when [offline].
class _KardexServer implements ServerApi {
  _KardexServer(this.movements);

  final List<Map<String, Object?>> movements;
  bool offline = false;

  @override
  Future<Map<String, Object?>> request(
    String method,
    String path,
    String token, {
    Map<String, Object?>? body,
  }) async {
    if (offline) throw const ApiException(ApiFailure.offline, 'timeout');
    expect(path, startsWith('/inventory/kardex?product_id='));
    return {'movements': movements, 'more': false};
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Runs every call against [api] with a dummy token (no saved login).
class _Sync implements ServerSync {
  _Sync(this.api);

  final ServerApi api;

  @override
  Future<T> authorized<T>(Future<T> Function(ServerApi api, String token) f) =>
      f(api, 'token');

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late AppDatabase db;
  late CatalogStore catalog;
  late InventoryStore inventory;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    catalog = CatalogStore(db);
    inventory = InventoryStore(db);
    final device = await OutboxStore(db).deviceId();
    await ReplicaStore(db).apply({
      'cursor': 10,
      'more': false,
      'changes': {
        'devices': [
          {
            'id': device,
            'name': 'Tablet caja',
            'platform': 'android',
            'series_prefix': 'T2',
            'barcode_digit': 2,
            'active': true,
            'version': 3,
          },
        ],
        'users': [
          {
            'id': _user,
            'username': 'Trabajo',
            'full_name': 'Trabajo',
            'pin_hash': null,
            'active': true,
            'version': 4,
          },
        ],
        'units': [
          {
            'id': _und,
            'code': 'und',
            'name': 'Unidad',
            'kind': 'count',
            'active': true,
            'version': 5,
          },
        ],
        'categories': [
          {
            'id': _cat,
            'name': 'Orgánicos',
            'sort_order': 1,
            'active': true,
            'version': 6,
          },
        ],
      },
    });
  });

  tearDown(() => db.close());

  Future<String> product({bool lots = false}) async {
    final p = CreateProduct(
      productId: uuidV7(),
      internalCode: 'T2-${uuidV7().substring(30)}',
      name: lots ? 'Yogur' : 'Quinua',
      categoryId: _cat,
      baseUnitId: _und,
      tracksLots: lots,
      presentations: [
        NewPresentation(
          id: uuidV7(),
          name: 'Unidad',
          factorMilli: 1000,
          isBase: true,
          retailPriceCents: 1200,
        ),
      ],
      initialStock: [
        if (!lots) InitialStock(movementId: uuidV7(), qtyMilli: 10000),
      ],
    );
    await catalog.recordCreateProduct(p, userId: _user);
    return p.productId;
  }

  AdjustLine line(String p, int qty, {String? lot, AdjustReason? r}) =>
      AdjustLine(
        id: uuidV7(),
        movementId: uuidV7(),
        productId: p,
        lotId: lot,
        qtyMilli: qty,
        reason: r,
      );

  Future<ProductDetail> sheet(String p) async =>
      (await catalog.watchProduct(p).first)!;

  test('a new lot and its entry count at once as local stock, with the '
      'command in the outbox', () async {
    final p = await product(lots: true);
    final lot = uuidV7();
    final a = AdjustStock(
      adjustmentId: uuidV7(),
      reason: AdjustReason.entry,
      newLots: [
        NewLot(id: lot, productId: p, lotCode: 'L-1', expiresOn: '2027-04-30'),
      ],
      lines: [line(p, 24000, lot: lot)],
    );
    final op = await inventory.recordAdjustStock(a, userId: _user);
    final d = await sheet(p);
    expect(d.localStock, isTrue);
    expect(d.stock.single.lot?.lotCode, 'L-1');
    expect(d.stock.single.qtyMilli, 24000);
    final cmd = (await OutboxStore(db).pending()).last;
    expect((cmd.opId, cmd.type), (op, 'AdjustStock'));
    expect(cmd.payload, a.toPayload());
  });

  test('a loss takes local stock out; a product with lots needs one', () async {
    final p = await product();
    await inventory.recordAdjustStock(
      AdjustStock(
        adjustmentId: uuidV7(),
        reason: AdjustReason.lossDamaged,
        lines: [line(p, -2000)],
      ),
      userId: _user,
    );
    expect((await sheet(p)).stockMilli, 8000);
    final withLots = await product(lots: true);
    expect(
      () => inventory.recordAdjustStock(
        AdjustStock(
          adjustmentId: uuidV7(),
          reason: AdjustReason.correction,
          lines: [line(withLots, -1000)],
        ),
        userId: _user,
      ),
      throwsA(isA<CatalogException>()),
    );
  });

  test('kardex: the server\'s movements with this device\'s unconfirmed on '
      'top; a rejected one is shown and does not count; offline, only this '
      'device\'s', () async {
    final p = await product();
    final out = AdjustStock(
      adjustmentId: uuidV7(),
      reason: AdjustReason.internalUse,
      authorizedBy: _user,
      lines: [line(p, -1000)],
    );
    final op = await inventory.recordAdjustStock(out, userId: _user);
    final server = _KardexServer([
      {
        'id': uuidV7(),
        'occurred_at': '2026-12-01T15:00:00.000Z',
        'type': 'initial',
        'qty_milli': 10000,
        'reason': null,
        'lot_code': null,
        'expires_on': null,
        'user': 'Trabajo',
        'device': 'PC caja',
        'authorized_by': null,
        'op_id': uuidV7(),
        'balance_milli': 10000,
      },
    ]);
    final reader = KardexReader(
      _Sync(server),
      inventory,
      deviceName: () async => 'Tablet caja',
    );
    // Online: this device's unconfirmed movements on top of the server's.
    var k = await reader.kardex(p);
    expect(k.online, isTrue);
    expect(k.rows.map((r) => (r.type, r.state, r.balanceMilli)), [
      ('adjustment', KardexState.pending, null),
      ('initial', KardexState.pending, null), // the registration, unsent too
      ('initial', KardexState.synced, 10000),
    ]);
    expect(k.rows.first.reason, 'internal_use');
    expect(k.rows.first.authorizedBy, 'Trabajo');
    expect(k.rows.first.device, 'Tablet caja');
    expect(k.rows.last.device, 'PC caja');

    server.offline = true;
    k = await reader.kardex(p);
    expect(k.online, isFalse);
    expect(k.rows.map((r) => r.state), [
      KardexState.pending,
      KardexState.pending,
    ]);
    server.offline = false;

    // The server rejected the adjustment: listed, struck, not in the stock.
    await (db.update(db.outbox)..where((o) => o.opId.equals(op))).write(
      const OutboxCompanion(
        status: Value('rejected'),
        message: Value('El equipo está dado de baja.'),
      ),
    );
    expect((await sheet(p)).stockMilli, 10000);
    k = await reader.kardex(p);
    expect(k.rows.first.state, KardexState.rejected);
    expect(k.rows.first.message, 'El equipo está dado de baja.');
  });
}
