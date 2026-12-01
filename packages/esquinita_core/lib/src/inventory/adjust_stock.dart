import '../catalog/json_fields.dart';
import '../sync/uuid_v7.dart';

/// Why stock changed by hand (user, 2026-12-01). [code] is stored in
/// `stock_adjustments.reason` and `stock_movements.reason`.
enum AdjustReason {
  /// Stock that came in without a purchase ("Ingreso", "Agregar lote").
  entry('entry', 'Ingreso sin compra'),
  correction('correction', 'Corrección de stock'),
  lossDamaged('loss_damaged', 'Merma: dañado', loss: 'damaged'),
  lossExpired('loss_expired', 'Merma: vencido', loss: 'expired'),
  lossOther('loss_other', 'Merma: otro', loss: 'other'),

  /// Moves stock "sin lote" into a lot («¿Son de este lote?»): the product's
  /// total does not change.
  lotAssignment('lot_assignment', 'Asignar a lote'),
  internalUse('internal_use', 'Consumo interno'),
  sample('sample', 'Degustación / muestra');

  const AdjustReason(this.code, this.label, {this.loss});

  final String code;

  /// Spanish (Peru), for the screen.
  final String label;

  /// `stock_losses.reason` for a loss; null otherwise.
  final String? loss;

  bool get isLoss => loss != null;

  /// Only takes stock out.
  bool get outOnly => isLoss || this == internalUse || this == sample;

  static AdjustReason byCode(String code) => values.firstWhere(
    (r) => r.code == code,
    orElse: () => throw FormatException('reason: $code'),
  );
}

/// A lot created by an entry ("Agregar lote nuevo"); the id comes from the
/// device. If the product already has a lot with this code and expiry, the
/// server uses that one.
final class NewLot {
  const NewLot({
    required this.id,
    required this.productId,
    required this.lotCode,
    this.expiresOn,
  });

  final String id;
  final String productId;
  final String lotCode;

  /// `YYYY-MM-DD`; null: does not expire.
  final String? expiresOn;

  Map<String, Object?> toJson() => {
    'id': id,
    'product_id': productId,
    'lot_code': lotCode,
    'expires_on': expiresOn,
  };

  factory NewLot.fromJson(Map<String, Object?> j) => NewLot(
    id: reqField(j, 'id'),
    productId: reqField(j, 'product_id'),
    lotCode: reqField(j, 'lot_code'),
    expiresOn: optField(j, 'expires_on'),
  );
}

/// One line: ± [qtyMilli] base units of a product (and lot). [reason]
/// overrides the adjustment's (the lot-assignment lines of an entry).
final class AdjustLine {
  const AdjustLine({
    required this.id,
    required this.movementId,
    required this.productId,
    required this.qtyMilli,
    this.lotId,
    this.reason,
  });

  final String id;
  final String movementId;
  final String productId;
  final String? lotId;
  final int qtyMilli;
  final AdjustReason? reason;

  Map<String, Object?> toJson() => {
    'id': id,
    'movement_id': movementId,
    'product_id': productId,
    'lot_id': lotId,
    'qty_milli': qtyMilli,
    'reason': reason?.code,
  };

  factory AdjustLine.fromJson(Map<String, Object?> j) => AdjustLine(
    id: reqField(j, 'id'),
    movementId: reqField(j, 'movement_id'),
    productId: reqField(j, 'product_id'),
    lotId: optField(j, 'lot_id'),
    qtyMilli: reqField(j, 'qty_milli'),
    reason: switch (optField<String>(j, 'reason')) {
      null => null,
      final r => AdjustReason.byCode(r),
    },
  );
}

/// `AdjustStock` (docs/modelo-datos.md §6): entries, corrections, losses and
/// lot assignments, also offline. Each line becomes a `stock_movement`
/// (`adjustment`, or `loss` with a `stock_losses` row).
///
/// Taking stock out ([lowersStock]) needs `inventory.adjust`, or the PIN of
/// an Administrador on this device ([authorizedBy]). Entries do not (user,
/// 2026-12-01). [unitCostCents] (per base unit, entries of one product only)
/// updates the average cost like a purchase receipt, when its author has
/// `catalog.view_cost`.
final class AdjustStock {
  const AdjustStock({
    required this.adjustmentId,
    required this.reason,
    required this.lines,
    this.notes,
    this.authorizedBy,
    this.unitCostCents,
    this.newLots = const [],
  });

  static const type = 'AdjustStock';

  final String adjustmentId;
  final AdjustReason reason;
  final String? notes;
  final String? authorizedBy;
  final int? unitCostCents;
  final List<NewLot> newLots;
  final List<AdjustLine> lines;

