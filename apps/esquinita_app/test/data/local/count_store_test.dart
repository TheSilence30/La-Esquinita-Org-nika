import 'dart:io';

import 'package:drift/native.dart';
import 'package:esquinita_app/data/local/catalog_store.dart';
import 'package:esquinita_app/data/local/count_store.dart';
import 'package:esquinita_app/data/local/database.dart';
import 'package:esquinita_app/data/local/inventory_store.dart';
import 'package:esquinita_app/data/sync/outbox_store.dart';
import 'package:esquinita_app/data/sync/replica_store.dart';
import 'package:esquinita_core/esquinita_core.dart' hide LotStock;
import 'package:flutter_test/flutter_test.dart';

const _und = '019abb00-0000-7000-8000-000000000001';
const _cat = '019abb00-0000-7000-8000-000000000011';
const _other = '019abb00-0000-7000-8000-000000000012';
const _quinua = '019ac000-0000-7000-8000-0000000000a1';
const _yogur = '019ac000-0000-7000-8000-0000000000a2';
const _te = '019ac000-0000-7000-8000-0000000000a3';
const _lot = '019ac000-0000-7000-8000-0000000000c1';
const _user = '019abb00-0000-7000-8000-0000000000e1';

void main() {
  late AppDatabase db;
  late CountStore counts;
  late ReplicaStore replicas;

  Map<String, Object?> product(
    String id,
    String name,
    String cat, {
    bool lots = false,
  }) => {
    'id': id,
    'internal_code': 'P1-${id.substring(30)}',
    'name': name,
    'description': null,
    'category_id': cat,
    'brand_id': null,
    'base_unit_id': _und,
    'tracks_lots': lots,
    'min_stock_milli': 0,
    'active': true,
    'version': 10,
  };

  Future<void> pull(
    int cursor,
    Map<String, Object?> changes, {
    String serverTime = '2026-12-02T14:00:00.000Z',
  }) => replicas.apply({
    'cursor': cursor,
    'more': false,
    'server_time': serverTime,
    'changes': changes,
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    counts = CountStore(db);
    replicas = ReplicaStore(db);
    await OutboxStore(db).deviceId();
    await pull(10, {
      'units': [
        {
          'id': _und,
          'code': 'und',
          'name': 'Unidad',
          'kind': 'count',
          'active': true,
          'version': 1,
        },
      ],
      'products': [
        product(_quinua, 'Quinua', _cat),
        product(_yogur, 'Yogur', _cat, lots: true),
        product(_te, 'Té', _other),
      ],
      'lots': [
        {
          'id': _lot,
          'product_id': _yogur,
          'lot_code': 'L-1',
          'expires_on': '2027-01-31',
          'version': 11,
        },
      ],
      'stock_balances': [
        {
          'product_id': _quinua,
          'lot_id': null,
          'qty_milli': 10000,
          'version': 12,
        },
        {
          'product_id': _yogur,
          'lot_id': _lot,
          'qty_milli': 5000,
          'version': 13,
        },
      ],
    });
  });

  tearDown(() => db.close());

  Future<CountDraftLine> lineOf(CountDraft c, String p, [String? lot]) async =>
      (await counts.line(c.id, p, lot))!;

  test('each line keeps the local stock and the server time when it was '
      'counted; one open count per device', () async {
    final c = await counts.start(scope: CountScope.all, userId: _user);
    await counts.record(
      c,
      productId: _quinua,
      lotId: null,
      qtyMilli: 9000,
      userId: _user,
    );
    final l = await lineOf(c, _quinua);
    expect((l.expectedMilli, l.countedMilli), (10000, 9000));
    expect(l.pulledAt!.isAtSameMomentAs(DateTime.utc(2026, 12, 2, 14)), isTrue);
    expect(
      () => counts.start(scope: CountScope.list, userId: _user),
      throwsA(isA<CatalogException>()),
    );
  });

  test(
    'the counting screen view: names and counted, never the expected',
    () async {
      final c = await counts.start(scope: CountScope.all, userId: _user);
      await counts.record(
        c,
        productId: _quinua,
        lotId: null,
        qtyMilli: 9000,
        userId: _user,
      );
      final v = (await counts.watchCounted(c.id).first).single;
      expect((v.name, v.countedMilli, v.unitCode), ('Quinua', 9000, 'und'));
    },
  );

  test(
    '«Sumar» with no movement in between: adds, keeps the expected',
    () async {
      final c = await counts.start(scope: CountScope.all, userId: _user);
      await counts.record(
        c,
        productId: _quinua,
        lotId: null,
        qtyMilli: 6000,
        userId: _user,
      );
      expect(await counts.canAdd(await lineOf(c, _quinua)), isTrue);
      await counts.record(
        c,
        productId: _quinua,
        lotId: null,
        qtyMilli: 3000,
        userId: _user,
      );
      final l = await lineOf(c, _quinua);
      expect((l.expectedMilli, l.countedMilli), (10000, 9000));
    },
  );

  test('«Sumar» after a movement in between is refused; «Reemplazar» '
      'takes the expected again (user, 2026-12-01)', () async {
    final c = await counts.start(scope: CountScope.all, userId: _user);
    await counts.record(
      c,
      productId: _quinua,
      lotId: null,
      qtyMilli: 6000,
      userId: _user,
    );
    // A sale (here an adjustment) of 1 while the other shelf is not counted.
    await InventoryStore(db).recordAdjustStock(
      AdjustStock(
        adjustmentId: uuidV7(),
        reason: AdjustReason.internalUse,
        lines: [
          AdjustLine(
            id: uuidV7(),
            movementId: uuidV7(),
            productId: _quinua,
            qtyMilli: -1000,
          ),
        ],
      ),
      userId: _user,
    );
    expect(await counts.canAdd(await lineOf(c, _quinua)), isFalse);
    await expectLater(
      counts.record(
        c,
        productId: _quinua,
        lotId: null,
        qtyMilli: 3000,
        userId: _user,
      ),
      throwsA(
        isA<CatalogException>().having(
          (e) => e.message,
          'message',
          'Hubo movimientos de este producto desde que se contó; vuelve a '
              'contarlo completo',
        ),
      ),
    );
    expect((await lineOf(c, _quinua)).countedMilli, 6000); // unchanged
    await counts.record(
      c,
      productId: _quinua,
      lotId: null,
      qtyMilli: 8000,
      userId: _user,
      mode: CountMode.replace,
    );
    final l = await lineOf(c, _quinua);
    expect((l.expectedMilli, l.countedMilli), (9000, 8000));
    expect(await counts.canAdd(l), isTrue); // nothing moved since the recount
  });

  test(
    'a movement brought by a pull (another device) also blocks «Sumar»',
    () async {
      final c = await counts.start(scope: CountScope.all, userId: _user);
      await counts.record(
        c,
        productId: _quinua,
        lotId: null,
        qtyMilli: 6000,
        userId: _user,
      );
      await pull(20, {
        'stock_balances': [
          {
            'product_id': _quinua,
            'lot_id': null,
            'qty_milli': 9000,
            'version': 19,
          },
        ],
      });
      expect(await counts.canAdd(await lineOf(c, _quinua)), isFalse);
    },
  );

  test('missing: active products of the scope without a line; none for a '
      'list', () async {
    final all = await counts.start(
      scope: CountScope.category,
      categoryId: _cat,
      userId: _user,
    );
    expect(
      (await counts
              .watchMissing(
                all.id,
                scope: all.scope,
                categoryId: all.categoryId,
              )
              .first)
          .map((m) => m.name),
      ['Quinua', 'Yogur'],
    );
    await counts.record(
      all,
      productId: _yogur,
      lotId: _lot,
      qtyMilli: 0,
      userId: _user,
      mode: CountMode.replace,
    ); // «No hay (0)»
    expect(
      (await counts
              .watchMissing(
                all.id,
                scope: all.scope,
                categoryId: all.categoryId,
              )
              .first)
          .map((m) => m.name),
      ['Quinua'],
    );
  });

  test(
    'closing sends the whole count, records the local count movements and '
    'keeps the draft as closed; a lot found on the shelf is created',
    () async {
      final c = await counts.start(scope: CountScope.list, userId: _user);
      await counts.record(
        c,
        productId: _quinua,
        lotId: null,
        qtyMilli: 9000,
        userId: _user,
      );
      await counts.record(
        c,
        productId: _yogur,
        lotId: _lot,
        qtyMilli: 5000,
        userId: _user,
      );
      final found = uuidV7();
      await counts.record(
        c,
        productId: _yogur,
        lotId: found,
        qtyMilli: 2000,
        userId: _user,
        newLotCode: 'L-9',
        newLotExpiresOn: '2027-06-30',
      );
      final op = await counts.close(c, userId: _user);

      final cmd = (await OutboxStore(db).pending()).single;
      expect((cmd.opId, cmd.type), (op, CloseInventoryCount.type));
      final k = CloseInventoryCount.fromPayload(cmd.payload);
      expect([
        for (final l in k.lines) (l.productId, l.differenceMilli),
      ], unorderedEquals([(_quinua, -1000), (_yogur, 0), (_yogur, 2000)]));
      expect(k.newLots.single.lotCode, 'L-9');
      expect(await counts.openCount(), isNull);
      expect(
        (await db.select(db.countDrafts).getSingle()).closedOpId,
        op, // kept, never deleted
      );
      expect(await counts.localStock(_quinua, null), 9000);
      expect(await counts.localStock(_yogur, found), 2000);
    },
  );

  test('an open count survives a restart of the app', () async {
    final dir = await Directory.systemTemp.createTemp('esq_count');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/local.db');
    var disk = AppDatabase(NativeDatabase(file));
    final c = await CountStore(disk)
        .start(scope: CountScope.list, userId: _user);
    await disk
        .into(disk.countDraftLines)
        .insert(
          CountDraftLinesCompanion.insert(
            id: uuidV7(),
            countId: c.id,
            productId: _quinua,
            lotKey: '',
            expectedMilli: 10000,
            countedMilli: 4000,
            countedAt: DateTime.utc(2026, 12, 2),
            countedBy: _user,
            movementId: uuidV7(),
          ),
        );
    await disk.close();
    disk = AppDatabase(NativeDatabase(file));
    addTearDown(disk.close);
    final again = await CountStore(disk).openCount();
    expect(again?.id, c.id);
    expect(
      (await CountStore(disk).watchLines(c.id).first).single.countedMilli,
      4000,
    );
  });

  test('a v4 database (task 6) upgrades to v5 and keeps its data', () async {
    final dir = await Directory.systemTemp.createTemp('esq_mig5');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/local.db');
    final old = AppDatabase(NativeDatabase(file));
    await CatalogStore(old).db
        .into(old.localSettings)
        .insert(
          LocalSettingsCompanion.insert(key: 'server_url', value: 'http://pc'),
        );
    await old.customStatement('DROP TABLE count_draft_lines');
    await old.customStatement('DROP TABLE count_drafts');
    await old.customStatement('PRAGMA user_version = 4');
    await old.close();
    final upgraded = AppDatabase(NativeDatabase(file));
    addTearDown(upgraded.close);
    expect(
      (await upgraded.select(upgraded.localSettings).getSingle()).value,
      'http://pc',
    );
    expect(await CountStore(upgraded).openCount(), isNull);
  });
}
