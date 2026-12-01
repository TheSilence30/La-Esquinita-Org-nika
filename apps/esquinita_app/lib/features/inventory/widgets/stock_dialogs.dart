import 'package:esquinita_core/esquinita_core.dart' hide LotStock;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/lima_time.dart';
import '../../../app/theme.dart';
import '../../../data/local/catalog_store.dart';
import '../../../data/local/database.dart';
import '../../auth/application/auth_providers.dart';
import '../../auth/widgets/authorize_dialog.dart';
import '../../catalog/application/product_draft.dart';
import '../../catalog/widgets/product_sheet.dart';
import '../application/inventory_providers.dart';
import '../application/kardex.dart';

// Task 6, on the product sheet of both shells: entries ("Agregar lote
// nuevo" / "Ingreso"), corrections and losses, and the kardex. All work
// offline: an AdjustStock command in the outbox.

/// `30/04/2027` → `2027-04-30`; null when it is not a real date.
String? isoDate(String text) {
  final m = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(text.trim());
  if (m == null) return null;
  final (d, mo, y) = (int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  final t = DateTime.utc(y, mo, d);
  if (t.year != y || t.month != mo || t.day != d) return null;
  String two(int n) => n.toString().padLeft(2, '0');
  return '$y-${two(mo)}-${two(d)}';
}

/// `2027-04-30` → `30/04/2027`.
String shortDate(String iso) {
  final [y, m, d] = iso.split('-');
  return '$d/$m/$y';
}

InputDecoration _field(String label, {String? helper, String? prefix}) =>
    InputDecoration(
      labelText: label,
      helperText: helper,
      prefixText: prefix,
      border: const OutlineInputBorder(),
    );

/// Records [a] for the user on screen; true when saved, else shows why.
Future<bool> _record(
  BuildContext context,
  WidgetRef ref,
  AdjustStock a,
  void Function(String) refuse,
) async {
  final session = ref.read(currentSessionProvider);
  if (session == null) return false;
  try {
    await ref
        .read(inventoryStoreProvider)
        .recordAdjustStock(a, userId: session.userId);
    return true;
  } on CatalogException catch (e) {
    refuse(e.message);
    return false;
  }
}

class _Frame extends StatelessWidget {
  const _Frame({
    required this.title,
    required this.fields,
    required this.onSave,
    required this.busy,
    this.error,
  });

  final String title;
  final List<Widget> fields;
  final VoidCallback onSave;
  final bool busy;
  final String? error;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final f in fields)
              Padding(padding: const EdgeInsets.only(bottom: 12), child: f),
            if (error case final e?)
              Text(
                e,
                key: const Key('stock-error'),
                style: const TextStyle(color: EsquinitaColors.red),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        key: const Key('stock-save'),
        onPressed: busy ? null : onSave,
        child: const Text('Guardar'),
      ),
    ],
  );
}

