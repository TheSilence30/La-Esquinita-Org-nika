import 'dart:async';

import 'package:esquinita_core/esquinita_core.dart' hide LotStock;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/lima_time.dart';
import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../data/local/catalog_store.dart';
import '../../../data/local/count_store.dart';
import '../../../data/local/database.dart';
import '../../../devices/feedback/scan_feedback.dart';
import '../../../devices/scanner/camera_scan_view.dart';
import '../../auth/application/auth_providers.dart';
import '../../auth/widgets/authorize_dialog.dart';
import '../../catalog/application/catalog_providers.dart';
import '../../catalog/application/product_draft.dart';
import '../../catalog/widgets/product_sheet.dart';
import '../application/inventory_providers.dart';
import 'stock_dialogs.dart';

// Task 7: Más → Conteo físico (tablet) / Conteo físico (PC). Trabajo counts
// (inventory.count); the differences are applied by an Administrador, from
// their session or with their PIN. Blind: the expected stock is shown only
// when closing (user, 2026-12-01).

String _scopeLabel(
  CountDraft c,
  List<ReplicaCategory> categories,
) => switch (c.scope) {
  'all' => 'todo el local',
  'category' =>
    'la categoría ${categories.where((x) => x.id == c.categoryId).firstOrNull?.name ?? ''}',
  _ => 'lista libre',
};

class CountPage extends ConsumerWidget {
  const CountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(currentSessionProvider);
    if (!(session?.can(Permissions.inventoryCount) ?? false)) {
      return const Center(child: Text('Tu usuario no hace conteos.'));
    }
    return switch (ref.watch(openCountProvider)) {
      AsyncData(value: (draft: final d?)) => _Counting(count: d),
      AsyncData() => const _StartCount(),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

// --- start -------------------------------------------------------------------

class _StartCount extends ConsumerStatefulWidget {
  const _StartCount();

  @override
  ConsumerState<_StartCount> createState() => _StartCountState();
}

class _StartCountState extends ConsumerState<_StartCount> {
  CountScope _scope = CountScope.all;
  String? _category;

  Future<void> _start() async {
    final session = ref.read(currentSessionProvider);
    if (session == null) return;
    try {
      await ref
          .read(countStoreProvider)
          .start(
            scope: _scope,
            categoryId: _scope == CountScope.category ? _category : null,
            userId: session.userId,
          );
    } on CatalogException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories =
        ref.watch(catalogOptionsProvider).value?.categories ?? const [];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Nuevo conteo físico',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Escanea cada producto y escribe cuántos hay. El stock del '
              'sistema no se muestra mientras cuentas.',
            ),
            const SizedBox(height: 8),
            RadioGroup<CountScope>(
              groupValue: _scope,
              onChanged: (v) => setState(() => _scope = v ?? _scope),
              child: const Column(
                children: [
                  RadioListTile(
                    key: Key('scope-all'),
                    value: CountScope.all,
                    title: Text('Todo el local'),
                  ),
                  RadioListTile(
                    key: Key('scope-category'),
                    value: CountScope.category,
                    title: Text('Una categoría'),
                  ),
                  RadioListTile(
                    key: Key('scope-list'),
                    value: CountScope.list,
                    title: Text('Lista libre'),
                    subtitle: Text('Solo lo que escanees'),
                  ),
                ],
              ),
            ),
            if (_scope == CountScope.category)
              DropdownButtonFormField<String>(
                key: const Key('scope-category-pick'),
                initialValue: _category,
                decoration: const InputDecoration(
                  labelText: 'Categoría',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final c in categories)
                    DropdownMenuItem(value: c.id, child: Text(c.name)),
                ],
                onChanged: (v) => setState(() => _category = v),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('count-start'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _scope == CountScope.category && _category == null
                  ? null
                  : _start,
              icon: const Icon(Icons.playlist_add_check),
              label: const Text('Empezar conteo'),
            ),
          ],
        ),
      ),
    );
  }
}

// --- counting ----------------------------------------------------------------

class _Counting extends ConsumerStatefulWidget {
  const _Counting({required this.count});

