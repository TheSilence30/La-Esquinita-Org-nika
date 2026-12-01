// Online catalog edits against a real PostgreSQL. Set TEST_DATABASE_URL (CI
// does); without it these tests are skipped.
@Tags(['db'])
library;

import 'dart:async';

import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/auth_service.dart';
import 'package:esquinita_server/auth/bootstrap.dart';
import 'package:esquinita_server/catalog/catalog_edit_service.dart';
import 'package:esquinita_server/db.dart';
import 'package:esquinita_server/sync/push_service.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/schema.dart';

const _und = '019abb00-0000-7000-8000-000000000001';
const _organicos = '019abb00-0000-7000-8000-000000000011';
const _pc = '019abd00-0000-7000-8000-0000000000d2';
const _hasher = PasswordHasher(memoryKib: 64, iterations: 1);

void main() {
  final url = testDatabaseUrl;
  if (url == null) {
    test(
      'catalog edits against PostgreSQL',
      () {},
      skip: 'set TEST_DATABASE_URL',
    );
    return;
  }

  late Pool<void> db;
  late CatalogEditService edits;
  late AuthUser admin;

  setUpAll(() async {
    db = openPool(url);
    await resetSchema(db);
    await bootstrapUsers(db, {
      'ADMIN_INITIAL_PASSWORD': 'admin-inicial-1',
      'ADMIN_INITIAL_PIN': '1234',
      'STAFF_INITIAL_PASSWORD': 'trabajo-inicial-1',
      'STAFF_INITIAL_PIN': '5678',
    }, hasher: _hasher);
    final adminId =
        (await db.execute(
              "select id from users where username = 'Administrador'",
            )).single[0]!
            as String;
    admin = AuthUser(
      userId: adminId,
      deviceId: _pc,
      username: 'Administrador',
      permissions: const {'catalog.edit'},
    );
    edits = CatalogEditService(db);
  });

  tearDownAll(() => db.close());

  Future<List<Object?>> one(String sql, [Map<String, Object?>? p]) async =>
      (await db.execute(Sql.named(sql), parameters: p)).single.toList();

  Future<int> count(String sql, [Map<String, Object?>? p]) async =>
      (await one(sql, p)).single! as int;

  /// A product with Unidad (S/ 12.00, code [code]) and Caja x12, created
  /// through the push like on a device. Returns its ids.
  var sequence = 0;
  Future<({String product, String base, String box, String code})>
  product() async {
    final code = internalEan13(deviceDigit: 1, sequence: ++sequence);
    final p = CreateProduct(
      productId: uuidV7(),
      internalCode: 'P1-${uuidV7().substring(24)}',
      name: 'Quinua orgánica 500 g',
      categoryId: _organicos,
      baseUnitId: _und,
      unitCostCents: 850,
      presentations: [
        NewPresentation(
          id: uuidV7(),
          name: 'Unidad',
          factorMilli: 1000,
          isBase: true,
          retailPriceCents: 1200,
          barcodes: [NewBarcode(code: code, format: BarcodeFormat.ean13)],
        ),
        NewPresentation(
          id: uuidV7(),
          name: 'Caja x12',
          factorMilli: 12000,
          isBase: false,
          retailPriceCents: 13200,
        ),
      ],
    );
    final r = await PushService(db).push([
      SyncCommand(
        opId: uuidV7(),
        deviceId: _pc,
        userId: admin.userId,
        createdAt: DateTime.utc(2026, 12),
        type: CreateProduct.type,
        payload: p.toPayload(),
      ),
    ]);
    expect(r.single.status, PushStatus.applied);
    return (
      product: p.productId,
      base: p.presentations[0].id,
      box: p.presentations[1].id,
      code: code,
    );
  }

  Future<int> version(String table, String id) =>
      count('select version from $table where id = @id:uuid', {
        'id': id,
      });

  Future<UpdatePresentation> priceEdit(
    String presentation, {
    int retail = 1350,
    int? wholesale,
    String? reason,
    String name = 'Unidad',
    bool active = true,
  }) async => UpdatePresentation(
    requestId: uuidV7(),
    presentationId: presentation,
    version: await version('product_presentations', presentation),
    name: name,
    active: active,
    retailPriceCents: retail,
    wholesalePriceCents: wholesale,
    reason: reason,
  );

  Matcher refused(String code) => throwsA(
    isA<CatalogEditException>().having((e) => e.code, 'code', code),
  );

  test('a price change writes price_changes and its audit with the new '
      'price, in one transaction', () async {
    final ids = await product();
    final before = await version('product_presentations', ids.base);
    expect(
      await edits.apply(
        admin,
        await priceEdit(ids.base, wholesale: 1100, reason: 'Subió el costo'),
      ),
      {'status': 'applied'},
    );
    expect(
      await one(
        'select retail_price_cents, wholesale_price_cents, version > @v:int8 '
        'from product_presentations where id = @id:uuid',
        {'id': ids.base, 'v': before},
      ),
      [1350, 1100, true], // a new version: devices get it on the next pull
    );
    expect(
      await one(
        'select old_retail_cents, new_retail_cents, old_wholesale_cents, '
        'new_wholesale_cents, reason, user_id, device_id from price_changes '
        'where presentation_id = @id:uuid',
        {'id': ids.base},
      ),
      [1200, 1350, null, 1100, 'Subió el costo', admin.userId, _pc],
    );
    expect(
      await one(
        'select before, after, reason from audit_log where action = '
        "'catalog.change_price' and entity_id = @id:text",
        {'id': ids.base},
      ),
      [
        {
          'retail_price_cents': 1200,
          'wholesale_price_cents': null,
          'wholesale_min_milli': null,
        },
        {
          'retail_price_cents': 1350,
          'wholesale_price_cents': 1100,
          'wholesale_min_milli': null,
        },
        'Subió el costo',
      ],
    );
    final history = await edits.priceChanges(ids.product);
    expect(history.single['presentation'], 'Unidad');
    expect(history.single['new_retail_cents'], 1350);
    expect(history.single['user'], isNotEmpty);
  });

  test('no reason is fine; renaming without new prices is no price '
      'change', () async {
    final ids = await product();
    await edits.apply(
      admin,
      await priceEdit(ids.box, retail: 12000, name: 'Caja x12'),
    );
    expect(
      await one(
        'select reason from price_changes where presentation_id = @id:uuid',
        {'id': ids.box},
      ),
      [null],
    );
    await edits.apply(
      admin,
      await priceEdit(ids.box, retail: 12000, name: 'Caja x 12'),
    );
    expect(
      await count(
        'select count(*) from price_changes where presentation_id = @id:uuid',
        {'id': ids.box},
      ),
      1,
    );
    expect(
      await count(
        "select count(*) from audit_log where action = 'catalog.edit' "
        'and entity_id = @id:text',
        {'id': ids.box},
      ),
      1,
    );
  });

  test('the same request_id again gets the first answer, applied once; '
      'reused for another edit it is refused', () async {
    final ids = await product();
    final edit = await priceEdit(ids.base, retail: 1500);
    expect(await edits.apply(admin, edit), {'status': 'applied'});
    // The connection dropped after the save: the app sends it again with the
    // old version. Not "stale": the same answer, nothing applied twice.
    expect(await edits.apply(admin, edit), {'status': 'applied'});
    expect(
      await count(
        'select count(*) from price_changes where presentation_id = @id:uuid',
        {'id': ids.base},
      ),
      1,
    );
    final other = UpdatePresentation(
      requestId: edit.requestId,
      presentationId: ids.base,
      version: edit.version,
      name: 'Unidad',
      active: true,
      retailPriceCents: 1600,
    );
    expect(
      () => edits.apply(admin, other),
      refused(CatalogEditException.requestReused),
    );
  });

  test('two retries at once: one applies, the other gets its answer', () async {
    final ids = await product();
    final edit = await priceEdit(ids.base, retail: 1700);
    final answers = await Future.wait([
      edits.apply(admin, edit),
      edits.apply(admin, edit),
    ]);
    expect(answers, [
      {'status': 'applied'},
      {'status': 'applied'},
    ]);
    expect(
      await count(
        'select count(*) from price_changes where presentation_id = @id:uuid',
        {'id': ids.base},
      ),
      1,
    );
  });

  test('an old version is refused (stale) and changes nothing', () async {
    final ids = await product();
    final first = await priceEdit(ids.base, retail: 1300);
    final second = await priceEdit(ids.base, retail: 1400); // same version
    await edits.apply(admin, first);
    await expectLater(
      edits.apply(admin, second),
      refused(CatalogEditException.stale),
    );
    expect(
      await count(
        'select retail_price_cents from product_presentations '
        'where id = @id:uuid',
        {'id': ids.base},
      ),
      1300,
    );
    // A refused edit leaves no claim: a corrected retry is a new edit.
    expect(
      await count(
        'select count(*) from catalog_edits where request_id = @r:uuid',
        {'r': second.requestId},
      ),
      0,
    );
  });

  test(
    'the base presentation cannot be deactivated; another one can',
    () async {
      final ids = await product();
      await expectLater(
        edits.apply(
          admin,
          await priceEdit(ids.base, retail: 1200, active: false),
        ),
        refused(CatalogEditException.basePresentation),
      );
      await edits.apply(
        admin,
        await priceEdit(
          ids.box,
          retail: 13200,
          name: 'Caja x12',
          active: false,
        ),
      );
      expect(
        await one(
          'select active from product_presentations where id = @id:uuid',
          {'id': ids.box},
        ),
        [false],
      );
    },
  );

  test('product data: name, category, brand, minimum and active, audited; '
      'internal code, unit and lots stay', () async {
    final ids = await product();
    final brand = uuidV7();
    await edits.apply(
      admin,
      SaveCatalogName(
        requestId: uuidV7(),
        brand: true,
        id: brand,
        name: 'Inka',
        active: true,
      ),
    );
    await edits.apply(
      admin,
      UpdateProduct(
        requestId: uuidV7(),
        productId: ids.product,
        version: await version('products', ids.product),
        name: 'Quinua blanca 500 g',
        description: '  ',
        categoryId: _organicos,
        brandId: brand,
        minStockMilli: 6000,
        active: false,
      ),
    );
    expect(
      await one(
        'select name, description, brand_id, min_stock_milli, active, '
        'base_unit_id, tracks_lots from products where id = @id:uuid',
        {'id': ids.product},
      ),
      ['Quinua blanca 500 g', null, brand, 6000, false, _und, false],
    );
    expect(
      await one(
        "select before->>'name', after->>'name', after->>'active' "
        "from audit_log where action = 'catalog.edit' "
        "and entity_type = 'products' and entity_id = @id:text",
        {'id': ids.product},
      ),
      ['Quinua orgánica 500 g', 'Quinua blanca 500 g', 'false'],
    );
  });

  test('a deactivated or unknown category is refused for a product', () async {
    final ids = await product();
    final closed = uuidV7();
    await edits.apply(
      admin,
      SaveCatalogName(
        requestId: uuidV7(),
        brand: false,
        id: closed,
        name: 'Temporada',
        active: false,
      ),
    );
    for (final category in [closed, uuidV7()]) {
      await expectLater(
        edits.apply(
          admin,
          UpdateProduct(
            requestId: uuidV7(),
            productId: ids.product,
            version: await version('products', ids.product),
            name: 'Quinua',
            categoryId: category,
            minStockMilli: 0,
            active: true,
          ),
        ),
        refused(CatalogEditException.unknownReference),
      );
    }
  });

  test(
    'a new presentation with its code; a repeated name is refused',
    () async {
      final ids = await product();
      final pack = uuidV7();
      await edits.apply(
        admin,
        AddPresentation(
          requestId: uuidV7(),
          productId: ids.product,
          presentation: NewPresentation(
            id: pack,
            name: 'Pack x6',
            factorMilli: 6000,
            isBase: false,
            retailPriceCents: 6900,
            barcodes: const [
              NewBarcode(code: '96385074', format: BarcodeFormat.ean8),
            ],
          ),
        ),
      );
      expect(
        await one(
          "select presentation_id from barcodes where code = '96385074'",
        ),
        [pack],
      );
      await expectLater(
        edits.apply(
          admin,
          AddPresentation(
            requestId: uuidV7(),
            productId: ids.product,
            presentation: NewPresentation(
              id: uuidV7(),
              name: 'pack X6',
              factorMilli: 6000,
              isBase: false,
              retailPriceCents: 6900,
            ),
          ),
        ),
        refused(CatalogEditException.nameTaken),
      );
    },
  );

  test('barcodes: one in use elsewhere is refused with its product; removed, '
      'it can move to another presentation', () async {
    final a = await product();
    final b = await product();
    AddBarcode add(String presentation) => AddBarcode(
      requestId: uuidV7(),
      presentationId: presentation,
      barcode: NewBarcode(code: a.code, format: BarcodeFormat.ean13),
    );
    await expectLater(
      edits.apply(admin, add(b.box)),
      throwsA(
        isA<CatalogEditException>()
            .having((e) => e.code, 'code', 'duplicate_barcode')
            .having(
              (e) => e.details['product'],
              'product',
              'Quinua orgánica 500 g',
            ),
      ),
    );
    await edits.apply(
      admin,
      RemoveBarcode(requestId: uuidV7(), code: a.code),
    );
    expect(
      await one('select active from barcodes where code = @c:text', {
        'c': a.code,
      }),
      [false], // deactivated, never deleted
    );
    await edits.apply(admin, add(b.box));
    expect(
      await one(
        'select presentation_id, active from barcodes where code = @c:text',
        {'c': a.code},
      ),
      [b.box, true],
    );
    expect(a.base, isNot(b.box));
  });

  test('a removed code is free for a product registered later on a device '
      '(CreateProduct takes it, no conflict)', () async {
    final a = await product();
    await edits.apply(admin, RemoveBarcode(requestId: uuidV7(), code: a.code));
    sequence--; // the next product() reuses a's code
    final b = await product(); // expects applied, not conflict
    expect(b.code, a.code);
    expect(
      await one(
        'select presentation_id, active from barcodes where code = @c:text',
        {'c': a.code},
      ),
      [b.base, true],
    );
    expect(await count('select count(*) from sync_conflicts'), 0);
  });

  test('categories and brands: create, rename, deactivate; names unique '
      'ignoring case', () async {
    final id = uuidV7();
    await edits.apply(
      admin,
      SaveCatalogName(
        requestId: uuidV7(),
        brand: false,
        id: id,
        name: 'Snacks',
        active: true,
      ),
    );
    await edits.apply(
      admin,
      SaveCatalogName(
        requestId: uuidV7(),
        brand: false,
        id: id,
        version: await version('categories', id),
        name: 'Snacks saludables',
        active: false,
      ),
    );
    expect(
      await one('select name, active from categories where id = @id:uuid', {
        'id': id,
      }),
      ['Snacks saludables', false],
    );
    await expectLater(
      edits.apply(
        admin,
        SaveCatalogName(
          requestId: uuidV7(),
          brand: false,
          id: uuidV7(),
          name: 'SNACKS SALUDABLES',
          active: true,
        ),
      ),
      refused(CatalogEditException.nameTaken),
    );
  });

  test('an unknown product or presentation is not found', () async {
    await expectLater(
      edits.apply(
        admin,
        UpdatePresentation(
          requestId: uuidV7(),
          presentationId: uuidV7(),
          version: 1,
          name: 'Unidad',
          active: true,
          retailPriceCents: 100,
        ),
      ),
      refused(CatalogEditException.notFound),
    );
  });
}
