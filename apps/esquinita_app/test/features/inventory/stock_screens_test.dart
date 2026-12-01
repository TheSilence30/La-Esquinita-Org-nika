import 'package:esquinita_app/app/providers.dart';
import 'package:esquinita_app/data/local/database.dart';
import 'package:esquinita_app/data/remote/server_api.dart';
import 'package:esquinita_app/data/sync/outbox_store.dart';
import 'package:esquinita_app/features/auth/application/auth_providers.dart';
import 'package:esquinita_app/features/auth/application/local_auth.dart';
import 'package:esquinita_app/main.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_screens_test.dart' show go, pumpCatalog;

// Task 6 on the product sheet: entries without PIN, losses with the
// Administrador's PIN, «¿Son de este lote?», costs only with view_cost and
// the kardex offline.
const _und = '019abb00-0000-7000-8000-000000000001';
const _cat = '019abb00-0000-7000-8000-000000000011';
const _product = '019ac000-0000-7000-8000-0000000000a1';
const _base = '019ac000-0000-7000-8000-0000000000b1';
const _lot = '019ac000-0000-7000-8000-0000000000c1';
const _admin = '019ac000-0000-7000-8000-0000000000e1';
const _tablet = Size(533, 893);

const _staff = {
  Permissions.catalogCreate,
  Permissions.inventoryView,
  Permissions.purchasesReceive,
};

/// A pulled product: Yogur with lots (lot L-1, 5 und, and [loose] und
/// "sin lote"), or Quinua without (10 und); and an Administrador with
/// inventory.adjust whose PIN (4821) came down to this device.
Map<String, Object?> _pulled({bool lots = true, int loose = 0}) => {
  'products': [
    {
      'id': _product,
      'internal_code': 'P1-000007',
      'name': lots ? 'Yogur' : 'Quinua',
      'description': null,
      'category_id': _cat,
      'brand_id': null,
      'base_unit_id': _und,
      'tracks_lots': lots,
      'min_stock_milli': 0,
      'active': true,
      'version': 20,
    },
  ],
  'product_costs': [
    {
      'product_id': _product,
      'avg_cost_cents': 850,
      'last_cost_cents': 850,
      'on_hand_milli': 5000,
      'version': 21,
    },
  ],
  'product_presentations': [
    {
      'id': _base,
      'product_id': _product,
      'name': 'Unidad',
      'factor_milli': 1000,
      'is_base': true,
      'retail_price_cents': 1200,
      'wholesale_price_cents': null,
      'wholesale_min_milli': null,
      'active': true,
      'version': 22,
    },
  ],
  'lots': [
    if (lots)
      {
        'id': _lot,
        'product_id': _product,
        'lot_code': 'L-1',
        'expires_on': '2027-01-31',
        'version': 23,
      },
  ],
  'stock_balances': [
    {
      'product_id': _product,
      'lot_id': lots ? _lot : null,
      'qty_milli': lots ? 5000 : 10000,
      'version': 24,
    },
    if (loose != 0)
      {
        'product_id': _product,
        'lot_id': null,
        'qty_milli': loose,
        'version': 25,
      },
  ],
  'users': [
    {
      'id': _admin,
      'username': 'Administrador',
      'full_name': 'Administrador',
      'pin_hash': 'hash-4821',
      'active': true,
      'version': 30,
    },
  ],
  'roles': [
    {
      'id': 'admin',
      'code': 'admin',
      'name': 'Administrador',
      'home_view': 'dashboard',
      'active': true,
      'version': 31,
    },
  ],
  'permissions': [
    {
      'code': Permissions.inventoryAdjust,
      'description': '',
      'active': true,
      'version': 32,
    },
  ],
  'role_permissions': [
    {
      'role_id': 'admin',
      'permission_code': Permissions.inventoryAdjust,
      'active': true,
      'version': 33,
    },
  ],
  'user_roles': [
    {'user_id': _admin, 'role_id': 'admin', 'active': true, 'version': 34},
  ],
};