  AdjustReason reasonOf(AdjustLine l) => l.reason ?? reason;

  /// Takes stock out of some product (a loss, or a net decrease), so it
  /// needs `inventory.adjust` or an Administrador's PIN.
  bool get lowersStock {
    final net = <String, int>{};
    for (final l in lines) {
      if (reasonOf(l).isLoss) return true;
      net[l.productId] = (net[l.productId] ?? 0) + l.qtyMilli;
    }
    return net.values.any((q) => q < 0);
  }

  /// Every rule broken, in Spanish (Peru); empty when valid. The server
  /// checks the same, and what needs the database, before applying.
  List<String> problems() {
    final p = <String>[
      if (!isUuid(adjustmentId)) 'Falta el id del ajuste.',
      if (lines.isEmpty) 'El ajuste no tiene líneas.',
      if (reason == AdjustReason.lotAssignment)
        '«Asignar a lote» va dentro de un ingreso.',
      if ((notes ?? '').length > 200) 'La nota es muy larga (máx. 200).',
      if (authorizedBy != null && !isUuid(authorizedBy!))
        'Autorización no válida.',
    ];
    if (unitCostCents case final c?) {
      if (c < 0) p.add('El costo no puede ser negativo.');
      if (reason != AdjustReason.entry) {
        p.add('El costo solo va en un ingreso.');
      }
      if (lines.map((l) => l.productId).toSet().length > 1) {
        p.add('El costo va en un ingreso de un solo producto.');
      }
    }
    final assigned = <String, int>{};
    final ids = <String>{};
    for (final l in lines) {
      final r = reasonOf(l);
      if (!isUuid(l.id) || !isUuid(l.movementId) || !isUuid(l.productId)) {
        p.add('Una línea no tiene id.');
      }
      if (l.lotId != null && !isUuid(l.lotId!)) p.add('Lote no válido.');
      if (!ids.add(l.id) || !ids.add(l.movementId)) {
        p.add('Una línea está repetida.');
      }
      if (l.qtyMilli == 0) p.add('La cantidad no puede ser 0.');
      if (r.outOnly && l.qtyMilli > 0) {
        p.add('«${r.label}» solo descuenta stock.');
      }
      if (r == AdjustReason.entry && l.qtyMilli < 0) {
        p.add('Un ingreso solo suma stock.');
      }
      if (r == AdjustReason.lotAssignment) {
        if (reason != AdjustReason.entry) {
          p.add('«Asignar a lote» va dentro de un ingreso.');
        }
        assigned[l.productId] = (assigned[l.productId] ?? 0) + l.qtyMilli;
      }
    }
    if (assigned.values.any((q) => q != 0)) {
      p.add('«Asignar a lote» no cambia el total del producto.');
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
        p.add('El lote ${n.lotCode} no tiene cantidad.');
      }
    }
    return p.toSet().toList();
  }

  Map<String, Object?> toPayload() => {
    'adjustment_id': adjustmentId,
    'reason': reason.code,
    'notes': (notes ?? '').trim().isEmpty ? null : notes!.trim(),
    'authorized_by': authorizedBy,
    'unit_cost_cents': unitCostCents,
    'new_lots': [for (final n in newLots) n.toJson()],
    'lines': [for (final l in lines) l.toJson()],
  };

  /// Throws [FormatException] for a malformed payload or a broken rule.
  factory AdjustStock.fromPayload(Map<String, Object?> p) {
    final a = AdjustStock(
      adjustmentId: reqField(p, 'adjustment_id'),
      reason: AdjustReason.byCode(reqField(p, 'reason')),
      notes: optField(p, 'notes'),
      authorizedBy: optField(p, 'authorized_by'),
      unitCostCents: optField(p, 'unit_cost_cents'),
      newLots: [for (final n in objectList(p, 'new_lots')) NewLot.fromJson(n)],
      lines: [for (final l in objectList(p, 'lines')) AdjustLine.fromJson(l)],
    );
    if (a.problems() case [final first, ...]) throw FormatException(first);
    return a;
  }
}

/// §3.4: the moving average after receiving [qtyMilli] at [costCents] per
/// base unit, with [onHandMilli] in stock at [avgCents]. Stock at 0 or
/// below takes the received cost. Rounded to the cent, half up.
int movingAverage({
  required int onHandMilli,
  required int avgCents,
  required int qtyMilli,
  required int costCents,
}) {
  final held = onHandMilli > 0 ? onHandMilli : 0;
  final total = held + qtyMilli;
  if (total <= 0) return costCents;
  return (2 * (held * avgCents + qtyMilli * costCents) + total) ~/ (2 * total);
}
