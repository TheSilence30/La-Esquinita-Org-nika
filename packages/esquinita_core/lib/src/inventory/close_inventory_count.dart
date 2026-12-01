import '../catalog/json_fields.dart';
import '../sync/uuid_v7.dart';
import 'adjust_stock.dart';

/// What a count covers.
enum CountScope {
  /// Every active product.
  all,

  /// The active products of one category.
  category,

  /// Whatever was scanned.
  list,
}

/// One product (and lot) counted. [expectedMilli] is this device's local
/// stock of it when it was counted (blind: never shown while counting);
/// the difference applied is counted − expected (docs/modelo-datos.md
/// §2.2).
final class CountLine {
  const CountLine({
    required this.id,
    required this.movementId,
    required this.productId,
    required this.expectedMilli,
    required this.countedMilli,
    required this.countedAt,
    required this.countedBy,
    this.lotId,
    this.pulledAt,
  });

  final String id;

  /// The `count` movement, when the difference is not 0.
  final String movementId;
  final String productId;
  final String? lotId;
  final int expectedMilli;
  final int countedMilli;
  final DateTime countedAt;
  final String countedBy;

  /// The server's time of this device's last pull before counting it.
  final DateTime? pulledAt;

  int get differenceMilli => countedMilli - expectedMilli;

  Map<String, Object?> toJson() => {
    'id': id,
    'movement_id': movementId,
    'product_id': productId,
    'lot_id': lotId,
    'expected_milli': expectedMilli,
    'counted_milli': countedMilli,
    'counted_at': countedAt.toUtc().toIso8601String(),
    'counted_by': countedBy,
    'pulled_at': pulledAt?.toUtc().toIso8601String(),
  };

  factory CountLine.fromJson(Map<String, Object?> j) {
    DateTime date(String k) =>
        DateTime.tryParse(reqField(j, k)) ??
        (throw FormatException('$k: date'));
    return CountLine(
      id: reqField(j, 'id'),
      movementId: reqField(j, 'movement_id'),
      productId: reqField(j, 'product_id'),
      lotId: optField(j, 'lot_id'),
      expectedMilli: reqField(j, 'expected_milli'),
      countedMilli: reqField(j, 'counted_milli'),
      countedAt: date('counted_at'),
      countedBy: reqField(j, 'counted_by'),
      pulledAt: switch (optField<String>(j, 'pulled_at')) {
        null => null,
        final s =>
          DateTime.tryParse(s) ?? (throw const FormatException('pulled_at')),
      },
    );
  }
}

/// `CloseInventoryCount` (docs/modelo-datos.md §6): a whole count, sent
/// once when its differences are applied, also offline. Each line with a
/// difference becomes a `count` movement. Applying needs `inventory.adjust`
/// or an Administrador's PIN on this device ([authorizedBy]), like taking
/// stock out (§4). [newLots]: lots found on the shelf the system did not
/// have.
final class CloseInventoryCount {
  const CloseInventoryCount({
    required this.countId,
    required this.scope,
    required this.openedAt,
    required this.lines,
    this.categoryId,
    this.authorizedBy,
    this.newLots = const [],
  });

  static const type = 'CloseInventoryCount';

  final String countId;
  final CountScope scope;
  final String? categoryId;
  final DateTime openedAt;
  final String? authorizedBy;
  final List<NewLot> newLots;
  final List<CountLine> lines;

  /// Every rule broken, in Spanish (Peru); empty when valid.
  List<String> problems() {
    final p = <String>[
      if (!isUuid(countId)) 'Falta el id del conteo.',
      if ((scope == CountScope.category) != (categoryId != null))
        'El conteo por categoría necesita su categoría.',
      if (categoryId != null && !isUuid(categoryId!)) 'Categoría no válida.',
      if (authorizedBy != null && !isUuid(authorizedBy!))
        'Autorización no válida.',
      if (lines.isEmpty) 'No hay nada contado.',
    ];
    final seen = <String>{};
    for (final l in lines) {
      if (!isUuid(l.id) ||
          !isUuid(l.movementId) ||
          !isUuid(l.productId) ||
          !isUuid(l.countedBy)) {
        p.add('Una línea no tiene id.');
      }
      if (l.lotId != null && !isUuid(l.lotId!)) p.add('Lote no válido.');
      if (l.countedMilli < 0) p.add('Lo contado no puede ser negativo.');
      if (!seen.add('${l.productId}|${l.lotId}')) {
        p.add('Un producto y lote está dos veces en el conteo.');
      }
    }
    for (final n in newLots) {
      if (!isUuid(n.id) || !isUuid(n.productId)) p.add('Lote nuevo sin id.');
      if (n.lotCode.trim().isEmpty || n.lotCode.length > 40) {
        p.add('Escribe el lote (hasta 40 caracteres).');
      }
      if (n.expiresOn case final e?
          when !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(e) ||
              DateTime.tryParse(e) == null) {
        p.add('Fecha de vencimiento no válida: $e.');
      }
      if (!lines.any((l) => l.lotId == n.id && l.productId == n.productId)) {
        p.add('El lote ${n.lotCode} no está contado.');
      }
    }
    return p.toSet().toList();
  }

  Map<String, Object?> toPayload() => {
    'count_id': countId,
    'scope': scope.name,
    'category_id': categoryId,
    'opened_at': openedAt.toUtc().toIso8601String(),
    'authorized_by': authorizedBy,
    'new_lots': [for (final n in newLots) n.toJson()],
    'lines': [for (final l in lines) l.toJson()],
  };

  /// Throws [FormatException] for a malformed payload or a broken rule.
  factory CloseInventoryCount.fromPayload(Map<String, Object?> p) {
    final c = CloseInventoryCount(
      countId: reqField(p, 'count_id'),
      scope: CountScope.values.firstWhere(
        (s) => s.name == p['scope'],
        orElse: () => throw FormatException('scope: ${p['scope']}'),
      ),
      categoryId: optField(p, 'category_id'),
      openedAt:
          DateTime.tryParse(reqField(p, 'opened_at')) ??
          (throw const FormatException('opened_at: date')),
      authorizedBy: optField(p, 'authorized_by'),
      newLots: [for (final n in objectList(p, 'new_lots')) NewLot.fromJson(n)],
      lines: [for (final l in objectList(p, 'lines')) CountLine.fromJson(l)],
    );
    if (c.problems() case [final first, ...]) throw FormatException(first);
    return c;
  }
}
