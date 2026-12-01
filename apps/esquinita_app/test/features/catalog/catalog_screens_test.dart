import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:esquinita_app/app/providers.dart';
import 'package:esquinita_app/data/local/database.dart';
import 'package:esquinita_app/data/sync/outbox_store.dart';
import 'package:esquinita_app/data/sync/replica_store.dart';
import 'package:esquinita_app/devices/scanner/camera_scan_view.dart';
import 'package:esquinita_app/features/auth/application/auth_providers.dart';
import 'package:esquinita_app/features/auth/application/local_auth.dart';
import 'package:esquinita_app/features/catalog/application/catalog_client.dart';
import 'package:esquinita_app/features/catalog/application/catalog_providers.dart';
import 'package:esquinita_app/main.dart';
import 'package:esquinita_app/prototype/demo_store.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const _und = '019abb00-0000-7000-8000-000000000001';
const _kg = '019abb00-0000-7000-8000-000000000002';
const _cat = '019abb00-0000-7000-8000-000000000011';

const _tablet = Size(533, 893);
const _phone = Size(360, 640);
const _pc = Size(1280, 800);

late AppDatabase _db;

/// The app on [size] with the catalog masters and a logged-in user with
/// [permissions].
Future<void> pumpCatalog(
  WidgetTester tester,
  Size size, {
  Set<String> permissions = const {'catalog.create', 'catalog.view_cost'},
  List<Override> overrides = const [],
  Map<String, Object?> changes = const {},
}) async {
  debugDisableCameraScan = true;
  addTearDown(() => debugDisableCameraScan = false);
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = _db = AppDatabase(
    DatabaseConnection(
      NativeDatabase.memory(),
      closeStreamsSynchronously: true,
    ),
  );
  addTearDown(db.close);
  final device = await OutboxStore(db).deviceId();
  Map<String, Object?> unit(String id, String code, String name, String k) => {
    'id': id,
    'code': code,
    'name': name,
    'kind': k,
    'active': true,
    'version': 1,
  };
  await ReplicaStore(db).apply({
    'cursor': 5,
    'changes': {
      'devices': [
        {
          'id': device,
          'name': 'Tablet',
          'platform': 'android',
          'series_prefix': 'T1',
          'barcode_digit': 1,
          'active': true,
          'version': 1,
        },
      ],
      'units': [
        unit(_und, 'und', 'Unidad', 'count'),
        unit(_kg, 'kg', 'Kilogramo', 'weight'),
      ],
      'categories': [
        {
          'id': _cat,
          'name': 'Orgánicos',
          'sort_order': 1,
          'active': true,
          'version': 1,
        },
      ],
      ...changes,
    },
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db), ...overrides],
      child: EsquinitaApp(store: DemoStore()),
    ),
  );
  ProviderScope.containerOf(tester.element(find.byType(EsquinitaApp)))
      .read(currentSessionProvider.notifier)
      .open(
        AppSession(
          userId: uuidV7(),
          username: 'ana',
          fullName: 'Ana',
          permissions: permissions,
          homeView: 'dashboard',
        ),
      );
  await tester.pumpAndSettle();
}

Future<void> go(WidgetTester tester, String path) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
  await tester.pumpAndSettle();
}