/// The PIN check without Argon2 (tested in local_auth_test).
LocalAuth _auth(AppDatabase db) => LocalAuth(
  db: db,
  apiFor: (_) => throw const ApiException(ApiFailure.offline),
  verifyPin: (pin, hash) async => hash == 'hash-$pin',
  platform: 'android',
);

void main() {
  late AppDatabase db;

  Future<void> pump(
    WidgetTester tester, {
    Set<String> permissions = _staff,
    bool lots = true,
    int loose = 0,
    bool adminLoggedInHere = true,
  }) async {
    await pumpCatalog(
      tester,
      _tablet,
      permissions: permissions,
      changes: _pulled(lots: lots, loose: loose),
      overrides: [
        localAuthProvider.overrideWith(
          (ref) => _auth(ref.watch(appDatabaseProvider)),
        ),
      ],
    );
    db = ProviderScope.containerOf(tester.element(find.byType(EsquinitaApp)))
        .read(appDatabaseProvider);
    if (adminLoggedInHere) {
      await db
          .into(db.localSessions)
          .insert(
            LocalSessionsCompanion.insert(
              userId: _admin,
              passwordLoginAt: DateTime.utc(2026, 10), // > 7 days: still fine
            ),
          );
    }
    await go(tester, '/productos/$_product');
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pump();
  }

  Future<List<SyncCommand>> adjustments() async => [
    for (final c in await OutboxStore(db).pending())
      if (c.type == AdjustStock.type) c,
  ];

  testWidgets('Trabajo adds a new lot without PIN and without seeing costs; '
      'it is local stock at once', (tester) async {
    await pump(tester);
    await tapKey(tester, 'stock-entry');
    expect(find.text('Agregar lote nuevo'), findsWidgets);
    expect(find.byKey(const Key('stock-cost')), findsNothing);
    await enter(tester, 'stock-qty', '12');
    await enter(tester, 'stock-lot', 'L-2');
    await enter(tester, 'stock-expiry', '30/04/2027');
    await tapKey(tester, 'stock-save');
    final a = AdjustStock.fromPayload((await adjustments()).single.payload);
    expect(a.authorizedBy, isNull);
    expect(a.unitCostCents, isNull);
    expect(
      (a.newLots.single.lotCode, a.newLots.single.expiresOn),
      ('L-2', '2027-04-30'),
    );
    expect(a.lines.single.qtyMilli, 12000);
    expect(find.text('Stock local: 17 und'), findsOneWidget);
  });

  testWidgets('a bad date or no lot is refused before saving', (tester) async {
    await pump(tester);
    await tapKey(tester, 'stock-entry');
    await enter(tester, 'stock-qty', '1');
    await tapKey(tester, 'stock-save');
    expect(find.text('Escribe el lote.'), findsOneWidget);
    await enter(tester, 'stock-lot', 'L-2');
    await enter(tester, 'stock-expiry', '31/02/2027');
    await tapKey(tester, 'stock-save');
    expect(find.textContaining('dd/mm/aaaa'), findsWidgets);
    expect(await adjustments(), isEmpty);
  });

  testWidgets('«¿Son de este lote?»: yes moves the stock without lot into '
      'the new lot', (tester) async {
    await pump(tester, loose: -3000); // 3 sold before there was a lot
    await tapKey(tester, 'stock-entry');
    await enter(tester, 'stock-qty', '12');
    await enter(tester, 'stock-lot', 'L-2');
    await tapKey(tester, 'stock-no-expiry');
    await tapKey(tester, 'stock-save');
    expect(find.text('¿Son de este lote?'), findsOneWidget);
    expect(find.textContaining('-3 und sin lote'), findsOneWidget);
    await tapKey(tester, 'ask-yes');
    final a = AdjustStock.fromPayload((await adjustments()).single.payload);
    expect(
      [
        for (final l in a.lines)
          (l.qtyMilli, l.lotId == null, a.reasonOf(l).code),
      ],
      [
        (12000, false, 'entry'),
        (3000, true, 'lot_assignment'),
        (-3000, false, 'lot_assignment'),
      ],
    );
    expect(a.newLots.single.expiresOn, isNull);
  });

  testWidgets('the Administrador sees the cost; it goes with the entry', (
    tester,
  ) async {
    await pump(
      tester,
      lots: false,
      permissions: {
        ..._staff,
        Permissions.inventoryAdjust,
        Permissions.catalogViewCost,
      },
    );
    await tapKey(tester, 'stock-entry');
    expect(find.text('Ingreso de stock'), findsOneWidget);
    await enter(tester, 'stock-qty', '6');
    await enter(tester, 'stock-cost', '9.90');
    await tapKey(tester, 'stock-save');
    final a = AdjustStock.fromPayload((await adjustments()).single.payload);
    expect((a.unitCostCents, a.lines.single.qtyMilli), (990, 6000));
  });

  testWidgets('Trabajo: a loss asks for the Administrador PIN; a wrong one is '
      'refused, the right one records authorized_by', (tester) async {
    await pump(tester, lots: false);
    await tapKey(tester, 'stock-adjust');
    await enter(tester, 'adjust-qty', '2');
    await tapKey(tester, 'stock-save');
    expect(find.text('Autoriza un Administrador'), findsOneWidget);
    await enter(tester, 'authorize-pin', '0000');
    await tapKey(tester, 'authorize-ok');
    expect(find.text('PIN incorrecto. Quedan 4 intentos.'), findsOneWidget);
    expect(await adjustments(), isEmpty);
    await enter(tester, 'authorize-pin', '4821');
    await tapKey(tester, 'authorize-ok');
    final a = AdjustStock.fromPayload((await adjustments()).single.payload);
    expect(
      (a.reason, a.authorizedBy, a.lines.single.qtyMilli),
      (AdjustReason.lossDamaged, _admin, -2000),
    );
    expect(find.text('Stock local: 8 und'), findsOneWidget);
  });

  testWidgets(
    'no Administrador ever logged in here: no way to take stock out',
    (tester) async {
      await pump(tester, lots: false, adminLoggedInHere: false);
      await tapKey(tester, 'stock-adjust');
      await enter(tester, 'adjust-qty', '2');
      await tapKey(tester, 'stock-save');
      expect(find.byKey(const Key('no-authorizers')), findsOneWidget);
      await tester.tap(find.text('Cancelar').last); // the PIN dialog's
      await tester.pumpAndSettle();
      expect(await adjustments(), isEmpty);
    },
  );

  testWidgets('taking out more than the local stock asks first', (
    tester,
  ) async {
    await pump(
      tester,
      lots: false,
      permissions: {..._staff, Permissions.inventoryAdjust},
    );
    await tapKey(tester, 'stock-adjust');
    await enter(tester, 'adjust-qty', '15');
    await tapKey(tester, 'stock-save');
    expect(find.text('Quedará en negativo'), findsOneWidget);
    await tapKey(tester, 'ask-no');
    expect(await adjustments(), isEmpty);
    await tapKey(tester, 'stock-save');
    await tapKey(tester, 'ask-yes');
    expect((await adjustments()), hasLength(1)); // no PIN: has the permission
  });

  testWidgets('kardex offline: this device\'s movements, marked pending', (
    tester,
  ) async {
    await pump(tester, lots: false);
    await tapKey(tester, 'stock-entry');
    await enter(tester, 'stock-qty', '4');
    await tapKey(tester, 'stock-save');
    await tapKey(tester, 'kardex');
    expect(find.byKey(const Key('kardex-offline')), findsOneWidget);
    expect(find.text('Ingreso sin compra'), findsOneWidget);
    expect(find.textContaining('Pendiente de sincronizar'), findsOneWidget);
    expect(find.text('+4 und'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
