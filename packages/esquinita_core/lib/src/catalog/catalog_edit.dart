import '../sync/uuid_v7.dart';
import 'barcode_check.dart';
import 'create_product.dart';
import 'json_fields.dart';

/// An online catalog edit by the Administrador (`catalog.edit`,
/// docs/modelo-datos.md §6): `POST /catalog/edits`. Never offline in the
/// V1 (CLAUDE.md §7).
///
/// [requestId] is a UUID from the app, kept while the same edit is retried:
/// a server that already applied it answers what it answered the first time,
/// so a dropped connection never shows "the product changed" for a change
/// that was saved. Edits of an existing row carry the `version` the screen
/// showed; a newer one on the server refuses the edit (`stale`).
sealed class CatalogEdit {
  const CatalogEdit(this.requestId);

  final String requestId;

  /// `product.update`, `presentation.add`, …
  String get type;

  /// Every rule broken, in Spanish (Peru); empty when valid. The server
  /// checks the same before applying.
  List<String> problems() => [
    if (!isUuid(requestId)) 'Falta el id de la solicitud.',
    ..._problems(),
  ];

  List<String> _problems();

  Map<String, Object?> _fields();

  Map<String, Object?> toJson() => {
    'request_id': requestId,
    'type': type,
    ..._fields(),
  };

  /// Throws [FormatException] for a malformed body or a broken rule.
  factory CatalogEdit.fromJson(Map<String, Object?> j) {
    final String id = reqField(j, 'request_id');
    final CatalogEdit edit = switch (j['type']) {
      UpdateProduct.typeName => UpdateProduct(
        requestId: id,
        productId: reqField(j, 'product_id'),
        version: reqField(j, 'version'),
        name: reqField(j, 'name'),
        description: optField(j, 'description'),
        categoryId: reqField(j, 'category_id'),
        brandId: optField(j, 'brand_id'),
        minStockMilli: reqField(j, 'min_stock_milli'),
        active: reqField(j, 'active'),
      ),
      AddPresentation.typeName => AddPresentation(
        requestId: id,
        productId: reqField(j, 'product_id'),
        presentation: NewPresentation.fromJson(reqField(j, 'presentation')),
      ),
      UpdatePresentation.typeName => UpdatePresentation(
        requestId: id,
        presentationId: reqField(j, 'presentation_id'),
        version: reqField(j, 'version'),
        name: reqField(j, 'name'),
        active: reqField(j, 'active'),
        retailPriceCents: reqField(j, 'retail_price_cents'),
        wholesalePriceCents: optField(j, 'wholesale_price_cents'),
        wholesaleMinMilli: optField(j, 'wholesale_min_milli'),
        reason: optField(j, 'reason'),
      ),
      AddBarcode.typeName => AddBarcode(
        requestId: id,
        presentationId: reqField(j, 'presentation_id'),
        barcode: NewBarcode.fromJson(reqField(j, 'barcode')),
      ),
      RemoveBarcode.typeName => RemoveBarcode(
        requestId: id,
        code: reqField(j, 'code'),
      ),
      SaveCategory.typeName || SaveBrand.typeName => SaveCatalogName(
        requestId: id,
        brand: j['type'] == SaveBrand.typeName,
        id: reqField(j, 'id'),
        version: optField(j, 'version'),
        name: reqField(j, 'name'),
        active: reqField(j, 'active'),
      ),
      final t => throw FormatException('type: $t'),
    };
    if (edit.problems() case [final first, ...]) throw FormatException(first);
    return edit;
  }
}

/// The editable data of a product: everything but the internal code, the
/// base unit and lot tracking, which stay as registered (user, 2026-12-01).
/// [active] false hides it from sales; its stock and history stay.
final class UpdateProduct extends CatalogEdit {
  const UpdateProduct({
    required String requestId,
    required this.productId,
    required this.version,
    required this.name,
    required this.categoryId,
    required this.minStockMilli,
    required this.active,
    this.description,
    this.brandId,
  }) : super(requestId);

  static const typeName = 'product.update';

  final String productId;
  final int version;
  final String name;
  final String? description;
  final String categoryId;
  final String? brandId;
  final int minStockMilli;
  final bool active;

  @override
  String get type => typeName;

  @override
  List<String> _problems() => [
    if (!isUuid(productId)) 'Falta el id del producto.',
    if (name.trim().isEmpty || name.length > 120)
      'El nombre debe tener de 1 a 120 caracteres.',
    if (!isUuid(categoryId)) 'Elige una categoría.',
    if (brandId != null && !isUuid(brandId!)) 'Marca no válida.',
    if (minStockMilli < 0) 'El stock mínimo no puede ser negativo.',
  ];

  @override
  Map<String, Object?> _fields() => {
    'product_id': productId,
    'version': version,
    'name': name,
    'description': description,
    'category_id': categoryId,
    'brand_id': brandId,
    'min_stock_milli': minStockMilli,
    'active': active,
  };
}

