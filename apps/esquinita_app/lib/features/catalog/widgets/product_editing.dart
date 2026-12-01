import 'package:esquinita_core/esquinita_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme.dart';
import '../../../data/local/catalog_store.dart';
import '../../../data/local/database.dart';
import '../application/catalog_client.dart';
import '../application/catalog_providers.dart';
import '../application/product_draft.dart';
import 'product_sheet.dart';

// The Administrador's online edits (task 5), as dialogs over the product
// sheet in both shells. Every save goes to the server; offline it says so.

/// `1250` → `12.50`, for a price field.
String centsText(int? cents) => cents == null
    ? ''
    : '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

/// A row synced from the server; 0 until the first pull after a
/// registration made on this device.
bool synced(int version) => version > 0;

/// The dialog frame of every edit: [fields], the error of the last save and
/// "Guardar" (disabled while saving).
class _EditDialog extends StatelessWidget {
  const _EditDialog({
    required this.title,
    required this.fields,
    required this.onSave,
    required this.busy,
    this.error,
    this.saveLabel = 'Guardar',
  });

  final String title;
  final List<Widget> fields;
  final VoidCallback onSave;
  final bool busy;
  final String? error;
  final String saveLabel;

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
                key: const Key('edit-error'),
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
        key: const Key('edit-save'),
        onPressed: busy ? null : onSave,
        child: Text(saveLabel),
      ),
    ],
  );
}

/// Saving state shared by the edit dialogs.
mixin _Saving<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  String? error;

  /// Sends the edit; closes the dialog (true) when the server applied it.
  Future<void> save(CatalogEdit Function(String requestId) build) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref.read(catalogClientProvider).edit(build);
      if (mounted) Navigator.pop(context, true);
    } on CatalogFailure catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
    }
  }

  void refuse(String message) => setState(() => error = message);
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String ok,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Volver'),
          ),
          FilledButton(
            key: const Key('confirm-ok'),
            onPressed: () => Navigator.pop(d, true),
            child: Text(ok),
          ),
        ],
      ),
    ) ??
    false;

InputDecoration _field(String label, {String? helper, String? prefix}) =>
    InputDecoration(
      labelText: label,
      helperText: helper,
      prefixText: prefix,
      border: const OutlineInputBorder(),
    );

// --- product data ------------------------------------------------------------

/// Name, description, category, brand, minimum and active. The internal
/// code, the base unit and lot tracking stay (user, 2026-12-01).
class EditProductDialog extends ConsumerStatefulWidget {
  const EditProductDialog({super.key, required this.detail});

  final ProductDetail detail;

  @override
  ConsumerState<EditProductDialog> createState() => _EditProductDialogState();
}