Future<bool> _ask(
  BuildContext context,
  String title,
  String text, {
  String yes = 'Sí',
  String no = 'No',
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            key: const Key('ask-no'),
            onPressed: () => Navigator.pop(d, false),
            child: Text(no),
          ),
          FilledButton(
            key: const Key('ask-yes'),
            onPressed: () => Navigator.pop(d, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

// --- entries -----------------------------------------------------------------

/// "Agregar lote nuevo" (products with lots) or "Ingreso" (the rest):
/// stock in without a purchase. No PIN: Trabajo registers goods that
/// arrive (user, 2026-12-01). The cost, only with `catalog.view_cost`,
/// moves the average like a receipt.
class StockEntryDialog extends ConsumerStatefulWidget {
  const StockEntryDialog({
    super.key,
    required this.detail,
    required this.canViewCost,
  });

  final ProductDetail detail;
  final bool canViewCost;

  @override
  ConsumerState<StockEntryDialog> createState() => _StockEntryDialogState();
}

class _StockEntryDialogState extends ConsumerState<StockEntryDialog> {
  late ReplicaPresentation _presentation = widget.detail.presentations
      .firstWhere((x) => x.presentation.isBase)
      .presentation;
  final _qty = TextEditingController();
  final _lot = TextEditingController();
  final _expiry = TextEditingController();
  final _cost = TextEditingController();
  bool _noExpiry = false;
  bool _busy = false;
  String? _error;

  // Ids kept while the dialog is open: saving twice never doubles a lot.
  final _adjustmentId = uuidV7();
  final _newLotId = uuidV7();

  bool get _lots => widget.detail.product.tracksLots;
  String get _unit => widget.detail.unit.code;

  @override
  void dispose() {
    for (final c in [_qty, _lot, _expiry, _cost]) {
      c.dispose();
    }
    super.dispose();
  }

  void _refuse(String m) => setState(() {
    _busy = false;
    _error = m;
  });

  Future<void> _save() async {
    final qty = parseMilli(_qty.text);
    if (qty == null || qty == 0) return _refuse('Escribe la cantidad.');
    final base = toBaseUnits(Quantity(qty), _presentation.factorMilli).milli;
    if (base == 0) return _refuse('Escribe la cantidad.');
    final cost = _cost.text.trim().isEmpty ? null : parseCents(_cost.text);
    if (_cost.text.trim().isNotEmpty && cost == null) {
      return _refuse('Revisa el costo.');
    }
    final p = widget.detail.product;
    String? lotId;
    final newLots = <NewLot>[];
    final lines = <AdjustLine>[];
    AdjustLine line(int q, {String? lot, AdjustReason? r}) => AdjustLine(
      id: uuidV7(),
      movementId: uuidV7(),
      productId: p.id,
      lotId: lot,
      qtyMilli: q,
      reason: r,
    );
    if (_lots) {
      final code = _lot.text.trim();
      if (code.isEmpty) return _refuse('Escribe el lote.');
      final expires = _noExpiry ? null : isoDate(_expiry.text);
      if (!_noExpiry && expires == null) {
        return _refuse(
          'Escribe el vencimiento (dd/mm/aaaa) o marca «No vence».',
        );
      }
      final existing = [
        for (final s in widget.detail.stock)
          if (s.lot case final l?
              when l.lotCode == code && l.expiresOn == expires)
            l,
      ];
      lotId = existing.isEmpty ? _newLotId : existing.first.id;
      if (existing.isEmpty) {
        newLots.add(
          NewLot(id: lotId, productId: p.id, lotCode: code, expiresOn: expires),
        );
      }
      lines.add(line(base, lot: lotId));
      // «¿Son de este lote?»: stock "sin lote" (usually sold before the
      // product had a lot) moves into this lot; the total does not change.
      final loose = widget.detail.stock
          .where((s) => s.lot == null)
          .fold<int>(0, (t, s) => t + s.qtyMilli);
      if (loose != 0 && mounted) {
        final same = await _ask(
          context,
          '¿Son de este lote?',
          'Hay ${qtyText(loose, _unit)} sin lote'
              '${loose < 0 ? ' (vendidas antes de registrar un lote)' : ''}. '
              '¿Son del lote $code?',
        );
        if (same) {
          lines
            ..add(line(-loose, r: AdjustReason.lotAssignment))
            ..add(line(loose, lot: lotId, r: AdjustReason.lotAssignment));
        }
      }
    } else {
      lines.add(line(base));
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    if (!mounted) return;
    final ok = await _record(
      context,
      ref,
      AdjustStock(
        adjustmentId: _adjustmentId,
        reason: AdjustReason.entry,
        unitCostCents: widget.canViewCost ? cost : null,
        newLots: newLots,
        lines: lines,
      ),
      _refuse,
    );
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => _Frame(
    title: _lots ? 'Agregar lote nuevo' : 'Ingreso de stock',
    busy: _busy,
    error: _error,
    onSave: _save,
    fields: [
      Text(
        widget.detail.product.name,
        style: Theme.of(context).textTheme.titleMedium,
      ),
      DropdownButtonFormField<String>(
        initialValue: _presentation.id,
        decoration: _field('Presentación'),
        items: [
          for (final (:presentation, barcodes: _)
              in widget.detail.presentations)
            if (presentation.active)
              DropdownMenuItem(
                value: presentation.id,
                child: Text(
                  presentation.isBase
                      ? presentation.name
                      : '${presentation.name} '
                            '(${qtyText(presentation.factorMilli, _unit)})',
                ),
              ),
        ],
        onChanged: (v) => setState(
          () => _presentation = widget.detail.presentations
              .firstWhere((x) => x.presentation.id == v)
              .presentation,
        ),
      ),
      TextField(
        key: const Key('stock-qty'),
        controller: _qty,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: _field('Cantidad'),
      ),
      if (_lots) ...[
        TextField(
          key: const Key('stock-lot'),
          controller: _lot,
          decoration: _field('Lote', helper: 'El que trae el empaque'),
        ),
        TextField(
          key: const Key('stock-expiry'),
          controller: _expiry,
          enabled: !_noExpiry,
          keyboardType: TextInputType.datetime,
          decoration: _field('Vence', helper: 'dd/mm/aaaa'),
        ),
        CheckboxListTile(
          key: const Key('stock-no-expiry'),
          contentPadding: EdgeInsets.zero,
          title: const Text('No vence'),
          value: _noExpiry,
          onChanged: (v) => setState(() => _noExpiry = v ?? false),
        ),
      ],
      if (widget.canViewCost)
        TextField(
          key: const Key('stock-cost'),
          controller: _cost,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: _field(
            'Costo por $_unit (opcional)',
            prefix: 'S/ ',
            helper: 'Si lo escribes, actualiza el costo promedio',
          ),
        ),
    ],
  );
}

// --- corrections and losses --------------------------------------------------

/// Corrections (up or down), losses, internal use and samples. Taking stock
/// out without `inventory.adjust` asks for an Administrador's PIN
/// (user, 2026-12-01).
class StockAdjustDialog extends ConsumerStatefulWidget {
  const StockAdjustDialog({super.key, required this.detail});

  final ProductDetail detail;

  @override
  ConsumerState<StockAdjustDialog> createState() => _StockAdjustDialogState();
}

class _StockAdjustDialogState extends ConsumerState<StockAdjustDialog> {
  static const _reasons = [
    AdjustReason.correction,
    AdjustReason.lossDamaged,
    AdjustReason.lossExpired,
    AdjustReason.lossOther,
    AdjustReason.internalUse,
    AdjustReason.sample,
  ];

  AdjustReason _reason = AdjustReason.lossDamaged;
  bool _add = false; // corrections only
  late LotStock? _lot = _lots.isEmpty ? null : _lots.first;
  final _qty = TextEditingController();
  final _notes = TextEditingController();
  bool _busy = false;
  String? _error;
  final _adjustmentId = uuidV7();
  final _lineId = uuidV7();
  final _movementId = uuidV7();

  List<LotStock> get _lots =>
      widget.detail.product.tracksLots ? widget.detail.stock : const [];
  String get _unit => widget.detail.unit.code;

  @override
  void dispose() {
    _qty.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _refuse(String m) => setState(() {
    _busy = false;
    _error = m;
  });

  Future<void> _save() async {
    final qty = parseMilli(_qty.text);
    if (qty == null || qty == 0) return _refuse('Escribe la cantidad.');
    if (widget.detail.product.tracksLots && _lot == null) {
      return _refuse('Este producto aún no tiene lotes.');
    }
    final signed = (_reason == AdjustReason.correction && _add) ? qty : -qty;
    final held = widget.detail.product.tracksLots
        ? _lot!.qtyMilli
        : widget.detail.stockMilli;
    if (signed < 0 && held + signed < 0) {
      final go = await _ask(
        context,
        'Quedará en negativo',
        'Hay ${qtyText(held, _unit)}${widget.detail.localStock ? ' (stock local)' : ''}. '
            '¿Sacar ${qtyText(-signed, _unit)} igual?',
        yes: 'Sacar igual',
        no: 'Volver',
      );
      if (!go) return;
    }
    var a = AdjustStock(
      adjustmentId: _adjustmentId,
      reason: _reason,
      notes: _notes.text,
      lines: [
        AdjustLine(
          id: _lineId,
          movementId: _movementId,
          productId: widget.detail.product.id,
          lotId: _lot?.lot?.id,
          qtyMilli: signed,
        ),
      ],
    );
    final session = ref.read(currentSessionProvider);
    if (a.lowersStock &&
        !(session?.can(Permissions.inventoryAdjust) ?? false)) {
      if (!mounted) return;
      final by = await askAuthorization(
        context,
        permission: Permissions.inventoryAdjust,
        what:
            '${_reason.label}: sacar ${qtyText(-signed, _unit)} de '
            '«${widget.detail.product.name}».',
      );
      if (by == null) return;
      a = AdjustStock(
        adjustmentId: a.adjustmentId,
        reason: a.reason,
        notes: a.notes,
        authorizedBy: by,
        lines: a.lines,
      );
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    if (!mounted) return;
    if (await _record(context, ref, a, _refuse) && mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) => _Frame(
    title: 'Ajustar stock',
    busy: _busy,
    error: _error,
    onSave: _save,
    fields: [
      Text(
        '${widget.detail.product.name} · '
        '${widget.detail.localStock ? 'stock local' : 'stock'} '
        '${qtyText(widget.detail.stockMilli, _unit)}',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      DropdownButtonFormField<AdjustReason>(
        key: const Key('adjust-reason'),
        initialValue: _reason,
        decoration: _field('Motivo'),
        items: [
          for (final r in _reasons)
            DropdownMenuItem(value: r, child: Text(r.label)),
        ],
        onChanged: (v) => setState(() => _reason = v ?? _reason),
      ),
      if (_reason == AdjustReason.correction)
        SegmentedButton<bool>(
          key: const Key('adjust-direction'),
          segments: const [
            ButtonSegment(value: false, label: Text('Restar')),
            ButtonSegment(value: true, label: Text('Sumar')),
          ],
          selected: {_add},
          onSelectionChanged: (s) => setState(() => _add = s.single),
        ),
      if (widget.detail.product.tracksLots)
        DropdownButtonFormField<int>(
          key: const Key('adjust-lot'),
          initialValue: _lot == null ? null : _lots.indexOf(_lot!),
          decoration: _field('Lote'),
          items: [
            for (final (i, s) in _lots.indexed)
              DropdownMenuItem(
                value: i,
                child: Text(
                  '${s.lot?.lotCode ?? 'Sin lote'}'
                  '${s.lot?.expiresOn == null ? '' : ' · vence ${shortDate(s.lot!.expiresOn!)}'}'
                  ' · ${qtyText(s.qtyMilli, _unit)}',
                ),
              ),
          ],
          onChanged: (i) => setState(() => _lot = i == null ? null : _lots[i]),
        ),
      TextField(
        key: const Key('adjust-qty'),
        controller: _qty,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: _field('Cantidad ($_unit)'),
      ),
      TextField(
        controller: _notes,
        maxLength: 200,
        decoration: _field('Nota (opcional)'),
      ),
    ],
  );
}

// --- kardex ------------------------------------------------------------------

/// `Stock inicial`, `Merma`, … for a movement type.
String movementLabel(String type, String? reason) {
  final r = switch (reason) {
    null => null,
    final code =>
      AdjustReason.values
          .where((x) => x.code == code)
          .map((x) => x.label)
          .firstOrNull,
  };
  return switch (type) {
    'initial' => 'Stock inicial',
    'adjustment' => r ?? 'Ajuste',
    'loss' => r ?? 'Merma',
    'count' => 'Conteo',
    'sale' => 'Venta',
    'sale_void' => 'Anulación de venta',
    'sale_return' => 'Devolución',
    'purchase_receipt' => 'Recepción de compra',
    _ => type,
  };
}

/// Every movement of the product, newest first: when, what, how much, lot,
/// who, on which device, why, who authorized, and the balance after it.
/// This device's unconfirmed ones on top (user, 2026-12-01).
class KardexDialog extends ConsumerWidget {
  const KardexDialog({super.key, required this.detail});

  final ProductDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = detail.product.id;
    final view = ref.watch(kardexProvider(id));
    final unit = detail.unit.code;
    final t = Theme.of(context).textTheme;
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text('Kardex · ${detail.product.name}')),
          IconButton(
            tooltip: 'Actualizar',
            onPressed: () => ref.invalidate(kardexProvider(id)),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: 480,
        child: switch (view) {
          AsyncData(:final value) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!value.online)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Sin conexión: solo los movimientos de este equipo.',
                    key: Key('kardex-offline'),
                    style: TextStyle(color: EsquinitaColors.amber),
                  ),
                ),
              Expanded(
                child: value.rows.isEmpty
                    ? const Center(child: Text('Sin movimientos.'))
                    : ListView.separated(
                        itemCount: value.rows.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final r = value.rows[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(movementLabel(r.type, r.reason)),
                            subtitle: Text(
                              [
                                limaDateTime(r.at),
                                if (r.lotCode case final l?)
                                  'Lote $l'
                                      '${r.expiresOn == null ? '' : ' (vence ${shortDate(r.expiresOn!)})'}',
                                [?r.user, ?r.device].join(' · '),
                                if (r.authorizedBy case final a?)
                                  'Autorizó: $a',
                                if (r.unitCostCents case final c?)
                                  'Costo ${Money(c).format()} por $unit',
                                switch (r.state) {
                                  KardexState.pending =>
                                    'Pendiente de sincronizar',
                                  KardexState.rejected =>
                                    'Rechazado por el servidor: '
                                        '${r.message ?? 'sin motivo'} '
                                        '(no cambió el stock)',
                                  KardexState.synced => null,
                                },
                              ].nonNulls.where((s) => s.isNotEmpty).join('\n'),
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${r.qtyMilli > 0 ? '+' : ''}'
                                  '${qtyText(r.qtyMilli, unit)}',
                                  style: t.titleSmall!
                                      .merge(tabular)
                                      .copyWith(
                                        color: r.state == KardexState.rejected
                                            ? EsquinitaColors.red
                                            : null,
                                        decoration:
                                            r.state == KardexState.rejected
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                ),
                                if (r.balanceMilli case final b?)
                                  Text(
                                    'Saldo ${qtyText(b, unit)}',
                                    style: t.bodySmall!.merge(tabular),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
          AsyncError(:final error) => Center(child: Text('$error')),
          _ => const Center(child: CircularProgressIndicator()),
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}
