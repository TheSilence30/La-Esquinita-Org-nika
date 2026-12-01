import 'package:drift/drift.dart';
import 'package:esquinita_core/esquinita_core.dart' hide LotStock;

import '../sync/outbox_store.dart';
import '../sync/replica_store.dart';
import 'catalog_store.dart';
import 'database.dart';

/// The open count, if any (a typedef: the provider generator does not
/// resolve drift's generated classes directly).
typedef OpenCountRow = ({CountDraft? draft});

/// How a new quantity goes into a line already counted.
enum CountMode {
  /// Another shelf of the same product: counted += quantity.
  add,

  /// A recount: counted = quantity, and the expected stock is taken again.
  replace,
}

/// A counted line as the counting screen shows it: never the expected stock
/// (blind count).
typedef CountedView = ({
  String productId,
  String? lotId,
  String name,
  String? lotCode,
  String unitCode,
  int countedMilli,
  DateTime countedAt,
  String countedBy,
});

/// A product of the count's scope nobody counted yet.
typedef MissingProduct = ({String productId, String name, String unitCode});

/// A physical count on this device (task 7), also offline: an open draft in
/// the local database, sent whole as `CloseInventoryCount` when applied.
/// Counting is blind: the expected stock is kept per line but shown only
/// when closing.
class CountStore {
  CountStore(this.db);

  final AppDatabase db;
  late final _outbox = OutboxStore(db);
  late final _catalog = CatalogStore(db);

  /// The count open on this device, if any.
  Future<CountDraft?> openCount() => (db.select(
    db.countDrafts,
  )..where((c) => c.closedOpId.isNull())).getSingleOrNull();

  Stream<CountDraft?> watchOpenCount() => (db.select(
    db.countDrafts,
  )..where((c) => c.closedOpId.isNull())).watchSingleOrNull();

  /// Opens a count; one at a time per device.
  Future<CountDraft> start({
    required CountScope scope,
    String? categoryId,
    required String userId,
    DateTime? now,
  }) async {
    if (await openCount() != null) {
      throw const CatalogException('Ya hay un conteo abierto en este equipo.');
    }
    if ((scope == CountScope.category) != (categoryId != null)) {
      throw const CatalogException('Elige la categoría.');
    }
    final draft = CountDraftsCompanion.insert(
      id: uuidV7(),
      scope: scope.name,
      categoryId: Value(categoryId),
      openedAt: now ?? DateTime.now(),
      openedBy: userId,
    );
    await db.into(db.countDrafts).insert(draft);
    return (await openCount())!;
  }

  /// This device's local stock of [productId] and [lotId] (null: without
  /// lot), the same "stock local" the product sheet shows.
  Future<int> localStock(String productId, String? lotId) async {
    final d = await _catalog.watchProduct(productId).first;
    return (d?.stock ?? const <LotStock>[])
        .where((s) => s.lot?.id == lotId)
        .fold<int>(0, (t, s) => t + s.qtyMilli);
  }

  Future<CountDraftLine?> line(
    String countId,
    String productId,
    String? lotId,
  ) =>
      (db.select(db.countDraftLines)..where(
            (l) =>
                l.countId.equals(countId) &
                l.productId.equals(productId) &
                l.lotKey.equals(lotId ?? ''),
          ))
          .getSingleOrNull();

  /// Whether [existing] can take another shelf ([CountMode.add]): only when
  /// the product's local stock has not moved since it was counted. Else a
  /// sale or adjustment in between would be counted twice, so it must be
  /// counted again whole (user, 2026-12-01).
  Future<bool> canAdd(CountDraftLine existing) async =>
      await localStock(existing.productId, existing.lotId) ==
      existing.expectedMilli;

  /// Records [qtyMilli] (base units) of [productId] and [lotId] in [count].
  /// A lot found on the shelf goes as [newLotCode] (and its expiry) with
  /// [lotId] its new id. Throws [CatalogException] when [mode] is add but
  /// the stock moved since the first count.
  Future<void> record(
    CountDraft count, {
    required String productId,
    required String? lotId,
    required int qtyMilli,
    required String userId,
    CountMode mode = CountMode.add,
    String? newLotCode,
    String? newLotExpiresOn,
    DateTime? now,
  }) async {
    if (qtyMilli < 0) {
      throw const CatalogException('Lo contado no puede ser negativo.');
    }
    final at = now ?? DateTime.now();
    final existing = await line(count.id, productId, lotId);
    if (existing != null && mode == CountMode.add) {
      if (!await canAdd(existing)) throw const CatalogException(movedSince);
      await (db.update(
        db.countDraftLines,
      )..where((l) => l.id.equals(existing.id))).write(
        CountDraftLinesCompanion(
          countedMilli: Value(existing.countedMilli + qtyMilli),
        ),
      );
      return;
    }
    // A new line, or a recount: the expected stock is taken now.
    final expected = newLotCode != null
        ? 0
        : await localStock(productId, lotId);
    final pulled = DateTime.tryParse(
      (await (db.select(db.localSettings)
                    ..where((s) => s.key.equals(ReplicaStore.serverTimeKey)))
                  .getSingleOrNull())
              ?.value ??
          '',
    );
    await db
        .into(db.countDraftLines)
        .insert(
          CountDraftLinesCompanion.insert(
            id: existing?.id ?? uuidV7(),
            countId: count.id,
            productId: productId,
            lotId: Value(lotId),
            lotKey: lotId ?? '',
            newLotCode: Value(existing?.newLotCode ?? newLotCode),
            newLotExpiresOn: Value(
              existing?.newLotExpiresOn ?? newLotExpiresOn,
            ),
            expectedMilli: expected,
            countedMilli: qtyMilli,
            countedAt: at,
            countedBy: userId,
            pulledAt: Value(pulled),
            movementId: existing?.movementId ?? uuidV7(),
          ),
          mode: InsertMode.insertOrReplace,
        );
  }

