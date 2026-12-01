import 'package:esquinita_core/esquinita_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../data/local/catalog_store.dart';
import '../../auth/application/auth_providers.dart';
import '../../inventory/widgets/stock_dialogs.dart';
import 'product_editing.dart';

/// `24 und`, `1.500 kg`.
String qtyText(int milli, String unitCode) => '${Quantity(milli)} $unitCode';

/// The product sheet (both shells): data, presentations with their codes
/// and prices, and stock by lot. Costs only with `catalog.view_cost`; the
/// online edits only with `catalog.edit` ([canEdit]).
class ProductSheet extends ConsumerWidget {
  const ProductSheet({
    super.key,
    required this.detail,
    required this.canViewCost,
    this.canEdit = false,
    this.footer = const [],
  });

  final ProductDetail detail;
  final bool canViewCost;
  final bool canEdit;

  /// Buttons fixed under the sheet ("Escanear otro").
  final List<Widget> footer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final p = detail.product;
    final unit = detail.unit.code;
    // A product registered here edits once the server has it (pulled).
    final editable = canEdit && synced(p.version);
    Future<void> open(Widget dialog) =>
        showDialog<void>(context: context, builder: (_) => dialog);
    final session = ref.watch(currentSessionProvider);
    bool can(String permission) => session?.can(permission) ?? false;
    Widget action(String key, IconData icon, String label, Widget dialog) =>
        OutlinedButton.icon(
          key: Key(key),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: () => open(dialog),
          icon: Icon(icon),
          label: Text(label),
        );
    // Task 6: entries without PIN (Trabajo registers goods, 2026-12-01);
    // taking stock out asks for an Administrador's PIN without
    // inventory.adjust.
    final inventory = [
      if (can(Permissions.inventoryAdjust) || can(Permissions.purchasesReceive))
        action(
          'stock-entry',
          Icons.add_box_outlined,
          p.tracksLots ? 'Agregar lote nuevo' : 'Ingreso',
          StockEntryDialog(detail: detail, canViewCost: canViewCost),
        ),
      if (can(Permissions.inventoryView)) ...[
        action(
          'stock-adjust',
          Icons.tune,
          'Ajustar / Merma',
          StockAdjustDialog(detail: detail),
        ),
        action(
          'kardex',
          Icons.receipt_long_outlined,
          'Kardex',
          KardexDialog(detail: detail),
        ),
      ],
    ];
    final sheet = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(p.name, style: t.titleLarge),
        Text(
          [
            p.internalCode,
            ?detail.categoryName,
            ?detail.brandName,
            if (!p.active) 'Desactivado',
          ].join(' · '),
          style: t.bodyMedium!.merge(tabular),
        ),
        if (detail.rejectedMessage case final why?)
          _Banner(
            key: const Key('product-rejected'),
            color: EsquinitaColors.red,
            icon: Icons.error_outline,
            text:
                'El servidor rechazó este producto: $why. '
                'Solo está en este equipo.',
          ),
        if (canEdit) ...[
          const SizedBox(height: 8),
          if (editable)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('edit-product'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                  onPressed: () => open(EditProductDialog(detail: detail)),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Editar datos'),
                ),
                OutlinedButton.icon(
                  key: const Key('add-presentation'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                  onPressed: () => open(
                    PresentationDialog(
                      detail: detail,
                      canViewCost: canViewCost,
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Presentación'),
                ),
                OutlinedButton.icon(
                  key: const Key('price-history'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                  onPressed: () => open(PriceHistoryDialog(productId: p.id)),
                  icon: const Icon(Icons.history),
                  label: const Text('Historial de precios'),
                ),
              ],
            )
          else
            Text(
              'Este producto aún no llega al servidor: sincroniza para '
              'poder editarlo.',
              key: const Key('edit-not-synced'),
              style: t.bodySmall,
            ),
        ],
        const SizedBox(height: 12),
        Text(
          '${detail.localStock ? 'Stock local' : 'Stock'}: '
          '${qtyText(detail.stockMilli, unit)}',
          style: t.titleMedium!.merge(tabular),
        ),
        if (detail.localStock)
          Text(
            'Incluye operaciones de este equipo que el servidor aún no '
            'confirma en su stock.',
            style: t.bodySmall,
          ),
        if (p.tracksLots || detail.stock.any((s) => s.lot != null))
          for (final s in detail.stock)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.layers_outlined),
              title: Text(s.lot?.lotCode ?? 'Sin lote'),
              subtitle: Text(switch (s.lot) {
                null => 'Vendido antes de registrar un lote',
                final l =>
                  l.expiresOn == null
                      ? 'No vence'
                      : 'Vence ${_date(l.expiresOn!)}',
              }),
              trailing: Text(qtyText(s.qtyMilli, unit), style: tabular),
            ),
        Text(
          'Stock mínimo: ${qtyText(p.minStockMilli, unit)}',
          style: t.bodyMedium!.merge(tabular),
        ),
        if (inventory.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: inventory),
        ],
        const Divider(height: 24),
        Text('Presentaciones', style: t.titleMedium),
        for (final (:presentation, :barcodes) in detail.presentations)
          ListTile(
            key: Key('presentation-${presentation.id}'),
            contentPadding: EdgeInsets.zero,
            enabled: presentation.active,
            title: Text(
              presentation.name + (presentation.active ? '' : ' (desactivada)'),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    if (presentation.isBase)
                      'Unidad base ($unit)'
                    else
                      'Contiene ${qtyText(presentation.factorMilli, unit)}',
                    if (presentation.wholesalePriceCents case final w?)
                      'Mayorista ${Money(w)}'
                          '${presentation.wholesaleMinMilli == null ? '' : ' desde ${Quantity(presentation.wholesaleMinMilli!)}'}',
                    if (!editable)
                      for (final b in barcodes) b.code,
                  ].join('\n'),
                  style: tabular,
                ),
                if (editable)
                  Wrap(
                    spacing: 4,
                    children: [
                      for (final b in barcodes)
                        InputChip(
                          key: Key('code-${b.code}'),
                          label: Text(b.code, style: tabular),
                          deleteButtonTooltipMessage: 'Quitar código',
                          onDeleted: () => removeBarcode(context, ref, b.code),
                        ),
                      ActionChip(
                        key: Key('add-code-${presentation.id}'),
                        avatar: const Icon(Icons.add, size: 18),
                        label: const Text('Código'),
                        onPressed: () =>
                            open(AddBarcodeDialog(presentation: presentation)),
                      ),
                    ],
                  ),
              ],
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  Money(presentation.retailPriceCents).format(),
                  style: t.titleMedium!.merge(tabular),
                ),
                if (editable)
                  IconButton(
                    key: Key('edit-presentation-${presentation.id}'),
                    tooltip: 'Editar precio y nombre',
                    onPressed: synced(presentation.version)
                        ? () => open(
                            PresentationDialog(
                              detail: detail,
                              presentation: presentation,
                              canViewCost: canViewCost,
                            ),
                          )
                        : null,
                    icon: const Icon(Icons.edit_outlined),
                  ),
              ],
            ),
          ),
        if (canViewCost && detail.cost != null) ...[
          const Divider(height: 24),
          Text(
            'Costo promedio: ${Money(detail.cost!.avgCostCents)} por $unit · '
            'último: ${Money(detail.cost!.lastCostCents)}',
            key: const Key('product-cost'),
            style: t.bodyMedium!.merge(tabular),
          ),
        ],
      ],
    );
    if (footer.isEmpty) return sheet;
    return Column(
      children: [
        Expanded(child: sheet),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(children: footer),
        ),
      ],
    );
  }
}

/// `2027-03-15` → `15/03/2027`.
String _date(String iso) {
  final [y, m, d] = iso.split('-');
  return '$d/$m/$y';
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.color,
    required this.icon,
    required this.text,
  });

  final Color color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color),
    ),
    child: Row(
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