  final CountDraft count;

  @override
  ConsumerState<_Counting> createState() => _CountingState();
}

class _CountingState extends ConsumerState<_Counting> {
  final _code = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _scanWithCamera() async {
    final code = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) {
        final filter = ScanFilter();
        return AspectRatio(
          aspectRatio: 4 / 3,
          child: CameraScanView(
            overlay: const ScanFrame(),
            onCodes: (codes, elapsed, _) {
              for (final c in codes) {
                if (filter.offer(c, elapsed).isAccepted) {
                  unawaited(ScanFeedback.success());
                  Navigator.pop(sheet, c);
                  return;
                }
              }
            },
          ),
        );
      },
    );
    if (code != null) await _find(code);
  }

  /// A barcode opens its product (in the presentation of the code); else a
  /// name or internal code search.
  Future<void> _find(String text) async {
    final q = text.trim();
    if (q.isEmpty) return;
    _code.clear();
    final catalog = ref.read(catalogStoreProvider);
    String? productId;
    String? presentationId;
    if (await catalog.findBarcode(q) case final hit?) {
      productId = hit.productId;
      presentationId = hit.presentationId;
    } else {
      final found = await catalog.watchProducts(q, limit: 20).first;
      if (!mounted) return;
      if (found.length == 1) {
        productId = found.single.product.id;
      } else if (found.isNotEmpty) {
        productId = await showDialog<String>(
          context: context,
          builder: (d) => SimpleDialog(
            title: const Text('¿Cuál producto?'),
            children: [
              for (final f in found)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(d, f.product.id),
                  child: Text(f.product.name),
                ),
            ],
          ),
        );
      }
    }
    if (!mounted) return;
    if (productId == null) {
      unawaited(ScanFeedback.error());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('«$q» no es de ningún producto registrado.')),
      );
      return;
    }
    await _open(productId, presentationId: presentationId);
    _focus.requestFocus(); // ready for the next read of the USB reader
  }

  Future<void> _open(String productId, {String? presentationId}) async {
    final detail = await ref
        .read(catalogStoreProvider)
        .watchProduct(productId)
        .first;
    if (detail == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => CountEntryDialog(
        count: widget.count,
        detail: detail,
        presentationId: presentationId,
      ),
    );
  }

  Future<void> _zero(MissingProduct m) async {
    final session = ref.read(currentSessionProvider);
    final detail = await ref
        .read(catalogStoreProvider)
        .watchProduct(m.productId)
        .first;
    if (session == null || detail == null) return;
    // «No hay (0)»: every lot it has here (or the product, without lots).
    final lots = detail.product.tracksLots && detail.stock.isNotEmpty
        ? [for (final s in detail.stock) s.lot?.id]
        : <String?>[null];
    for (final lot in lots) {
      await ref
          .read(countStoreProvider)
          .record(
            widget.count,
            productId: m.productId,
            lotId: lot,
            qtyMilli: 0,
            userId: session.userId,
            mode: CountMode.replace,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.count;
    final counted = ref.watch(countedLinesProvider(c.id)).value ?? const [];
    final missing =
        ref.watch(missingProductsProvider(c.id, c.scope, c.categoryId)).value ??
        const [];
    final categories =
        ref.watch(catalogOptionsProvider).value?.categories ?? const [];
    final days = DateTime.now().difference(c.openedAt).inDays;
    final t = Theme.of(context).textTheme;
    final isList = c.scope == CountScope.list.name;
    return DefaultTabController(
      length: isList ? 1 : 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Conteo de ${_scopeLabel(c, categories)} · abierto '
                    '${limaDateTime(c.openedAt)}'
                    '${days > 0 ? ' ($days ${days == 1 ? 'día' : 'días'})' : ''}',
                    style: t.titleSmall,
                  ),
                ),
                FilledButton.icon(
                  key: const Key('count-review'),
                  onPressed: counted.isEmpty
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          builder: (_) => CountCloseDialog(count: c),
                        ),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Revisar y aplicar'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('count-code'),
                    controller: _code,
                    focusNode: _focus,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Escanea o escribe el código o el nombre',
                      prefixIcon: Icon(Icons.qr_code_scanner),
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: _find,
                  ),
                ),
                if (isCameraScanSupported)
                  IconButton(
                    tooltip: 'Escanear con la cámara',
                    iconSize: 32,
                    onPressed: _scanWithCamera,
                    icon: const Icon(Icons.photo_camera_outlined),
                  ),
              ],
            ),
          ),
          TabBar(
            tabs: [
              Tab(text: 'Contado (${counted.length})'),
              if (!isList) Tab(text: 'Falta contar (${missing.length})'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                ListView.separated(
                  itemCount: counted.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final l = counted[i];
                    return ListTile(
                      minTileHeight: 56,
                      title: Text(l.name),
                      subtitle: Text(
                        [
                          if (l.lotCode case final lot?) 'Lote $lot',
                          if (l.lotId == null && l.lotCode == null) ?null,
                          '${limaDateTime(l.countedAt)} · ${l.countedBy}',
                        ].join(' · '),
                      ),
                      trailing: Text(
                        qtyText(l.countedMilli, l.unitCode),
                        style: t.titleMedium!.merge(tabular),
                      ),
                      onTap: () => _open(l.productId),
                    );
                  },
                ),
                if (!isList)
                  ListView.separated(
                    itemCount: missing.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final m = missing[i];
                      return ListTile(
                        minTileHeight: 56,
                        title: Text(m.name),
                        onTap: () => _open(m.productId),
                        trailing: OutlinedButton(
                          key: Key('zero-${m.productId}'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                          onPressed: () => _zero(m),
                          child: const Text('No hay (0)'),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// --- one product -------------------------------------------------------------

/// Counts one product: the presentation (that of the scanned code), the
/// lot if it tracks them (or one found on the shelf) and how many. Counted
/// before: «Sumar» (another shelf) or «Reemplazar» (a recount); «Sumar»
/// only if its stock did not move since (user, 2026-12-01). Never shows the
/// expected stock.
class CountEntryDialog extends ConsumerStatefulWidget {
  const CountEntryDialog({
    super.key,
    required this.count,
    required this.detail,
    this.presentationId,
  });

  final CountDraft count;
  final ProductDetail detail;
  final String? presentationId;

  @override
  ConsumerState<CountEntryDialog> createState() => _CountEntryDialogState();
}

/// Lot choice: an existing one ([LotStock.lot] null: without lot) or one
/// found on the shelf.
const _otherLot = -1;

class _CountEntryDialogState extends ConsumerState<CountEntryDialog> {
  late ReplicaPresentation _presentation =
      widget.detail.presentations
          .where((x) => x.presentation.id == widget.presentationId)
          .firstOrNull
          ?.presentation ??
      widget.detail.presentations
          .firstWhere((x) => x.presentation.isBase)
          .presentation;
  late int? _lotIndex = _lots.isEmpty ? null : 0;
  final _qty = TextEditingController();
  final _lotCode = TextEditingController();
  final _expiry = TextEditingController();
  bool _noExpiry = false;
  CountMode _mode = CountMode.add;
  CountDraftLine? _existing;
  bool _canAdd = true;
  String? _error;
  final _newLotId = uuidV7();

  List<LotStock> get _lots =>
      widget.detail.product.tracksLots ? widget.detail.stock : const [];
  bool get _other => _lotIndex == _otherLot;
  String? get _lotId => _other
      ? _newLotId
      : (_lotIndex == null ? null : _lots[_lotIndex!].lot?.id);

  @override
  void initState() {
    super.initState();
    unawaited(_lookUp());
  }

  @override
  void dispose() {
    for (final c in [_qty, _lotCode, _expiry]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _lookUp() async {
    final store = ref.read(countStoreProvider);
    final existing = await store.line(
      widget.count.id,
      widget.detail.product.id,
      _lotId,
    );
    final canAdd = existing == null || await store.canAdd(existing);
    if (!mounted) return;
    setState(() {
      _existing = existing;
      _canAdd = canAdd;
      _mode = canAdd ? CountMode.add : CountMode.replace;
    });
  }

  Future<void> _save() async {
    final session = ref.read(currentSessionProvider);
    final qty = parseMilli(_qty.text);
    if (session == null) return;
    if (qty == null) return setState(() => _error = 'Escribe cuántos hay.');
    if (widget.detail.product.tracksLots && _lotIndex == null) {
      return setState(() => _error = 'Elige el lote o «Otro lote».');
    }
    String? code;
    String? expires;
    if (_other) {
      code = _lotCode.text.trim();
      expires = _noExpiry ? null : isoDate(_expiry.text);
      if (code.isEmpty) return setState(() => _error = 'Escribe el lote.');
      if (!_noExpiry && expires == null) {
        return setState(
          () => _error =
              'Escribe el vencimiento (dd/mm/aaaa) o marca «No vence».',
        );
      }
    }
    try {
      await ref
          .read(countStoreProvider)
          .record(
            widget.count,
            productId: widget.detail.product.id,
            lotId: _lotId,
            qtyMilli: toBaseUnits(
              Quantity(qty),
              _presentation.factorMilli,
            ).milli,
            userId: session.userId,
            mode: _mode,
            newLotCode: code,
            newLotExpiresOn: expires,
          );
      unawaited(ScanFeedback.success());
      if (mounted) Navigator.pop(context);
    } on CatalogException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final unit = widget.detail.unit.code;
    final existing = _existing;
    return AlertDialog(
      title: Text(widget.detail.product.name),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.detail.product.tracksLots) ...[
                DropdownButtonFormField<int>(
                  key: const Key('count-lot'),
                  initialValue: _lotIndex,
                  decoration: const InputDecoration(
                    labelText: 'Lote',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final (i, s) in _lots.indexed)
                      DropdownMenuItem(
                        value: i,
                        child: Text(
                          s.lot == null
                              ? 'Sin lote'
                              : '${s.lot!.lotCode}'
                                    '${s.lot!.expiresOn == null ? '' : ' · vence ${shortDate(s.lot!.expiresOn!)}'}',
                        ),
                      ),
                    const DropdownMenuItem(
                      value: _otherLot,
                      child: Text('Otro lote (no está en el sistema)'),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _lotIndex = v);
                    unawaited(_lookUp());
                  },
                ),
                const SizedBox(height: 12),
                if (_other) ...[
                  TextField(
                    key: const Key('count-lot-code'),
                    controller: _lotCode,
                    decoration: const InputDecoration(
                      labelText: 'Lote',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _expiry,
                    enabled: !_noExpiry,
                    decoration: const InputDecoration(
                      labelText: 'Vence',
                      helperText: 'dd/mm/aaaa',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('No vence'),
                    value: _noExpiry,
                    onChanged: (v) => setState(() => _noExpiry = v ?? false),
                  ),
                ],
              ],
              DropdownButtonFormField<String>(
                initialValue: _presentation.id,
                decoration: const InputDecoration(
                  labelText: 'Presentación',
                  border: OutlineInputBorder(),
                ),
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
                                    '(${qtyText(presentation.factorMilli, unit)})',
                        ),
                      ),
                ],
                onChanged: (v) => setState(
                  () => _presentation = widget.detail.presentations
                      .firstWhere((x) => x.presentation.id == v)
                      .presentation,
                ),
              ),
              const SizedBox(height: 12),
              if (existing != null) ...[
                Text(
                  'Ya contado: ${qtyText(existing.countedMilli, unit)} '
                  '(${limaDateTime(existing.countedAt)})',
                  key: const Key('count-already'),
                ),
                const SizedBox(height: 8),
                if (_canAdd)
                  SegmentedButton<CountMode>(
                    key: const Key('count-mode'),
                    segments: const [
                      ButtonSegment(value: CountMode.add, label: Text('Sumar')),
                      ButtonSegment(
                        value: CountMode.replace,
                        label: Text('Reemplazar'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (s) => setState(() => _mode = s.single),
                  )
                else
                  const Text(
                    '${CountStore.movedSince}.',
                    key: Key('count-moved'),
                    style: TextStyle(color: EsquinitaColors.amber),
                  ),
                const SizedBox(height: 12),
              ],
              TextField(
                key: const Key('count-qty'),
                controller: _qty,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: existing == null || _mode == CountMode.replace
                      ? 'Cuántos hay'
                      : 'Cuántos más',
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _save(),
              ),
              if (_error case final e?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    e,
                    key: const Key('count-error'),
                    style: const TextStyle(color: EsquinitaColors.red),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const Key('count-save'),
          onPressed: _save,
          child: Text(
            existing != null && _mode == CountMode.replace
                ? 'Reemplazar'
                : 'Guardar',
          ),
        ),
      ],
    );
  }
}

// --- close -------------------------------------------------------------------

/// Review and apply: expected (now visible), counted, difference and, with
/// `catalog.view_cost`, its cost; warnings for this device's unsynced
/// operations, products and lots not counted, and an old count. Applying
/// needs `inventory.adjust` or an Administrador's PIN.
class CountCloseDialog extends ConsumerStatefulWidget {
  const CountCloseDialog({super.key, required this.count});

  final CountDraft count;

  @override
  ConsumerState<CountCloseDialog> createState() => _CountCloseDialogState();
}

typedef _Row = ({
  String name,
  String? lot,
  String unit,
  int expected,
  int counted,
  int avgCents,
});

class _CountCloseDialogState extends ConsumerState<CountCloseDialog> {
  late final Future<
    ({List<_Row> rows, int pending, int missing, List<String> lotsNotCounted})
  >
  _data = _load();
  bool _busy = false;
  String? _error;

  // shortcut: one product sheet read per counted product; fine for a shop's
  // counts (hundreds of lines), batch it if counts reach thousands.
  Future<
    ({List<_Row> rows, int pending, int missing, List<String> lotsNotCounted})
  >
  _load() async {
    final db = ref.read(appDatabaseProvider);
    final c = widget.count;
    final lines = await (db.select(
      db.countDraftLines,
    )..where((l) => l.countId.equals(c.id))).get();
    final catalog = ref.read(catalogStoreProvider);
    final rows = <_Row>[];
    final notCounted = <String>[];
    final seen = <String>{};
    for (final l in lines) {
      final d = (await catalog.watchProduct(l.productId).first)!;
      rows.add((
        name: d.product.name,
        lot:
            l.newLotCode ??
            d.stock
                .where((s) => s.lot?.id == l.lotId)
                .firstOrNull
                ?.lot
                ?.lotCode,
        unit: d.unit.code,
        expected: l.expectedMilli,
        counted: l.countedMilli,
        avgCents: d.cost?.avgCostCents ?? 0,
      ));
      if (d.product.tracksLots && seen.add(d.product.id)) {
        for (final s in d.stock) {
          if (s.qtyMilli != 0 &&
              !lines.any(
                (x) => x.productId == d.product.id && x.lotId == s.lot?.id,
              )) {
            notCounted.add(
              '${d.product.name} · ${s.lot?.lotCode ?? 'sin lote'}',
            );
          }
        }
      }
    }
    final missing = await ref
        .read(countStoreProvider)
        .watchMissing(c.id, scope: c.scope, categoryId: c.categoryId)
        .first;
    return (
      rows: rows..sort((a, b) => a.name.compareTo(b.name)),
      pending: await ref.read(outboxStoreProvider).pendingCount(),
      missing: missing.length,
      lotsNotCounted: notCounted,
    );
  }

  Future<void> _apply() async {
    final session = ref.read(currentSessionProvider);
    if (session == null) return;
    String? by;
    if (!session.can(Permissions.inventoryAdjust)) {
      by = await askAuthorization(
        context,
        permission: Permissions.inventoryAdjust,
        what: 'Aplicar las diferencias del conteo.',
      );
      if (by == null) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(countStoreProvider)
          .close(widget.count, userId: session.userId, authorizedBy: by);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Conteo aplicado. Se enviará al servidor.'),
        ),
      );
    } on CatalogException catch (e) {
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cost =
        ref.watch(currentSessionProvider)?.can(Permissions.catalogViewCost) ??
        false;
    final t = Theme.of(context).textTheme;
    final days = DateTime.now().difference(widget.count.openedAt).inDays;
    return AlertDialog(
      title: const Text('Revisar y aplicar el conteo'),
      content: SizedBox(
        width: 640,
        height: 520,
        child: FutureBuilder(
          future: _data,
          builder: (context, snap) {
            final d = snap.data;
            if (d == null) {
              return const Center(child: CircularProgressIndicator());
            }
            int value(_Row r) =>
                ((r.counted - r.expected) * r.avgCents / 1000).round();
            final short = d.rows
                .where((r) => r.counted < r.expected)
                .fold<int>(0, (s, r) => s + value(r));
            final over = d.rows
                .where((r) => r.counted > r.expected)
                .fold<int>(0, (s, r) => s + value(r));
            Widget warn(String key, String text) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                text,
                key: Key(key),
                style: const TextStyle(color: EsquinitaColors.amber),
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (d.pending > 0)
                  warn(
                    'warn-pending',
                    'Este equipo tiene ${d.pending} operaciones sin '
                        'sincronizar: el esperado puede no incluir lo de otros '
                        'equipos. Sincroniza antes de aplicar si puedes.',
                  ),
                if (d.missing > 0)
                  warn(
                    'warn-missing',
                    '${d.missing} productos sin contar: no cambian.',
                  ),
                if (d.lotsNotCounted.isNotEmpty)
                  warn(
                    'warn-lots',
                    'Lotes con stock sin contar (no cambian): '
                        '${d.lotsNotCounted.join(', ')}.',
                  ),
                if (days > 0)
                  warn(
                    'warn-age',
                    'Este conteo lleva $days ${days == 1 ? 'día' : 'días'} '
                        'abierto: los productos se contaron en momentos '
                        'distintos.',
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    child: DataTable(
                      columnSpacing: 16,
                      columns: [
                        const DataColumn(label: Text('Producto')),
                        const DataColumn(
                          label: Text('Esperado'),
                          numeric: true,
                        ),
                        const DataColumn(label: Text('Contado'), numeric: true),
                        const DataColumn(
                          label: Text('Diferencia'),
                          numeric: true,
                        ),
                        if (cost)
                          const DataColumn(label: Text('Costo'), numeric: true),
                      ],
                      rows: [
                        for (final r in d.rows)
                          DataRow(
                            cells: [
                              DataCell(
                                Text(
                                  r.lot == null
                                      ? r.name
                                      : '${r.name} · ${r.lot}',
                                ),
                              ),
                              DataCell(
                                Text(
                                  qtyText(r.expected, r.unit),
                                  style: tabular,
                                ),
                              ),
                              DataCell(
                                Text(
                                  qtyText(r.counted, r.unit),
                                  style: tabular,
                                ),
                              ),
                              DataCell(
                                Text(
                                  r.counted == r.expected
                                      ? 'sin cambio'
                                      : '${r.counted > r.expected ? '+' : ''}'
                                            '${qtyText(r.counted - r.expected, r.unit)}',
                                  style: tabular.copyWith(
                                    color: r.counted < r.expected
                                        ? EsquinitaColors.red
                                        : null,
                                  ),
                                ),
                              ),
                              if (cost)
                                DataCell(
                                  Text(
                                    Money(value(r)).format(),
                                    style: tabular,
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
                if (cost)
                  Text(
                    'Faltantes: ${Money(-short).format()} · '
                    'Sobrantes: ${Money(over).format()}',
                    key: const Key('count-totals'),
                    style: t.titleSmall!.merge(tabular),
                  ),
                if (_error case final e?)
                  Text(e, style: const TextStyle(color: EsquinitaColors.red)),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Seguir contando'),
        ),
        FilledButton(
          key: const Key('count-apply'),
          onPressed: _busy ? null : _apply,
          child: const Text('Aplicar diferencias'),
        ),
      ],
    );
  }
}
