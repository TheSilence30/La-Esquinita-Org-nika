import 'package:esquinita_app/app/providers.dart';
import 'package:esquinita_app/data/local/database.dart';
import 'package:esquinita_app/data/local/inventory_store.dart';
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

// Task 7: Más → Conteo físico. Blind count, «Sumar» only without movements
// in between (user, 2026-12-01), «No hay (0)», and applying with the
// Administrador's PIN; costs only with catalog.view_cost.
const _und = '019abb00-0000-7000-8000-000000000001';
const _cat = '019abb00-0000-7000-8000-000000000011';
const _quinua = '019ac000-0000-7000-8000-0000000000a1';
const _te = '019ac000-0000-7000-8000-0000000000a2';
const _base = '019ac000-0000-7000-8000-0000000000b1';
const _box = '019ac000-0000-7000-8000-0000000000b2';
const _teBase = '019ac000-0000-7000-8000-0000000000b3';
const _admin = '019ac000-0000-7000-8000-0000000000e1';
const _tablet = Size(533, 893);
const _boxCode = '7751234000016';

const _staff = {
  Permissions.catalogCreate,
  Permissions.inventoryView,
  Permissions.inventoryCount,
  Permissions.purchasesReceive,
};

Map<String, Object?> _product(String id, String name) => {
  'id': id,
  'internal_code': 'P1-${id.substring(30)}',
  'name': name,
  'description': null,
  'category_id': _cat,
  'brand_id': null,
  'base_unit_id': _und,
  'tracks_lots': false,
  'min_stock_milli': 0,
  'active': true,
  'version': 20,
};

Map<String, Object?> _presentation(String id, String p, String name, int f) => {
  'id': id,
  'product_id': p,
  'name': name,
  'factor_milli': f,
  'is_base': f == 1000,
  'retail_price_cents': 1200,
  'wholesale_price_cents': null,
  'wholesale_min_milli': null,
  'active': true,
  'version': 21,
};