class _EditProductDialogState extends ConsumerState<EditProductDialog>
    with _Saving {
  late final ReplicaProduct p = widget.detail.product;
  late final _name = TextEditingController(text: p.name);
  late final _description = TextEditingController(text: p.description ?? '');
  late final _min = TextEditingController(
    text: Quantity(p.minStockMilli).toString(),
  );
  late String _category = p.categoryId;
  late String? _brand = p.brandId;
  late bool _active = p.active;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _min.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final min = parseMilli(_min.text);
    if (min == null) return refuse('Revisa el stock mínimo.');
    final stock = widget.detail.stockMilli;
    if (p.active && !_active && stock != 0) {
      final ok = await _confirm(
        context,
        title: '¿Desactivar con stock?',
        text:
            'Tiene ${qtyText(stock, widget.detail.unit.code)} de '
            '${widget.detail.localStock ? 'stock local' : 'stock'}. Sigue en '
            'el inventario con su historial, pero ya no se podrá vender ni '
            'aparecerá al escanear para vender.',
        ok: 'Desactivar',
      );
      if (!ok) return;
    }
    await save(
      (id) => UpdateProduct(
        requestId: id,
        productId: p.id,
        version: p.version,
        name: _name.text,
        description: _description.text,
        categoryId: _category,
        brandId: _brand,
        minStockMilli: min,
        active: _active,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final names = ref.watch(catalogNamesProvider).value;
    final unit = widget.detail.unit.code;
    return _EditDialog(
      title: 'Editar producto',
      busy: busy,
      error: error,
      onSave: _save,
      fields: [
        Text(
          '${p.internalCode} · unidad $unit'
          '${p.tracksLots ? ' · controla lotes' : ''} '
          '(no se cambian)',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        TextField(
          key: const Key('edit-name'),
          controller: _name,
          decoration: _field('Nombre'),
        ),
        TextField(
          controller: _description,
          decoration: _field('Descripción (opcional)'),
        ),
        DropdownButtonFormField<String>(
          initialValue: _category,
          decoration: _field('Categoría'),
          items: [
            for (final c in names?.categories ?? const <ReplicaCategory>[])
              if (c.active || c.id == p.categoryId)
                DropdownMenuItem(value: c.id, child: Text(c.name)),
          ],
          onChanged: (v) => setState(() => _category = v ?? _category),
        ),
        DropdownButtonFormField<String?>(
          initialValue: _brand,
          decoration: _field('Marca'),
          items: [
            const DropdownMenuItem(child: Text('Sin marca')),
            for (final b in names?.brands ?? const <ReplicaBrand>[])
              if (b.active || b.id == p.brandId)
                DropdownMenuItem(value: b.id, child: Text(b.name)),
          ],
          onChanged: (v) => setState(() => _brand = v),
        ),
        TextField(
          controller: _min,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: _field('Stock mínimo', helper: 'En $unit'),
        ),
        SwitchListTile(
          key: const Key('edit-active'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Activo'),
          subtitle: const Text('Desactivado no se vende; nada se borra.'),
          value: _active,
          onChanged: (v) => setState(() => _active = v),
        ),
      ],
    );
  }
}

// --- presentations and prices -----------------------------------------------

/// Edits [presentation] (name, prices, active) or, when null, adds one with
/// its factor and an optional code. A price under the average cost asks
/// first; the reason is optional (user, 2026-12-01).
class PresentationDialog extends ConsumerStatefulWidget {
  const PresentationDialog({
    super.key,
    required this.detail,
    this.presentation,
    required this.canViewCost,
  });

  final ProductDetail detail;
  final ReplicaPresentation? presentation;
  final bool canViewCost;

  @override
  ConsumerState<PresentationDialog> createState() => _PresentationDialogState();
}

class _PresentationDialogState extends ConsumerState<PresentationDialog>
    with _Saving {
  late final ReplicaPresentation? x = widget.presentation;
  late final _name = TextEditingController(text: x?.name ?? '');
  late final _factor = TextEditingController();
  late final _retail = TextEditingController(
    text: centsText(x?.retailPriceCents),
  );
  late final _wholesale = TextEditingController(
    text: centsText(x?.wholesalePriceCents),
  );
  late final _wholesaleMin = TextEditingController(
    text: x?.wholesaleMinMilli == null
        ? ''
        : Quantity(x!.wholesaleMinMilli!).toString(),
  );
  late final _reason = TextEditingController();
  late final _code = TextEditingController();
  late bool _active = x?.active ?? true;

  @override
  void dispose() {
    for (final c in [
      _name,
      _factor,
      _retail,
      _wholesale,
      _wholesaleMin,
      _reason,
      _code,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Whether a price is under the average cost of [factorMilli] base units,
  /// and what that cost is.
  int? _costOver(int factorMilli, List<int?> prices) {
    final avg = widget.detail.cost?.avgCostCents ?? 0;
    if (!widget.canViewCost || avg <= 0) return null;
    final cost = (avg * factorMilli / 1000).round();
    return prices.any((p) => p != null && p < cost) ? cost : null;
  }

  Future<void> _save() async {
    final retail = parseCents(_retail.text);
    final wholesale = _wholesale.text.trim().isEmpty
        ? null
        : parseCents(_wholesale.text);
    final wholesaleMin = _wholesaleMin.text.trim().isEmpty
        ? null
        : parseMilli(_wholesaleMin.text);
    if (retail == null) return refuse('Escribe el precio.');
    if (_wholesale.text.trim().isNotEmpty && wholesale == null) {
      return refuse('Revisa el precio mayorista.');
    }
    if (_wholesaleMin.text.trim().isNotEmpty &&
        (wholesaleMin == null || wholesaleMin == 0)) {
      return refuse('Revisa la cantidad mínima mayorista.');
    }
    final factor = x?.factorMilli ?? parseMilli(_factor.text);
    if (factor == null || factor == 0) {
      return refuse('Escribe cuántas ${widget.detail.unit.code} trae.');
    }
    final code = _code.text.trim();
    final check = code.isEmpty ? null : checkBarcode(code);
    if (check?.error case final e?) return refuse('$code: $e');

    final changedPrice =
        x == null ||
        x!.retailPriceCents != retail ||
        x!.wholesalePriceCents != wholesale;
    if (changedPrice) {
      if (_costOver(factor, [retail, wholesale]) case final cost?) {
        if (!mounted) return;
        final ok = await _confirm(
          context,
          title: 'Precio bajo el costo',
          text:
              'El costo promedio de esta presentación es '
              '${Money(cost).format()}. ¿Guardar el precio igual?',
          ok: 'Guardar igual',
        );
        if (!ok) return;
      }
    }
    final current = x;
    await save(
      (id) => current == null
          ? AddPresentation(
              requestId: id,
              productId: widget.detail.product.id,
              presentation: NewPresentation(
                id: _newId,
                name: _name.text.trim(),
                factorMilli: factor,
                isBase: false,
                retailPriceCents: retail,
                wholesalePriceCents: wholesale,
                wholesaleMinMilli: wholesaleMin,
                barcodes: [
                  if (check?.format case final f?)
                    NewBarcode(code: code, format: f),
                ],
              ),
            )
          : UpdatePresentation(
              requestId: id,
              presentationId: current.id,
              version: current.version,
              name: _name.text,
              active: _active,
              retailPriceCents: retail,
              wholesalePriceCents: wholesale,
              wholesaleMinMilli: wholesaleMin,
              reason: _reason.text,
            ),
    );
  }

  /// One id per dialog: a retry of the same new presentation keeps it.
  late final _newId = uuidV7();

  @override
  Widget build(BuildContext context) {
    final unit = widget.detail.unit.code;
    final base = x?.isBase ?? false;
    return _EditDialog(
      title: x == null ? 'Agregar presentación' : 'Editar «${x!.name}»',
      busy: busy,
      error: error,
      onSave: _save,
      fields: [
        TextField(
          key: const Key('edit-presentation-name'),
          controller: _name,
          decoration: _field('Nombre', helper: 'Caja x12, Bolsa 500 g…'),
        ),
        if (x == null)
          TextField(
            key: const Key('edit-factor'),
            controller: _factor,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: _field(
              'Cuántas $unit trae',
              helper: 'No se cambia después',
            ),
          )
        else
          Text(
            base
                ? 'Unidad base ($unit)'
                : 'Contiene ${qtyText(x!.factorMilli, unit)} (no se cambia: '
                      'si está mal, desactívala y agrega otra)',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        TextField(
          key: const Key('edit-retail'),
          controller: _retail,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: _field('Precio', prefix: 'S/ '),
        ),
        TextField(
          key: const Key('edit-wholesale'),
          controller: _wholesale,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: _field('Precio mayorista (opcional)', prefix: 'S/ '),
        ),
        TextField(
          controller: _wholesaleMin,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: _field('Mayorista desde (opcional)', helper: 'Cantidad'),
        ),
        if (x == null)
          TextField(
            controller: _code,
            decoration: _field(
              'Código de barras (opcional)',
              helper: 'Escanea con el lector o escríbelo',
            ),
          )
        else ...[
          TextField(
            key: const Key('edit-reason'),
            controller: _reason,
            maxLength: 200,
            decoration: _field('Motivo del cambio de precio (opcional)'),
          ),
          if (!base)
            SwitchListTile(
              key: const Key('edit-presentation-active'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Activa'),
              subtitle: const Text('Desactivada no se vende ni se escanea.'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
        ],
      ],
    );
  }
}

// --- barcodes ----------------------------------------------------------------

/// A code for [presentation]: the USB reader or the keyboard. One removed
/// from another product moves here; one in use is refused with its product.
class AddBarcodeDialog extends ConsumerStatefulWidget {
  const AddBarcodeDialog({super.key, required this.presentation});

  final ReplicaPresentation presentation;

  @override
  ConsumerState<AddBarcodeDialog> createState() => _AddBarcodeDialogState();
}

class _AddBarcodeDialogState extends ConsumerState<AddBarcodeDialog>
    with _Saving {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final code = _code.text.trim();
    final check = checkBarcode(code);
    if (check.error case final e?) return refuse('$code: $e');
    await save(
      (id) => AddBarcode(
        requestId: id,
        presentationId: widget.presentation.id,
        barcode: NewBarcode(code: code, format: check.format!),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _EditDialog(
    title: 'Código para «${widget.presentation.name}»',
    busy: busy,
    error: error,
    onSave: _save,
    saveLabel: 'Agregar',
    fields: [
      TextField(
        key: const Key('edit-code'),
        controller: _code,
        autofocus: true,
        decoration: _field(
          'Código de barras',
          helper: 'Escanea con el lector o escríbelo',
        ),
        onSubmitted: (_) => _save(),
      ),
    ],
  );
}

/// Asks, then removes [code] (deactivated, never deleted); a refusal shows
/// why.
Future<void> removeBarcode(
  BuildContext context,
  WidgetRef ref,
  String code,
) async {
  final ok = await _confirm(
    context,
    title: '¿Quitar el código $code?',
    text:
        'Ya no se encontrará este producto con ese código. Queda libre para '
        'asignarlo a otro producto.',
    ok: 'Quitar',
  );
  if (!ok) return;
  try {
    await ref
        .read(catalogClientProvider)
        .edit((id) => RemoveBarcode(requestId: id, code: code));
  } on CatalogFailure catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

// --- price history -----------------------------------------------------------

/// The price changes of the product, newest first (from the server).
class PriceHistoryDialog extends ConsumerWidget {
  const PriceHistoryDialog({super.key, required this.productId});

  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(priceHistoryProvider(productId));
    String price(int? retail, int? wholesale) => [
      if (retail != null) Money(retail).format(),
      if (wholesale != null) 'may. ${Money(wholesale).format()}',
    ].join(' · ');
    return AlertDialog(
      title: const Text('Historial de precios'),
      content: SizedBox(
        width: 480,
        height: 360,
        child: switch (history) {
          AsyncData(value: []) => const Center(
            child: Text('Sin cambios de precio.'),
          ),
          AsyncData(:final value) => ListView(
            children: [
              for (final c in value)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${c.presentation}: '
                    '${price(c.oldRetailCents, c.oldWholesaleCents)} → '
                    '${price(c.newRetailCents, c.newWholesaleCents)}',
                    style: tabular,
                  ),
                  subtitle: Text(
                    [limaDateTime(c.at), c.user, ?c.reason].join(' · '),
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

/// `15/03/2027 14:05` in America/Lima (UTC−5, no daylight saving).
String limaDateTime(DateTime utc) {
  final t = utc.toUtc().subtract(const Duration(hours: 5));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}';
}

// --- categories and brands ---------------------------------------------------

/// Categories and brands: create, rename, deactivate or reactivate
/// (nothing is deleted).
class CatalogNamesDialog extends ConsumerWidget {
  const CatalogNamesDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = ref.watch(catalogNamesProvider).value;
    Widget section(
      String title, {
      required bool brand,
      required List<({String id, String name, bool active, int version})> rows,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              key: Key(brand ? 'add-brand' : 'add-category'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => _NameDialog(brand: brand),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Nueva'),
            ),
          ],
        ),
        for (final r in rows)
          ListTile(
            contentPadding: EdgeInsets.zero,
            minTileHeight: 48,
            title: Text(r.name + (r.active ? '' : ' (desactivada)')),
            trailing: const Icon(Icons.edit_outlined),
            onTap: synced(r.version)
                ? () => showDialog<void>(
                    context: context,
                    builder: (_) => _NameDialog(brand: brand, row: r),
                  )
                : null,
          ),
        const Divider(height: 24),
      ],
    );
    return AlertDialog(
      title: const Text('Categorías y marcas'),
      content: SizedBox(
        width: 480,
        height: 480,
        child: names == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                children: [
                  section(
                    'Categorías',
                    brand: false,
                    rows: [
                      for (final c in names.categories)
                        (
                          id: c.id,
                          name: c.name,
                          active: c.active,
                          version: c.version,
                        ),
                    ],
                  ),
                  section(
                    'Marcas',
                    brand: true,
                    rows: [
                      for (final b in names.brands)
                        (
                          id: b.id,
                          name: b.name,
                          active: b.active,
                          version: b.version,
                        ),
                    ],
                  ),
                ],
              ),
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

class _NameDialog extends ConsumerStatefulWidget {
  const _NameDialog({required this.brand, this.row});

  final bool brand;
  final ({String id, String name, bool active, int version})? row;

  @override
  ConsumerState<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends ConsumerState<_NameDialog> with _Saving {
  late final _name = TextEditingController(text: widget.row?.name ?? '');
  late bool _active = widget.row?.active ?? true;
  late final _id = widget.row?.id ?? uuidV7();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final what = widget.brand ? 'marca' : 'categoría';
    return _EditDialog(
      title: widget.row == null ? 'Nueva $what' : 'Editar $what',
      busy: busy,
      error: error,
      onSave: () => save(
        (id) => SaveCatalogName(
          requestId: id,
          brand: widget.brand,
          id: _id,
          version: widget.row?.version,
          name: _name.text,
          active: _active,
        ),
      ),
      fields: [
        TextField(
          key: const Key('edit-catalog-name'),
          controller: _name,
          autofocus: true,
          decoration: _field('Nombre'),
        ),
        if (widget.row != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Activa'),
            subtitle: Text(
              'Desactivada no se ofrece en productos nuevos; los que ya la '
              'tienen la conservan.',
            ),
            value: _active,
            onChanged: (v) => setState(() => _active = v),
          ),
      ],
    );
  }
}
