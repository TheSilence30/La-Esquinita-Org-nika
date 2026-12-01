// CloseInventoryCount through the push, against a real PostgreSQL. Set
// TEST_DATABASE_URL (CI does); without it these tests are skipped.
@Tags(['db'])
library;

import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/bootstrap.dart';
import 'package:esquinita_server/db.dart';
import 'package:esquinita_server/sync/push_service.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/schema.dart';

const _und = '019abb00-0000-7000-8000-000000000001';
const _organicos = '019abb00-0000-7000-8000-000000000011';
const _tablet = '019abd00-0000-7000-8000-0000000000d1';
const _pc = '019abd00-0000-7000-8000-0000000000d2';
const _hasher = PasswordHasher(memoryKib: 64, iterations: 1);

void main() {
  final url = testDatabaseUrl;
  if (url == null) {
    test(
      'CloseInventoryCount against PostgreSQL',
      () {},
      skip: 'set TEST_DATABASE_URL',
    );
    return;
  }

  late Pool<void> db;
  late PushService push;
  late String admin;
  late String staff;

  Future<List<Object?>> one(String sql, [Map<String, Object?>? p]) async =>
      (await db.execute(Sql.named(sql), parameters: p)).single.toList();
  Future<int> count(String sql, [Map<String, Object?>? p]) async =>
      (await one(sql, p)).single! as int;

  setUp(() async {
    db = openPool(url);
    await resetSchema(db);
    await bootstrapUsers(db, {
      'ADMIN_INITIAL_PASSWORD': 'admin-inicial-1',
      'ADMIN_INITIAL_PIN': '1234',
      'STAFF_INITIAL_PASSWORD': 'trabajo-inicial-1',
      'STAFF_INITIAL_PIN': '5678',
    }, hasher: _hasher);
    admin =
        (await one("select id from users where username = 'Administrador'"))
                .single!
            as String;
    staff =
        (await one("select id from users where username = 'Trabajo'")).single!
            as String;
    for (final (id, name, series, digit) in [
      (_tablet, 'Tablet caja', 'T1', 1),
      (_pc, 'PC caja', 'P1', 2),
    ]) {
      await db.execute(
        Sql.named('''
          insert into devices (id, name, platform, series_prefix,
                               barcode_digit, version)
          values (@d:uuid, @n:text, 'android', @s:text, @g:int4, 0)'''),
        parameters: {'d': id, 'n': name, 's': series, 'g': digit},
      );
    }
    push = PushService(db);
  });

  tearDown(() => db.close());

  Future<PushResult> send(
    String type,
    Map<String, Object?> payload, {
    String? user,
    String device = _tablet,
    DateTime? at,
  }) async => (await push.push([
    SyncCommand(
      opId: uuidV7(),
      deviceId: device,
      userId: user ?? staff,
      createdAt: at ?? DateTime.now().toUtc(),
      type: type,
      payload: payload,
    ),
  ])).single;

  /// A product registered with [stock] units (cost S/ 8.50).
  Future<String> product({bool lots = false, int stock = 10000}) async {
    final p = CreateProduct(
      productId: uuidV7(),
      internalCode: 'T1-${uuidV7().substring(24)}',
      name: lots ? 'Yogur' : 'Quinua',
      categoryId: _organicos,
      baseUnitId: _und,
      tracksLots: lots,
      unitCostCents: 850,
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
        if (!lots) InitialStock(movementId: uuidV7(), qtyMilli: stock),
      ],
    );
    expect(
      (await send(CreateProduct.type, p.toPayload())).status,
      PushStatus.applied,
    );
    return p.productId;
  }

  final countedAt = DateTime.now().toUtc().add(const Duration(minutes: 1));
  CountLine line(
    String p, {
    required int expected,
    required int counted,
    String? lot,
    DateTime? pulledAt,
  }) => CountLine(
    id: uuidV7(),
    movementId: uuidV7(),
    productId: p,
    lotId: lot,
    expectedMilli: expected,
    countedMilli: counted,
    countedAt: countedAt,
    countedBy: staff,
    pulledAt: pulledAt,
  );
  CloseInventoryCount close(
    List<CountLine> lines, {
    String? by,
    List<NewLot> lots = const [],
  }) => CloseInventoryCount(
    countId: uuidV7(),
    scope: CountScope.list,
    openedAt: DateTime.now().toUtc().subtract(const Duration(days: 2)),
    authorizedBy: by,
    newLots: lots,
    lines: lines,
  );

  Future<int> stock(String p) => count(
    'select coalesce(sum(qty_milli), 0)::int8 from stock_balances '
    'where product_id = @p:uuid',
    {'p': p},
  );

  test('the Administrador applies a count: a count movement per difference, '
      'at the time it was counted; no difference, no movement', () async {
    final a = await product();
    final b = await product();
    final c = await product(stock: 4000);
    final k = close([
      line(a, expected: 10000, counted: 9000),
      line(b, expected: 10000, counted: 10000),
      line(c, expected: 4000, counted: 0), // «No hay (0)»
    ]);
    final r = await send(CloseInventoryCount.type, k.toPayload(), user: admin);
    expect(r.status, PushStatus.applied, reason: r.message);
    expect([await stock(a), await stock(b), await stock(c)], [9000, 10000, 0]);
    expect(
      await count("select count(*) from stock_movements where type = 'count'"),
      2,
    );
    expect(
      await one(
        'select qty_milli, user_id, occurred_at, unit_cost_cents, source_type '
        "from stock_movements where type = 'count' and product_id = @p:uuid",
        {'p': a},
      ),
      [-1000, staff, isA<DateTime>(), 850, 'count_line'],
    );
    expect(
      await one(
        'select status, scope, user_id, closed_at is not null '
        'from inventory_counts',
      ),
      ['closed', 'list', admin, true],
    );
    expect(
      await count(
        'select count(*) from inventory_count_lines '
        'where counted_by = @u:uuid',
        {'u': staff},
      ),
      3,
    );
    expect(
      await count(
        "select count(*) from audit_log where action = 'inventory.count_close'",
      ),
      1,
    );
    // A resend is a duplicate: nothing twice.
    final again = await push.push([
      SyncCommand(
        opId: r.opId,
        deviceId: _tablet,
        userId: admin,
        createdAt: DateTime.now().toUtc(),
        type: CloseInventoryCount.type,
        payload: k.toPayload(),
      ),
    ]);
    expect(again.single.status, PushStatus.duplicate);
    expect(await stock(a), 9000);
  });

  test(
    'a lot found on the shelf is created; "sin lote" can be counted',
    () async {
      final p = await product(lots: true);
      final lot = uuidV7();
      final r = await send(
        CloseInventoryCount.type,
        close(
          [
            line(p, expected: 0, counted: 6000, lot: lot),
            line(p, expected: 0, counted: 0),
          ],
          lots: [NewLot(id: lot, productId: p, lotCode: 'L-9')],
        ).toPayload(),
        user: admin,
      );
      expect(r.status, PushStatus.applied, reason: r.message);
      expect(
        await count(
          'select qty_milli from stock_balances where lot_id = @l:uuid',
          {'l': lot},
        ),
        6000,
      );
    },
  );

  test('Trabajo applies only with the PIN of an Administrador who logged in '
      'on this device', () async {
    final p = await product();
    final lines = [line(p, expected: 10000, counted: 8000)];
    final refused = await send(
      CloseInventoryCount.type,
      close(lines).toPayload(),
    );
    expect(refused.status, PushStatus.rejected);
    expect(refused.message, contains('PIN de un'));
    expect(await stock(p), 10000);
    await db.execute(
      Sql.named('''
        insert into refresh_tokens (id, family_id, user_id, device_id,
                                    token_hash, expires_at)
        values (@id:uuid, @id:uuid, @u:uuid, @d:uuid, @h:text,
                now() + interval '30 days')'''),
      parameters: {'id': uuidV7(), 'u': admin, 'd': _tablet, 'h': uuidV7()},
    );
    final ok = await send(
      CloseInventoryCount.type,
      close([line(p, expected: 10000, counted: 8000)], by: admin).toPayload(),
    );
    expect(ok.status, PushStatus.applied, reason: ok.message);
    expect(await stock(p), 8000);
    expect(
      await one('select authorized_by from inventory_counts'),
      [admin],
    );
  });

  test('count_overlap: a movement of another device made before counting '
      'but received after the last pull is flagged; one already known is '
      'not', () async {
    final known = await product();
    final late = await product();
    final before = DateTime.now().toUtc().subtract(const Duration(hours: 1));
    // The PC takes 1 out of each, now (received now by the server).
    for (final p in [known, late]) {
      final r = await send(
        AdjustStock.type,
        AdjustStock(
          adjustmentId: uuidV7(),
          reason: AdjustReason.internalUse,
          lines: [
            AdjustLine(
              id: uuidV7(),
              movementId: uuidV7(),
              productId: p,
              qtyMilli: -1000,
            ),
          ],
        ).toPayload(),
        user: admin,
        device: _pc,
      );
      expect(r.status, PushStatus.applied);
    }
    final afterPc = DateTime.now().toUtc().add(const Duration(seconds: 30));
    final r = await send(
      CloseInventoryCount.type,
      close([
        // The tablet pulled after the PC's movement: its expected includes it.
        line(known, expected: 9000, counted: 9000, pulledAt: afterPc),
        // The tablet's last pull was an hour ago: it could not know.
        line(late, expected: 10000, counted: 9000, pulledAt: before),
      ]).toPayload(),
      user: admin,
    );
    expect(r.status, PushStatus.conflict);
    expect(r.message, contains('movimientos de otros equipos'));
    expect(
      await one(
        "select details->>'product_id', (details->>'qty_milli')::int8 "
        "from sync_conflicts where type = 'count_overlap'",
      ),
      [late, -1000],
    );
    // Applied anyway, not corrected: 10 − 1 (PC) − 1 (count) = 8.
    expect(await stock(late), 8000);
    expect(await stock(known), 9000);
  });

  test('a lot on a product without lots is refused, nothing written', () async {
    final p = await product();
    final r = await send(
      CloseInventoryCount.type,
      close([
        line(p, expected: 0, counted: 1000, lot: uuidV7()),
      ]).toPayload(),
      user: admin,
    );
    expect(r.status, PushStatus.rejected);
    expect(await count('select count(*) from inventory_counts'), 0);
  });
}
