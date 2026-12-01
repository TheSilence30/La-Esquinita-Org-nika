import 'package:esquinita_core/esquinita_core.dart';
import 'package:test/test.dart';

void main() {
  final id = uuidV7();

  UpdatePresentation prices({
    int retail = 450,
    int? wholesale,
    int? min,
    String? reason,
  }) => UpdatePresentation(
    requestId: id,
    presentationId: uuidV7(),
    version: 7,
    name: 'Caja x12',
    active: true,
    retailPriceCents: retail,
    wholesalePriceCents: wholesale,
    wholesaleMinMilli: min,
    reason: reason,
  );

  test('every edit survives JSON both ways', () {
    final edits = <CatalogEdit>[
      UpdateProduct(
        requestId: id,
        productId: uuidV7(),
        version: 3,
        name: 'Quinua 1 kg',
        categoryId: uuidV7(),
        brandId: uuidV7(),
        minStockMilli: 2000,
        active: false,
      ),
      AddPresentation(
        requestId: id,
        productId: uuidV7(),
        presentation: NewPresentation(
          id: uuidV7(),
          name: 'Caja x12',
          factorMilli: 12000,
          isBase: false,
          retailPriceCents: 5000,
          barcodes: const [
            NewBarcode(code: '7751271000017', format: BarcodeFormat.ean13),
          ],
        ),
      ),
      prices(wholesale: 400, min: 6000, reason: 'Subió el proveedor'),
      AddBarcode(
        requestId: id,
        presentationId: uuidV7(),
        barcode: const NewBarcode(
          code: '7751271000017',
          format: BarcodeFormat.ean13,
        ),
      ),
      RemoveBarcode(requestId: id, code: '7751271000017'),
      SaveCatalogName(
        requestId: id,
        brand: false,
        id: uuidV7(),
        name: 'Granos',
        active: true,
      ),
      SaveCatalogName(
        requestId: id,
        brand: true,
        id: uuidV7(),
        version: 9,
        name: 'Inka',
        active: false,
      ),
    ];
    for (final e in edits) {
      expect(e.problems(), isEmpty, reason: e.type);
      final back = CatalogEdit.fromJson(e.toJson());
      expect(back.runtimeType, e.runtimeType);
      expect(back.toJson(), e.toJson());
    }
  });

  test('prices: negative retail or wholesale, or a zero minimum, fail', () {
    expect(prices(retail: -1).problems(), ['Precio de «Caja x12» no válido.']);
    expect(prices(wholesale: -5).problems(), [
      'Precio mayorista de «Caja x12» no válido.',
    ]);
    expect(prices(wholesale: 400, min: 0).problems(), [
      'Precio mayorista de «Caja x12» no válido.',
    ]);
    expect(prices(retail: 0).problems(), isEmpty); // a free sample is valid
  });

  test('the reason is optional; blank is sent as none', () {
    expect(prices().toJson()['reason'], isNull);
    expect(prices(reason: '   ').toJson()['reason'], isNull);
    expect(prices(reason: ' Oferta ').toJson()['reason'], 'Oferta');
    expect(prices(reason: 'x' * 201).problems(), [
      'El motivo es muy largo (máx. 200).',
    ]);
  });

  test('a second base presentation is refused', () {
    final e = AddPresentation(
      requestId: id,
      productId: uuidV7(),
      presentation: NewPresentation(
        id: uuidV7(),
        name: 'Unidad',
        factorMilli: 1000,
        isBase: true,
        retailPriceCents: 100,
      ),
    );
    expect(e.problems(), ['El producto ya tiene su presentación base.']);
  });

  test('a barcode with a wrong check digit is refused', () {
    final e = AddBarcode(
      requestId: id,
      presentationId: uuidV7(),
      barcode: const NewBarcode(
        code: '7751271000018',
        format: BarcodeFormat.ean13,
      ),
    );
    expect(e.problems().single, startsWith('7751271000018: '));
  });

  test('fromJson: unknown type, missing request id or broken rule', () {
    expect(
      () => CatalogEdit.fromJson({'request_id': id, 'type': 'product.delete'}),
      throwsFormatException,
    );
    final json = prices().toJson()..['request_id'] = 'x';
    expect(() => CatalogEdit.fromJson(json), throwsFormatException);
    expect(
      () => CatalogEdit.fromJson(prices(retail: -1).toJson()),
      throwsFormatException,
    );
  });
}