Future<void> typeCode(WidgetTester tester, String code) async {
  await tester.enterText(
    find.widgetWithText(TextField, 'Código de barras'),
    code,
  );
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> fill(WidgetTester tester, String label, String text) async {
  final f = find.widgetWithText(TextField, label);
  await tester.ensureVisible(f);
  await tester.enterText(f, text);
  await tester.pump();
}

Future<void> tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

Future<void> save(WidgetTester tester) => tapText(tester, 'Guardar producto');

String? formError(WidgetTester tester) =>
    find.byKey(const Key('product-form-error')).evaluate().isEmpty
    ? null
    : tester.widget<Text>(find.byKey(const Key('product-form-error'))).data;

void main() {
  for (final size in const [_phone, _tablet]) {
    testWidgets('$size: a new code → form with a box presentation and '
        'initial stock → the sheet; the same code again opens it', (
      tester,
    ) async {
      await pumpCatalog(tester, size);
      await go(tester, '/escanear');
      await typeCode(tester, '7751234000016');
      expect(find.text('Código: 7751234000016'), findsOneWidget);
      await fill(tester, 'Nombre', 'Mermelada de aguaymanto');
      await fill(tester, 'Precio por unidad (S/)', '12,90');
      await tapText(tester, 'Agregar presentación (caja, paquete, bolsa…)');
      await fill(tester, 'Nombre (Caja, Bolsa 500 g…)', 'Caja');
      await fill(tester, 'Contiene (und)', '12');
      await fill(tester, 'Precio (S/)', '140');
      await fill(tester, 'Su código (opcional)', '7751234000023');
      await fill(tester, 'Stock inicial (und)', '24');
      await save(tester);
      expect(formError(tester), isNull);
      expect(find.text('Stock local: 24 und'), findsOneWidget);
      expect(find.text('S/ 12.90'), findsOneWidget);
      expect(find.text('S/ 140.00'), findsOneWidget);

      final cmd = (await OutboxStore(_db).pending()).single;
      expect(cmd.type, CreateProduct.type);
      final p = CreateProduct.fromPayload(cmd.payload);
      expect(p.internalCode, 'T1-000001');
      expect(
        [for (final x in p.presentations) (x.name, x.factorMilli)],
        [('Unidad', 1000), ('Caja', 12000)],
      );

      await tapText(tester, 'Escanear otro');
      await typeCode(tester, '7751234000023'); // the box's code
      expect(find.text('Mermelada de aguaymanto'), findsOneWidget);
      expect(find.text('Escanear otro'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('by weight: price per kg and a «Bolsa 500 g» of 0,5 kg', (
    tester,
  ) async {
    await pumpCatalog(tester, _tablet);
    await go(tester, '/escanear');
    await typeCode(tester, '7751234000030');
    await fill(tester, 'Nombre', 'Kion');
    await tester.ensureVisible(find.byKey(const Key('product-unit')));
    await tester.tap(find.byKey(const Key('product-unit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kilogramo (kg)').last);
    await tester.pumpAndSettle();
    await fill(tester, 'Precio por kilogramo (S/)', '8');
    await tapText(tester, 'Agregar presentación (caja, paquete, bolsa…)');
    await fill(tester, 'Nombre (Caja, Bolsa 500 g…)', 'Bolsa 500 g');
    await fill(tester, 'Contiene (kg)', '0,5');
    await fill(tester, 'Precio (S/)', '4.50');
    await fill(tester, 'Stock inicial (kg)', '2,750');
    await save(tester);
    expect(formError(tester), isNull);
    expect(find.text('Stock local: 2.750 kg'), findsOneWidget);
    final p = CreateProduct.fromPayload(
      (await OutboxStore(_db).pending()).single.payload,
    );
    expect(p.baseUnitId, _kg);
    expect(
      [
        for (final x in p.presentations)
          (x.name, x.factorMilli, x.retailPriceCents),
      ],
      [('Kilogramo', 1000, 800), ('Bolsa 500 g', 500, 450)],
    );
    expect(p.initialStock.single.qtyMilli, 2750);
  });

  testWidgets('without a code a 29… is generated; a product with lots needs '
      'its lot code', (tester) async {
    await pumpCatalog(tester, _tablet);
    await go(tester, '/escanear');
    await tapText(tester, 'Producto sin código: generar código interno');
    expect(find.textContaining('Código interno generado: 291'), findsOneWidget);
    await fill(tester, 'Nombre', 'Granola casera');
    await fill(tester, 'Precio por unidad (S/)', '15');
    await tapText(tester, 'Controla lotes y vencimientos');
    await fill(tester, 'Stock inicial (und)', '5');
    await save(tester);
    expect(formError(tester), contains('escribe el lote'));
    await fill(tester, 'Código de lote', 'L-01');
    await save(tester);
    expect(formError(tester), isNull);
    expect(find.text('L-01'), findsOneWidget);
    final p = CreateProduct.fromPayload(
      (await OutboxStore(_db).pending()).single.payload,
    );
    final code = p.presentations.single.barcodes.single;
    expect((code.code.startsWith('291'), code.generated), (true, true));
    expect(p.initialStock.single.lotCode, 'L-01');
  });

  testWidgets('a code another product has here is refused before saving, '
      'in Spanish', (tester) async {
    await pumpCatalog(tester, _tablet);
    await go(tester, '/escanear');
    await typeCode(tester, '7751234000016');
    await fill(tester, 'Nombre', 'Quinua');
    await fill(tester, 'Precio por unidad (S/)', '10');
    await save(tester);
    await tapText(tester, 'Escanear otro');

    await typeCode(tester, '7751234000030');
    await fill(tester, 'Nombre', 'Quinua roja');
    await fill(tester, 'Precio por unidad (S/)', '11');
    await tapText(tester, 'Agregar presentación (caja, paquete, bolsa…)');
    await fill(tester, 'Nombre (Caja, Bolsa 500 g…)', 'Caja');
    await fill(tester, 'Contiene (und)', '6');
    await fill(tester, 'Precio (S/)', '60');
    await fill(tester, 'Su código (opcional)', '7751234000016');
    await save(tester);
    expect(formError(tester), 'El código 7751234000016 ya es de «Quinua».');
    expect(await OutboxStore(_db).pending(), hasLength(1));

    await fill(tester, 'Su código (opcional)', '7751234000017'); // bad digit
    await save(tester);
    expect(formError(tester), startsWith('7751234000017:'));
    expect(await OutboxStore(_db).pending(), hasLength(1));
  });

  testWidgets('Trabajo registers without seeing or typing costs', (
    tester,
  ) async {
    await pumpCatalog(tester, _tablet, permissions: {'catalog.create'});
    await go(tester, '/escanear');
    await typeCode(tester, '7751234000016');
    expect(find.byKey(const Key('product-cost-field')), findsNothing);
    await fill(tester, 'Nombre', 'Quinua');
    await fill(tester, 'Precio por unidad (S/)', '10');
    await save(tester);
    expect(find.text('Quinua'), findsOneWidget);
    expect(find.byKey(const Key('product-cost')), findsNothing);
  });

  testWidgets('the form keeps what was typed when the tablet rotates', (
    tester,
  ) async {
    await pumpCatalog(tester, _tablet);
    await go(tester, '/escanear');
    await typeCode(tester, '7751234000016');
    await fill(tester, 'Nombre', 'Mermelada de aguaymanto');
    for (final size in const [Size(893, 533), _tablet]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.text('Mermelada de aguaymanto'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  Future<void> registerQuinua(WidgetTester tester) async {
    await go(tester, '/escanear');
    await typeCode(tester, '7751234000016');
    await fill(tester, 'Nombre', 'Quinua');
    await fill(tester, 'Precio por unidad (S/)', '10');
    await fill(tester, 'Stock inicial (und)', '3');
    await save(tester);
  }

  testWidgets('tablet: Más → Productos, search by code, open the sheet', (
    tester,
  ) async {
    await pumpCatalog(tester, _tablet);
    await registerQuinua(tester);
    await go(tester, '/mas');
    await tapText(tester, 'Productos');
    await tester.enterText(
      find.widgetWithText(TextField, 'Buscar por nombre o código'),
      '7751234000016',
    );
    await tester.pumpAndSettle();
    expect(find.text('local 3 und'), findsOneWidget);
    await tapText(tester, 'Quinua');
    expect(find.text('Stock local: 3 und'), findsOneWidget);
    expect(find.byKey(const Key('product-cost')), findsOneWidget);
    await tapText(tester, 'Productos'); // back to the list
    expect(find.text('local 3 und'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PC: table with the sheet beside it; F2 goes to the search', (
    tester,
  ) async {
    await pumpCatalog(tester, _pc);
    await registerQuinua(tester);
    await go(tester, '/productos');
    expect(find.text('Elige un producto.'), findsOneWidget);
    await tester.tap(find.text('T1-000001'));
    await tester.pumpAndSettle();
    expect(find.text('Stock local: 3 und'), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pump();
    final search = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Buscar por nombre o código (F2)'),
    );
    expect(search.focusNode!.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  // --- task 5: the Administrador's online edits --------------------------

  const productId = '019ac000-0000-7000-8000-0000000000a1';
  const baseId = '019ac000-0000-7000-8000-0000000000b1';
  const boxId = '019ac000-0000-7000-8000-0000000000b2';
  const admin = {'catalog.create', 'catalog.view_cost', 'catalog.edit'};

  /// A product the server has (pulled, version > 0): Unidad S/ 12.00 with
  /// a code, Caja x12, average cost S/ 8.50 and 24 und in stock.
  Map<String, Object?> pulledQuinua({int version = 20}) => {
    'products': [
      {
        'id': productId,
        'internal_code': 'P1-000007',
        'name': 'Quinua',
        'description': null,
        'category_id': _cat,
        'brand_id': null,
        'base_unit_id': _und,
        'tracks_lots': false,
        'min_stock_milli': 0,
        'active': true,
        'version': version,
      },
    ],
    'product_costs': [
      {
        'product_id': productId,
        'avg_cost_cents': 850,
        'last_cost_cents': 850,
        'on_hand_milli': 24000,
        'version': version + 1,
      },
    ],
    'product_presentations': [
      for (final (id, name, factor, cents, base) in [
        (baseId, 'Unidad', 1000, 1200, true),
        (boxId, 'Caja x12', 12000, 13200, false),
      ])
        {
          'id': id,
          'product_id': productId,
          'name': name,
          'factor_milli': factor,
          'is_base': base,
          'retail_price_cents': cents,
          'wholesale_price_cents': null,
          'wholesale_min_milli': null,
          'active': true,
          'version': version + 2,
        },
    ],
    'barcodes': [
      {
        'code': '7751234000016',
        'presentation_id': baseId,
        'format': 'ean13',
        'generated': false,
        'active': true,
        'version': version + 3,
      },
    ],
    'stock_balances': [
      {
        'product_id': productId,
        'lot_id': null,
        'qty_milli': 24000,
        'version': version + 4,
      },
    ],
  };

  Future<_FakeCatalogClient> pumpEditing(
    WidgetTester tester,
    Size size, {
    Set<String> permissions = admin,
    int version = 20,
  }) async {
    final client = _FakeCatalogClient();
    await pumpCatalog(
      tester,
      size,
      permissions: permissions,
      overrides: [catalogClientProvider.overrideWithValue(client)],
      changes: pulledQuinua(version: version),
    );
    await go(tester, '/productos/$productId');
    return client;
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

  testWidgets('PC: a price under the cost asks first; the edit carries the '
      'version and the optional reason', (tester) async {
    final client = await pumpEditing(tester, _pc);
    await tapKey(tester, 'edit-presentation-$baseId');
    await enter(tester, 'edit-retail', '8.00'); // cost S/ 8.50
    await enter(tester, 'edit-reason', 'Oferta');
    await tapKey(tester, 'edit-save');
    expect(find.text('Precio bajo el costo'), findsOneWidget);
    expect(find.textContaining('presentación es S/ 8.50'), findsOneWidget);
    await tapKey(tester, 'confirm-ok');
    final e = client.sent.single as UpdatePresentation;
    expect(
      (e.presentationId, e.version, e.retailPriceCents, e.reason, e.active),
      (baseId, 22, 800, 'Oferta', true),
    );
    expect(find.text('Precio bajo el costo'), findsNothing);
    expect(find.byKey(const Key('edit-save')), findsNothing); // closed
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('without the reason, and above the cost, it saves at once', (
    tester,
  ) async {
    final client = await pumpEditing(tester, _tablet);
    await tapKey(tester, 'edit-presentation-$boxId');
    expect(find.textContaining('no se cambia'), findsOneWidget); // factor
    await enter(tester, 'edit-retail', '135');
    await tapKey(tester, 'edit-save');
    final e = client.sent.single as UpdatePresentation;
    expect((e.retailPriceCents, e.toJson()['reason']), (13500, null));
  });

  testWidgets('deactivating a product with stock shows its stock first', (
    tester,
  ) async {
    final client = await pumpEditing(tester, _tablet);
    await tapKey(tester, 'edit-product');
    expect(find.textContaining('(no se cambian)'), findsOneWidget);
    await tapKey(tester, 'edit-active');
    await tapKey(tester, 'edit-save');
    expect(find.text('¿Desactivar con stock?'), findsOneWidget);
    expect(find.textContaining('24 und de stock'), findsOneWidget);
    await tapText(tester, 'Volver'); // nothing sent
    expect(client.sent, isEmpty);
    await tapKey(tester, 'edit-save');
    await tapKey(tester, 'confirm-ok');
    final e = client.sent.single as UpdateProduct;
    expect((e.productId, e.version, e.active), (productId, 20, false));
  });

  testWidgets('a refusal stays in the dialog with its message', (tester) async {
    final client = await pumpEditing(tester, _tablet)
      ..failure = const CatalogFailure('Ese nombre ya existe.');
    await tapKey(tester, 'edit-presentation-$boxId');
    await enter(tester, 'edit-presentation-name', 'Unidad');
    await tapKey(tester, 'edit-save');
    expect(find.text('Ese nombre ya existe.'), findsOneWidget);
    expect(find.byKey(const Key('edit-save')), findsOneWidget); // still open
    expect(client.sent, hasLength(1));
  });

  testWidgets('codes: remove one, add another; a new presentation', (
    tester,
  ) async {
    final client = await pumpEditing(tester, _pc);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('code-7751234000016')),
        matching: find.byTooltip('Quitar código'),
      ),
    );
    await tester.pumpAndSettle();
    await tapKey(tester, 'confirm-ok');
    expect((client.sent.last as RemoveBarcode).code, '7751234000016');
    await tapKey(tester, 'add-code-$boxId');
    await enter(tester, 'edit-code', '7751234000024'); // wrong check digit (3)
    await tapKey(tester, 'edit-save');
    expect(find.byKey(const Key('edit-error')), findsOneWidget);
    expect(client.sent, hasLength(1));
    await enter(tester, 'edit-code', '96385074');
    await tapKey(tester, 'edit-save');
    final add = client.sent.last as AddBarcode;
    expect(
      (add.presentationId, add.barcode.format),
      (boxId, BarcodeFormat.ean8),
    );
    await tapKey(tester, 'add-presentation');
    await enter(tester, 'edit-presentation-name', 'Pack x6');
    await enter(tester, 'edit-factor', '6');
    await enter(tester, 'edit-retail', '69');
    await tapKey(tester, 'edit-save');
    final p = (client.sent.last as AddPresentation).presentation;
    expect(
      (p.name, p.factorMilli, p.retailPriceCents, p.isBase),
      ('Pack x6', 6000, 6900, false),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('categories and brands: a new category from the product list', (
    tester,
  ) async {
    final client = await pumpEditing(tester, _tablet);
    await go(tester, '/productos');
    await tapKey(tester, 'catalog-names');
    expect(find.text('Orgánicos'), findsOneWidget);
    await tapKey(tester, 'add-category');
    await enter(tester, 'edit-catalog-name', 'Snacks');
    await tapKey(tester, 'edit-save');
    final e = client.sent.single as SaveCatalogName;
    expect(
      (e.brand, e.name, e.version, e.active),
      (false, 'Snacks', null, true),
    );
  });

  testWidgets('Trabajo sees no edits; a product not on the server yet '
      'cannot be edited', (tester) async {
    await pumpEditing(tester, _tablet, permissions: const {'catalog.create'});
    expect(find.byKey(const Key('edit-product')), findsNothing);
    expect(find.byKey(Key('edit-presentation-$baseId')), findsNothing);
    await go(tester, '/productos');
    expect(find.byKey(const Key('catalog-names')), findsNothing);
  });

  testWidgets('a product registered here waits for the pull to be edited', (
    tester,
  ) async {
    await pumpEditing(tester, _tablet, version: 0);
    expect(find.byKey(const Key('edit-not-synced')), findsOneWidget);
    expect(find.byKey(const Key('edit-product')), findsNothing);
  });
}

/// Records the edits instead of calling the server; [failure], when set,
/// refuses each one.
class _FakeCatalogClient implements CatalogClient {
  final sent = <CatalogEdit>[];
  CatalogFailure? failure;

  @override
  Future<void> Function() get afterChange => () async {};

  @override
  Future<void> edit(CatalogEdit Function(String requestId) build) async {
    final e = build(uuidV7());
    sent.add(e);
    if (failure case final f?) throw f;
  }

  @override
  Future<List<PriceChange>> priceChanges(String productId) async => const [];
}
