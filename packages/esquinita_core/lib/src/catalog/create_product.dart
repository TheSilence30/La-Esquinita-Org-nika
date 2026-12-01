import '../sync/uuid_v7.dart';
import 'barcode_check.dart';
import 'json_fields.dart';

/// A barcode of a new presentation; [generated] for the store's own `29…`.
final class NewBarcode {
  const NewBarcode({
    required this.code,
    required this.format,
    this.generated = false,
  });

  final String code;
  final BarcodeFormat format;
  final bool generated;

  Map<String, Object?> toJson() => {
    'code': code,
    'format': format.name,
    'generated': generated,
  };

  factory NewBarcode.fromJson(Map<String, Object?> b) => NewBarcode(
    code: reqField(b, 'code'),
    format: BarcodeFormat.values.firstWhere(
      (x) => x.name == b['format'],
      orElse: () => throw FormatException('format: ${b['format']}'),
    ),
    generated: reqField(b, 'generated'),
  );
}

/// A presentation of a new product (docs/modelo-datos.md §3.1).
final class NewPresentation {
  const NewPresentation({
    required this.id,
    required this.name,
    required this.factorMilli,
    required this.isBase,
    required this.retailPriceCents,
    this.wholesalePriceCents,
    this.wholesaleMinMilli,
    this.barcodes = const [],
  });

  final String id;
  final String name;

  /// Base units × 1000; the base presentation is 1000.
  final int factorMilli;
  final bool isBase;
  final int retailPriceCents;
  final int? wholesalePriceCents;
  final int? wholesaleMinMilli;
  final List<NewBarcode> barcodes;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'factor_milli': factorMilli,
    'is_base': isBase,
    'retail_price_cents': retailPriceCents,
    'wholesale_price_cents': wholesalePriceCents,
    'wholesale_min_milli': wholesaleMinMilli,
    'barcodes': [for (final b in barcodes) b.toJson()],
  };

  factory NewPresentation.fromJson(Map<String, Object?> x) => NewPresentation(
    id: reqField(x, 'id'),
    name: reqField(x, 'name'),
    factorMilli: reqField(x, 'factor_milli'),
    isBase: reqField(x, 'is_base'),
    retailPriceCents: reqField(x, 'retail_price_cents'),
    wholesalePriceCents: optField(x, 'wholesale_price_cents'),
    wholesaleMinMilli: optField(x, 'wholesale_min_milli'),
    barcodes: [
      for (final b in objectList(x, 'barcodes')) NewBarcode.fromJson(b),
    ],
  );

  /// Its own rules (not those across presentations), in Spanish (Peru).
  List<String> problems() {
    final label = '«$name»';
    return [
      if (!isUuid(id)) 'Presentación $label sin id.',
      if (name.trim().isEmpty) 'Una presentación no tiene nombre.',
      if (factorMilli <= 0)
        'La presentación $label necesita cuántas unidades base trae.',
      ...priceProblems(
        label,
        retailPriceCents: retailPriceCents,
        wholesalePriceCents: wholesalePriceCents,
        wholesaleMinMilli: wholesaleMinMilli,
      ),
      for (final b in barcodes)
        if (checkBarcode(b.code, scanned: b.format).error case final e?)
          '${b.code}: $e',
    ];
  }
}

/// The price rules of a presentation ([label] names it), in Spanish (Peru).
List<String> priceProblems(
  String label, {
  required int retailPriceCents,
  int? wholesalePriceCents,
  int? wholesaleMinMilli,
}) => [
  if (retailPriceCents < 0) 'Precio de $label no válido.',
  if ((wholesalePriceCents ?? 0) < 0 || (wholesaleMinMilli ?? 1) <= 0)
    'Precio mayorista de $label no válido.',
];

/// Stock counted when the product is registered: an `initial` movement,
/// never an edited balance (CLAUDE.md §6.1).
final class InitialStock {
  const InitialStock({
    required this.movementId,
    required this.qtyMilli,
    this.lotId,
    this.lotCode,
    this.expiresOn,
  });

  final String movementId;

  /// Base unit, > 0.
  final int qtyMilli;

  /// Products that track lots only.
  final String? lotId;
  final String? lotCode;

  /// `YYYY-MM-DD`; null: the lot does not expire.
  final String? expiresOn;

  Map<String, Object?> toJson() => {
    'movement_id': movementId,
    'qty_milli': qtyMilli,
    'lot_id': lotId,
    'lot_code': lotCode,
    'expires_on': expiresOn,
  };
}

/// `CreateProduct`: a product registered on a device, also offline
/// (docs/modelo-datos.md §6). Every id comes from the device.
final class CreateProduct {
  const CreateProduct({
    required this.productId,
    required this.internalCode,
    required this.name,
    required this.categoryId,
    required this.baseUnitId,
    required this.presentations,
    this.description,
    this.brandId,
    this.tracksLots = false,
    this.minStockMilli = 0,
    this.unitCostCents = 0,
    this.initialStock = const [],
  });