/// A new presentation (never the base) of an existing product, with its
/// codes.
final class AddPresentation extends CatalogEdit {
  const AddPresentation({
    required String requestId,
    required this.productId,
    required this.presentation,
  }) : super(requestId);

  static const typeName = 'presentation.add';

  final String productId;
  final NewPresentation presentation;

  @override
  String get type => typeName;

  @override
  List<String> _problems() => [
    if (!isUuid(productId)) 'Falta el id del producto.',
    if (presentation.isBase) 'El producto ya tiene su presentación base.',
    ...presentation.problems(),
  ];

  @override
  Map<String, Object?> _fields() => {
    'product_id': productId,
    'presentation': presentation.toJson(),
  };
}

/// Name, prices and active of a presentation. The factor never changes:
/// a wrong one is deactivated and a new presentation added, so past
/// movements keep their meaning. Changed prices go to `price_changes` with
/// the optional [reason] (user, 2026-12-01).
final class UpdatePresentation extends CatalogEdit {
  const UpdatePresentation({
    required String requestId,
    required this.presentationId,
    required this.version,
    required this.name,
    required this.active,
    required this.retailPriceCents,
    this.wholesalePriceCents,
    this.wholesaleMinMilli,
    this.reason,
  }) : super(requestId);

  static const typeName = 'presentation.update';

  final String presentationId;
  final int version;
  final String name;
  final bool active;
  final int retailPriceCents;
  final int? wholesalePriceCents;
  final int? wholesaleMinMilli;
  final String? reason;

  @override
  String get type => typeName;

  @override
  List<String> _problems() => [
    if (!isUuid(presentationId)) 'Falta el id de la presentación.',
    if (name.trim().isEmpty || name.length > 60)
      'El nombre debe tener de 1 a 60 caracteres.',
    ...priceProblems(
      '«$name»',
      retailPriceCents: retailPriceCents,
      wholesalePriceCents: wholesalePriceCents,
      wholesaleMinMilli: wholesaleMinMilli,
    ),
    if ((reason ?? '').length > 200) 'El motivo es muy largo (máx. 200).',
  ];

  @override
  Map<String, Object?> _fields() => {
    'presentation_id': presentationId,
    'version': version,
    'name': name,
    'active': active,
    'retail_price_cents': retailPriceCents,
    'wholesale_price_cents': wholesalePriceCents,
    'wholesale_min_milli': wholesaleMinMilli,
    'reason': (reason ?? '').trim().isEmpty ? null : reason!.trim(),
  };
}

/// A barcode for a presentation. One removed earlier ([RemoveBarcode]) is
/// moved here; one another presentation uses is refused (unique in the
/// whole system, CLAUDE.md §6.12).
final class AddBarcode extends CatalogEdit {
  const AddBarcode({
    required String requestId,
    required this.presentationId,
    required this.barcode,
  }) : super(requestId);

  static const typeName = 'barcode.add';

  final String presentationId;
  final NewBarcode barcode;

  @override
  String get type => typeName;

  @override
  List<String> _problems() => [
    if (!isUuid(presentationId)) 'Falta el id de la presentación.',
    if (checkBarcode(barcode.code, scanned: barcode.format).error
        case final e?)
      '${barcode.code}: $e',
  ];

  @override
  Map<String, Object?> _fields() => {
    'presentation_id': presentationId,
    'barcode': barcode.toJson(),
  };
}

/// Takes a barcode off its presentation: deactivated, never deleted. It
/// can be added again, to any presentation.
final class RemoveBarcode extends CatalogEdit {
  const RemoveBarcode({required String requestId, required this.code})
    : super(requestId);

  static const typeName = 'barcode.remove';

  final String code;

  @override
  String get type => typeName;

  @override
  List<String> _problems() => [
    if (code.trim().isEmpty) 'Falta el código.',
  ];

  @override
  Map<String, Object?> _fields() => {'code': code.trim()};
}

/// Creates ([version] null) or renames/deactivates a category or a brand.
final class SaveCatalogName extends CatalogEdit {
  const SaveCatalogName({
    required String requestId,
    required this.brand,
    required this.id,
    required this.name,
    required this.active,
    this.version,
  }) : super(requestId);

  /// A brand; else a category.
  final bool brand;
  final String id;
  final int? version;
  final String name;
  final bool active;

  @override
  String get type => brand ? SaveBrand.typeName : SaveCategory.typeName;

  @override
  List<String> _problems() => [
    if (!isUuid(id)) 'Falta el id.',
    if (name.trim().isEmpty || name.length > 60)
      'El nombre debe tener de 1 a 60 caracteres.',
  ];

  @override
  Map<String, Object?> _fields() => {
    'id': id,
    'version': version,
    'name': name.trim(),
    'active': active,
  };
}

/// Type names of [SaveCatalogName].
abstract final class SaveCategory {
  static const typeName = 'category.save';
}

abstract final class SaveBrand {
  static const typeName = 'brand.save';
}
