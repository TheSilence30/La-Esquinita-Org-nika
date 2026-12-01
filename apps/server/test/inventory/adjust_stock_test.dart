// AdjustStock through the push and the kardex, against a real PostgreSQL.
// Set TEST_DATABASE_URL (CI does); without it these tests are skipped.
@Tags(['db'])
library;

import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/bootstrap.dart';
import 'package:esquinita_server/db.dart';
import 'package:esquinita_server/inventory/kardex_service.dart';
import 'package:esquinita_server/sync/push_service.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/schema.dart';

const _und = '019abb00-0000-7000-8000-000000000001';
const _organicos = '019abb00-0000-7000-8000-000000000011';
const _tablet = '019abd00-0000-7000-8000-0000000000d1';
const _hasher = PasswordHasher(memoryKib: 64, iterations: 1);

void main() {
  final url = testDatabaseUrl;
  if (url == null) {
    test(
      'AdjustStock against PostgreSQL',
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

  /// [user] logged in with the password on the tablet (a refresh token).
  Future<void> loggedInOnTablet(String user) => db.execute(
    Sql.named('''
      insert into refresh_tokens (id, family_id, user_id, device_id,
                                  token_hash, expires_at)
      values (@id:uuid, @id:uuid, @u:uuid, @d:uuid, @h:text,
              now() + interval '30 days')'''),
    parameters: {'id': uuidV7(), 'u': user, 'd': _tablet, 'h': uuidV7()},
  );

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
    await db.execute(
      Sql.named('''
        insert into devices (id, name, platform, series_prefix, barcode_digit,
                             version)
        values (@d:uuid, 'Tablet caja', 'android', 'T1', 1, 0)'''),
      parameters: {'d': _tablet},
    );
    push = PushService(db);
  });

  tearDown(() => db.close());

  SyncCommand command(String type, Map<String, Object?> payload, String user) =>
      SyncCommand(
        opId: uuidV7(),
        deviceId: _tablet,
        userId: user,
        createdAt: DateTime.now().toUtc(),
        type: type,
        payload: payload,
      );

  Future<PushResult> send(AdjustStock a, {String? user}) async =>
      (await push.push([
        command(AdjustStock.type, a.toPayload(), user ?? staff),
      ])).single;

  /// A product registered by Trabajo with [stock] units (cost S/ 8.50).
  Future<String> product({bool lots = false, int stock = 10000}) async {
    final p = CreateProduct(
      productId: uuidV7(),
      internalCode: 'T1-${uuidV7().substring(24)}',
      name: lots ? 'Yogur griego' : 'Quinua',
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
    final r = await push.push([
      command(CreateProduct.type, p.toPayload(), staff),
    ]);
    expect(r.single.status, PushStatus.applied);
    return p.productId;
  }

  AdjustLine line(String product, int qty, {String? lot, AdjustReason? r}) =>
      AdjustLine(
        id: uuidV7(),
        movementId: uuidV7(),
        productId: product,
        lotId: lot,
        qtyMilli: qty,
        reason: r,
      );

  Future<int> stock(String product, {String? lot, bool anyLot = true}) => count(
    anyLot
        ? 'select coalesce(sum(qty_milli), 0)::int8 from stock_balances '
              'where product_id = @p:uuid'
        : 'select coalesce(sum(qty_milli), 0)::int8 from stock_balances '
              'where product_id = @p:uuid '
              'and lot_id is not distinct from @l:uuid',
    {'p': product, if (!anyLot) 'l': lot},
  );

  Future<List<Object?>> costs(String product) => one(
    'select avg_cost_cents, last_cost_cents, on_hand_milli '
    'from product_costs where product_id = @p:uuid',
    {'p': product},
  );

  test('Trabajo adds a new lot without PIN; a cost from Trabajo does not '
      'move the average', () async {
    final p = await product(lots: true);
    final lot = uuidV7();
    final r = await send(
      AdjustStock(
        adjustmentId: uuidV7(),
        reason: AdjustReason.entry,
        unitCostCents: 990, // Trabajo cannot see costs: ignored
        newLots: [
          NewLot(
            id: lot,
            productId: p,
            lotCode: 'L-0425',
            expiresOn: '2027-04-30',
          ),
        ],
        lines: [line(p, 24000, lot: lot)],
      ),
    );
    expect(r.status, PushStatus.applied, reason: r.message);
    expect(
      await one(
        'select lot_code, expires_on::text from lots where id = @l:uuid',
        {'l': lot},
      ),
      ['L-0425', '2027-04-30'],
    );
    expect(await stock(p, lot: lot, anyLot: false), 24000);
    expect(await costs(p), [850, 850, 24000]);
    expect(
      await one(
        'select type, reason, unit_cost_cents, user_id from stock_movements '
        "where source_type = 'adjustment_line'",
      ),
      ['adjustment', 'entry', 850, staff],
    );
  });

  test('the Administrador adds a lot with a cost: the average moves like a '
      'receipt (§3.4)', () async {
    final p = await product(lots: true);
    final first = uuidV7();
    final second = uuidV7();
    Future<void> entry(String lot, String code, int qty, int cost) async {
      final r = await send(
        AdjustStock(
          adjustmentId: uuidV7(),
          reason: AdjustReason.entry,
          unitCostCents: cost,
          newLots: [NewLot(id: lot, productId: p, lotCode: code)],
          lines: [line(p, qty, lot: lot)],
        ),
        user: admin,
      );
      expect(r.status, PushStatus.applied, reason: r.message);
    }

    await entry(first, 'A', 10000, 800); // nothing held: takes 8.00
    expect(await costs(p), [800, 800, 10000]);
    await entry(second, 'B', 10000, 900); // (10×8 + 10×9) / 20
    expect(await costs(p), [850, 900, 20000]);
    expect(
      await count(
        'select unit_cost_cents from stock_movements where lot_id = @l:uuid',
        {'l': second},
      ),
      900,
    );
  });

  test('«¿Son de este lote?»: the stock sold without lot moves into the new '
      'lot; the total does not change', () async {
    final p = await product(lots: true);
    // Sold 3 before the product had a lot (Phase 3 sells "sin lote").
    await db.execute(
      Sql.named('''
        insert into stock_movements (id, product_id, qty_milli, type,
          source_type, source_id, device_id, user_id, occurred_at)
        values (@id:uuid, @p:uuid, -3000, 'sale', 'sale_item_lot', @id:uuid,
                @d:uuid, @u:uuid, now())'''),
      parameters: {'id': uuidV7(), 'p': p, 'd': _tablet, 'u': staff},
    );
    final lot = uuidV7();
    final r = await send(
      AdjustStock(
        adjustmentId: uuidV7(),
        reason: AdjustReason.entry,
        newLots: [NewLot(id: lot, productId: p, lotCode: 'L-1')],
        lines: [
          line(p, 12000, lot: lot),
          line(p, 3000, r: AdjustReason.lotAssignment),
          line(p, -3000, lot: lot, r: AdjustReason.lotAssignment),
        ],
      ),
    );
    expect(r.status, PushStatus.applied, reason: r.message);
    expect(await stock(p, anyLot: false), 0); // "sin lote" back to 0
    expect(await stock(p, lot: lot, anyLot: false), 9000);
    expect(await stock(p), 9000);
  });

  test(
    'an existing lot (same code and expiry) is used, not repeated',
    () async {
      final p = await product(lots: true);
      final a = uuidV7();
      final b = uuidV7();
      for (final lot in [a, b]) {
        await send(
          AdjustStock(
            adjustmentId: uuidV7(),
            reason: AdjustReason.entry,
            newLots: [
              NewLot(
                id: lot,
                productId: p,
                lotCode: 'L-9',
                expiresOn: '2027-01-31',
              ),
            ],
            lines: [line(p, 5000, lot: lot)],
          ),
        );
      }
      expect(
        await count('select count(*) from lots where product_id = @p:uuid', {
          'p': p,
        }),
        1,
      );
      expect(await stock(p, lot: a, anyLot: false), 10000);
    },
  );

  test('Trabajo cannot take stock out without an Administrador PIN; nothing '
      'changes', () async {
    final p = await product();
    final r = await send(
      AdjustStock(
        adjustmentId: uuidV7(),
        reason: AdjustReason.lossDamaged,
        lines: [line(p, -2000)],
      ),
    );
    expect(r.status, PushStatus.rejected);
    expect(r.message, contains('PIN de un Administrador'));
    expect(await stock(p), 10000);
    expect(await count('select count(*) from stock_adjustments'), 0);
  });

  test(
    'a loss authorized with the PIN of an Administrador who logged in on '
    'this device: stock_losses, audit and kardex say who authorized',
    () async {
      final p = await product();
      await loggedInOnTablet(admin);
      final a = AdjustStock(
        adjustmentId: uuidV7(),
        reason: AdjustReason.lossExpired,
        notes: 'Bolsas rotas',
        authorizedBy: admin,
        lines: [line(p, -2000)],
      );
      final r = await send(a);
      expect(r.status, PushStatus.applied, reason: r.message);
      expect(await stock(p), 8000);
      expect(
        await one(
          'select qty_milli, reason, unit_cost_cents from stock_losses',
        ),
        [2000, 'expired', 850],
      );
      expect(
        await one(
          'select user_id, authorized_by, reason from audit_log '
          "where action = 'inventory.adjust'",
        ),
        [staff, admin, 'loss_expired'],
      );
      final k = await KardexService(db).kardex(p);
      final rows = k['movements']! as List;
      final loss = rows.first as Map<String, Object?>;
      expect(
        [
          loss['type'],
          loss['qty_milli'],
          loss['reason'],
          loss['authorized_by'],
          loss['balance_milli'],
          loss['device'],
        ],
        ['loss', -2000, 'loss_expired', 'Administrador', 8000, 'Tablet caja'],
      );
      expect(loss.containsKey('unit_cost_cents'), isFalse); // no costs asked
      final initial = rows.last as Map<String, Object?>;
      expect([initial['type'], initial['balance_milli']], ['initial', 10000]);
      expect(
        ((await KardexService(db).kardex(p, withCost: true))['movements']!
                as List)
            .first,
        containsPair('unit_cost_cents', 850),
      );

      // A resend is a duplicate: nothing twice.
      final again = await push.push([
        SyncCommand(
          opId: r.opId,
          deviceId: _tablet,
          userId: staff,
          createdAt: DateTime.now().toUtc(),
          type: AdjustStock.type,
          payload: a.toPayload(),
        ),
      ]);
      expect(again.single.status, PushStatus.duplicate);
      expect(await stock(p), 8000);
    },
  );

  test('authorized_by is refused: never logged in here, deactivated, '
      'without inventory.adjust, or the device is out of service', () async {
    final p = await product();
    AdjustStock out(String by) => AdjustStock(
      adjustmentId: uuidV7(),
      reason: AdjustReason.correction,
      authorizedBy: by,
      lines: [line(p, -1000)],
    );
    Future<String?> refusal(String by) async {
      final r = await send(out(by));
      expect(r.status, PushStatus.rejected);
      return r.message;
    }

    expect(await refusal(admin), contains('nunca entró en este equipo'));
    await loggedInOnTablet(admin);
    await loggedInOnTablet(staff);
    expect(await refusal(staff), contains('no puede ajustar stock'));
    await db.execute(
      Sql.named('update devices set active = false where id = @d:uuid'),
      parameters: {'d': _tablet},
    );
    expect(await refusal(admin), contains('dado de baja'));
    await db.execute(
      Sql.named('update devices set active = true where id = @d:uuid'),
      parameters: {'d': _tablet},
    );
    await db.execute(
      Sql.named('update users set active = false where id = @u:uuid'),
      parameters: {'u': admin},
    );
    expect(await refusal(admin), contains('desactivado'));
    expect(await stock(p), 10000);
  });

  test(
    'a balance left negative is applied and flagged, never refused',
    () async {
      final p = await product(stock: 1000);
      final r = await send(
        AdjustStock(
          adjustmentId: uuidV7(),
          reason: AdjustReason.internalUse,
          lines: [line(p, -3000)],
        ),
        user: admin,
      );
      expect(r.status, PushStatus.conflict);
      expect(await stock(p), -2000);
      expect(
        await one("select type, details->>'qty_milli' from sync_conflicts"),
        ['negative_stock', '-2000'],
      );
    },
  );

  test('lots where the product tracks them, and only there', () async {
    final plain = await product();
    final withLots = await product(lots: true);
    final r1 = await send(
      AdjustStock(
        adjustmentId: uuidV7(),
        reason: AdjustReason.entry,
        lines: [line(withLots, 1000)],
      ),
    );
    expect(r1.message, contains('elige uno'));
    final lot = uuidV7();
    final r2 = await send(
      AdjustStock(
        adjustmentId: uuidV7(),
        reason: AdjustReason.entry,
        newLots: [NewLot(id: lot, productId: plain, lotCode: 'X')],
        lines: [line(plain, 1000, lot: lot)],
      ),
    );
    expect(r2.message, contains('no controla lotes'));
  });
}