  static const type = 'CreateProduct';

  final String productId;
  final String internalCode;
  final String name;
  final String? description;
  final String categoryId;
  final String? brandId;
  final String baseUnitId;
  final bool tracksLots;
  final int minStockMilli;

  /// Purchase cost per base unit, the first average (§3.4).
  final int unitCostCents;
  final List<NewPresentation> presentations;
  final List<InitialStock> initialStock;

  /// Every rule broken, in Spanish (Peru), for the screen; empty when valid.
  /// The server checks the same before applying.
  List<String> problems() {
    final p = <String>[];
    if (!isUuid(productId)) p.add('Falta el id del producto.');
    if (internalCode.trim().isEmpty) p.add('Falta el código interno.');
    if (name.trim().isEmpty || name.length > 120) {
      p.add('El nombre debe tener de 1 a 120 caracteres.');
    }
    if (!isUuid(categoryId)) p.add('Elige una categoría.');
    if (brandId != null && !isUuid(brandId!)) p.add('Marca no válida.');
    if (!isUuid(baseUnitId)) p.add('Elige la unidad base.');
    if (minStockMilli < 0) p.add('El stock mínimo no puede ser negativo.');
    if (unitCostCents < 0) p.add('El costo no puede ser negativo.');

    final bases = presentations.where((x) => x.isBase).toList();
    if (bases.length != 1) {
      p.add('Debe haber exactamente una presentación base.');
    } else if (bases.single.factorMilli != 1000) {
      p.add('La presentación base equivale a 1 unidad base.');
    }
    final names = <String>{};
    final codes = <String>{};
    for (final x in presentations) {
      p.addAll(x.problems());
      if (!names.add(x.name.trim().toLowerCase())) {
        p.add('La presentación «${x.name}» está repetida.');
      }
      for (final b in x.barcodes) {
        if (!codes.add(b.code)) p.add('El código ${b.code} está repetido.');
      }
    }

    final lots = <String>{};
    for (final s in initialStock) {
      if (!isUuid(s.movementId)) p.add('Stock inicial sin id.');
      if (s.qtyMilli <= 0) p.add('El stock inicial debe ser mayor que 0.');
      if (s.expiresOn != null &&
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s.expiresOn!)) {
        p.add('Fecha de vencimiento no válida: ${s.expiresOn}.');
      }
      if (tracksLots) {
        if (s.lotId == null || !isUuid(s.lotId!)) p.add('Lote sin id.');
        if ((s.lotCode ?? '').trim().isEmpty) {
          p.add('Este producto controla lotes: escribe el lote.');
        }
        if (!lots.add('${s.lotCode?.trim()}|${s.expiresOn}')) {
          p.add('El lote ${s.lotCode} está repetido.');
        }
      } else if (s.lotId != null || s.lotCode != null || s.expiresOn != null) {
        p.add('Este producto no controla lotes.');
      }
    }
    return p;
  }

  Map<String, Object?> toPayload() => {
    'product_id': productId,
    'internal_code': internalCode,
    'name': name,
    'description': description,
    'category_id': categoryId,
    'brand_id': brandId,
    'base_unit_id': baseUnitId,
    'tracks_lots': tracksLots,
    'min_stock_milli': minStockMilli,
    'unit_cost_cents': unitCostCents,
    'presentations': [for (final x in presentations) x.toJson()],
    'initial_stock': [for (final s in initialStock) s.toJson()],
  };

  /// Throws [FormatException] for a malformed payload or a broken rule.
  factory CreateProduct.fromPayload(Map<String, Object?> p) {
    final cmd = CreateProduct(
      productId: reqField(p, 'product_id'),
      internalCode: reqField(p, 'internal_code'),
      name: reqField(p, 'name'),
      description: optField(p, 'description'),
      categoryId: reqField(p, 'category_id'),
      brandId: optField(p, 'brand_id'),
      baseUnitId: reqField(p, 'base_unit_id'),
      tracksLots: reqField(p, 'tracks_lots'),
      minStockMilli: reqField(p, 'min_stock_milli'),
      unitCostCents: reqField(p, 'unit_cost_cents'),
      presentations: [
        for (final x in objectList(p, 'presentations'))
          NewPresentation.fromJson(x),
      ],
      initialStock: [
        for (final s in objectList(p, 'initial_stock'))
          InitialStock(
            movementId: reqField(s, 'movement_id'),
            qtyMilli: reqField(s, 'qty_milli'),
            lotId: optField(s, 'lot_id'),
            lotCode: optField(s, 'lot_code'),
            expiresOn: optField(s, 'expires_on'),
          ),
      ],
    );
    if (cmd.problems() case [final first, ...]) throw FormatException(first);
    return cmd;
  }
}