  static const movedSince =
      'Hubo movimientos de este producto desde que se contó; vuelve a '
      'contarlo completo';

  Stream<List<CountDraftLine>> watchLines(String countId) =>
      (db.select(db.countDraftLines)
            ..where((l) => l.countId.equals(countId))
            ..orderBy([(l) => OrderingTerm.desc(l.countedAt)]))
          .watch();

  /// What was counted, newest first, with names; without the expected stock.
  Stream<List<CountedView>> watchCounted(String countId) => db
      .customSelect(
        'SELECT l.product_id, l.lot_id, p.name, '
        '  COALESCE(t.lot_code, l.new_lot_code) AS lot_code, u.code, '
        "  l.counted_milli, l.counted_at, COALESCE(w.full_name, '') AS who "
        'FROM count_draft_lines l JOIN products p ON p.id = l.product_id '
        'JOIN units u ON u.id = p.base_unit_id '
        'LEFT JOIN lots t ON t.id = l.lot_id '
        'LEFT JOIN users w ON w.id = l.counted_by '
        'WHERE l.count_id = ? ORDER BY l.counted_at DESC, p.name',
        variables: [Variable.withString(countId)],
        readsFrom: {
          db.countDraftLines,
          db.products,
          db.units,
          db.lots,
          db.users,
        },
      )
      .watch()
      .map(
        (rows) => [
          for (final r in rows)
            (
              productId: r.read<String>('product_id'),
              lotId: r.read<String?>('lot_id'),
              name: r.read<String>('name'),
              lotCode: r.read<String?>('lot_code'),
              unitCode: r.read<String>('code'),
              countedMilli: r.read<int>('counted_milli'),
              countedAt: r.read<DateTime>('counted_at'),
              countedBy: r.read<String>('who'),
            ),
        ],
      );

  /// Active products of the scope without any line yet (none for a list).
  Stream<List<MissingProduct>> watchMissing(
    String countId, {
    required String scope,
    String? categoryId,
  }) {
    if (scope == CountScope.list.name) return Stream.value(const []);
    return db
        .customSelect(
          'SELECT p.id, p.name, u.code FROM products p '
          'JOIN units u ON u.id = p.base_unit_id '
          'WHERE p.active AND (?1 IS NULL OR p.category_id = ?1) '
          'AND NOT EXISTS (SELECT 1 FROM count_draft_lines l '
          '  WHERE l.count_id = ?2 AND l.product_id = p.id) '
          'ORDER BY p.name COLLATE NOCASE',
          variables: [Variable(categoryId), Variable.withString(countId)],
          readsFrom: {db.products, db.units, db.countDraftLines},
        )
        .watch()
        .map(
          (rows) => [
            for (final r in rows)
              (
                productId: r.read<String>('id'),
                name: r.read<String>('name'),
                unitCode: r.read<String>('code'),
              ),
          ],
        );
  }

  /// Sends [count] whole as `CloseInventoryCount` by [userId] (or
  /// authorized by [authorizedBy]) and marks it closed, in one transaction
  /// with the local `count` movements, so the local stock reflects it at
  /// once. Whether the user may apply it is checked by the screen before,
  /// and by the server again.
  Future<String> close(
    CountDraft count, {
    required String userId,
    String? authorizedBy,
    DateTime? now,
  }) async {
    final lines = await (db.select(
      db.countDraftLines,
    )..where((l) => l.countId.equals(count.id))).get();
    final command = CloseInventoryCount(
      countId: count.id,
      scope: CountScope.values.byName(count.scope),
      categoryId: count.categoryId,
      openedAt: count.openedAt,
      authorizedBy: authorizedBy,
      newLots: [
        for (final l in lines)
          if (l.newLotCode case final code?)
            NewLot(
              id: l.lotId!,
              productId: l.productId,
              lotCode: code,
              expiresOn: l.newLotExpiresOn,
            ),
      ],
      lines: [
        for (final l in lines)
          CountLine(
            id: l.id,
            movementId: l.movementId,
            productId: l.productId,
            lotId: l.lotId,
            expectedMilli: l.expectedMilli,
            countedMilli: l.countedMilli,
            countedAt: l.countedAt,
            countedBy: l.countedBy,
            pulledAt: l.pulledAt,
          ),
      ],
    );
    if (command.problems() case [final first, ...]) {
      throw CatalogException(first);
    }
    final cmd = SyncCommand(
      opId: uuidV7(),
      deviceId: await _outbox.deviceId(),
      userId: userId,
      createdAt: now ?? DateTime.now(),
      type: CloseInventoryCount.type,
      payload: command.toPayload(),
    );
    await db.transaction(() async {
      for (final n in command.newLots) {
        await db
            .into(db.lots)
            .insertOnConflictUpdate(
              LotsCompanion.insert(
                id: n.id,
                productId: n.productId,
                lotCode: n.lotCode,
                expiresOn: Value(n.expiresOn),
                version: 0,
              ),
            );
      }
      for (final l in command.lines) {
        if (l.differenceMilli == 0) continue;
        await db
            .into(db.stockMovements)
            .insert(
              StockMovementsCompanion.insert(
                id: l.movementId,
                productId: l.productId,
                lotId: Value(l.lotId),
                qtyMilli: l.differenceMilli,
                type: 'count',
                opId: cmd.opId,
                userId: l.countedBy,
                occurredAt: l.countedAt,
              ),
            );
      }
      await _outbox.enqueue(cmd);
      await (db.update(db.countDrafts)..where((c) => c.id.equals(count.id)))
          .write(CountDraftsCompanion(closedOpId: Value(cmd.opId)));
    });
    return cmd.opId;
  }
}