/// Quinua (30 und, a box of 12 with its code, cost S/ 8.50) and Té
/// (4 und); an Administrador whose PIN (4821) came down here.
final _pulled = <String, Object?>{
  'products': [_product(_quinua, 'Quinua'), _product(_te, 'Té')],
  'product_costs': [
    for (final p in [_quinua, _te])
      {
        'product_id': p,
        'avg_cost_cents': 850,
        'last_cost_cents': 850,
        'on_hand_milli': 0,
        'version': 22,
      },
  ],
  'product_presentations': [
    _presentation(_base, _quinua, 'Unidad', 1000),
    _presentation(_box, _quinua, 'Caja x12', 12000),
    _presentation(_teBase, _te, 'Unidad', 1000),
  ],
  'barcodes': [
    {
      'code': _boxCode,
      'presentation_id': _box,
      'format': 'ean13',
      'generated': false,
      'active': true,
      'version': 23,
    },
  ],
  'stock_balances': [
    {'product_id': _quinua, 'lot_id': null, 'qty_milli': 30000, 'version': 24},
    {'product_id': _te, 'lot_id': null, 'qty_milli': 4000, 'version': 25},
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

void main() {
  late AppDatabase db;

  Future<void> pump(
    WidgetTester tester, {
    Set<String> permissions = _staff,
  }) async {
    await pumpCatalog(
      tester,
      _tablet,
      permissions: permissions,
      changes: _pulled,
      overrides: [
        localAuthProvider.overrideWith(
          (ref) => LocalAuth(
            db: ref.watch(appDatabaseProvider),
            apiFor: (_) => throw const ApiException(ApiFailure.offline),
            verifyPin: (pin, hash) async => hash == 'hash-$pin',
            platform: 'android',
          ),
        ),
      ],
    );
    db = ProviderScope.containerOf(tester.element(find.byType(EsquinitaApp)))
        .read(appDatabaseProvider);
    await db
        .into(db.localSessions)
        .insert(
          LocalSessionsCompanion.insert(
            userId: _admin,
            passwordLoginAt: DateTime.utc(2026, 10),
          ),
        );
    await go(tester, '/conteo');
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

  Future<void> scan(WidgetTester tester, String code) async {
    await enter(tester, 'count-code', code);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  Future<void> count(WidgetTester tester, String code, String qty) async {
    await scan(tester, code);
    await enter(tester, 'count-qty', qty);
    await tapKey(tester, 'count-save');
  }

  testWidgets('a blind count: the box code counts boxes of 12; the stock of '
      'the system is not shown', (tester) async {
    await pump(tester);
    await tapKey(tester, 'count-start');
    expect(find.text('Falta contar (2)'), findsOneWidget);
    await scan(tester, _boxCode);
    expect(find.text('Caja x12 (12 und)'), findsOneWidget);
    expect(find.textContaining('30'), findsNothing); // blind
    await enter(tester, 'count-qty', '2');
    await tapKey(tester, 'count-save');
    expect(find.text('24 und'), findsOneWidget);
    expect(find.text('Falta contar (1)'), findsOneWidget);
    expect(find.textContaining('Esperado'), findsNothing);
  });

  testWidgets('«Sumar» without movements in between adds another shelf', (
    tester,
  ) async {
    await pump(tester);
    await tapKey(tester, 'count-start');
    await count(tester, _boxCode, '2'); // 24
    await scan(tester, _boxCode);
    expect(find.byKey(const Key('count-already')), findsOneWidget);
    expect(find.byKey(const Key('count-mode')), findsOneWidget); // Sumar
    await enter(tester, 'count-qty', '1');
    await tapKey(tester, 'count-save');
    expect(find.text('36 und'), findsOneWidget);
  });

  testWidgets('after a movement in between, only «Reemplazar»: count it again '
      'whole (user, 2026-12-01)', (tester) async {
    await pump(tester);
    await tapKey(tester, 'count-start');
    await count(tester, _boxCode, '2'); // 24
    await tester.runAsync(
      () => InventoryStore(db).recordAdjustStock(
        AdjustStock(
          adjustmentId: uuidV7(),
          reason: AdjustReason.correction,
          lines: [
            AdjustLine(
              id: uuidV7(),
              movementId: uuidV7(),
              productId: _quinua,
              qtyMilli: -1000,
            ),
          ],
        ),
        userId: _admin,
      ),
    );
    await scan(tester, _boxCode);
    expect(
      find.text(
        'Hubo movimientos de este producto desde que se contó; vuelve a '
        'contarlo completo.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('count-mode')), findsNothing);
    expect(find.text('Reemplazar'), findsOneWidget); // the only way
    await enter(tester, 'count-qty', '3'); // 36, counted again whole
    await tapKey(tester, 'count-save');
    expect(find.text('36 und'), findsOneWidget);
  });

  testWidgets('Trabajo: «No hay (0)», then apply with the Administrador PIN; '
      'differences without costs; the count closes', (tester) async {
    await pump(tester);
    await tapKey(tester, 'count-start');
    await count(tester, _boxCode, '2'); // Quinua 24 of 30
    await tester.tap(find.text('Falta contar (1)'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'zero-$_te');
    await tapKey(tester, 'count-review');
    expect(find.text('Esperado'), findsOneWidget);
    expect(find.text('-6 und'), findsOneWidget);
    expect(find.text('-4 und'), findsOneWidget);
    expect(find.text('Costo'), findsNothing);
    expect(find.byKey(const Key('count-totals')), findsNothing);
    await tapKey(tester, 'count-apply');
    expect(find.text('Autoriza un Administrador'), findsOneWidget);
    await enter(tester, 'authorize-pin', '4821');
    await tapKey(tester, 'authorize-ok');
    final cmd = (await tester.runAsync(() => OutboxStore(db).pending()))!
        .singleWhere((c) => c.type == CloseInventoryCount.type);
    final k = CloseInventoryCount.fromPayload(cmd.payload);
    expect(k.authorizedBy, _admin);
    expect([
      for (final l in k.lines) (l.productId, l.differenceMilli),
    ], unorderedEquals([(_quinua, -6000), (_te, -4000)]));
    expect(find.byKey(const Key('count-start')), findsOneWidget); // closed
  });

  testWidgets('the Administrador sees the cost of each difference and the '
      'totals, and applies without PIN', (tester) async {
    await pump(
      tester,
      permissions: {
        ..._staff,
        Permissions.inventoryAdjust,
        Permissions.catalogViewCost,
      },
    );
    await tapKey(tester, 'count-start');
    await count(tester, _boxCode, '2'); // −6 × S/ 8.50 = −S/ 51.00
    await tapKey(tester, 'count-review');
    expect(find.text('Costo'), findsOneWidget);
    expect(find.text('-S/ 51.00'), findsWidgets);
    expect(find.byKey(const Key('warn-missing')), findsOneWidget);
    await tapKey(tester, 'count-apply');
    expect(find.text('Autoriza un Administrador'), findsNothing);
    expect(find.byKey(const Key('count-start')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
