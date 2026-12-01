import 'package:drift/drift.dart';
import 'package:esquinita_core/esquinita_core.dart';

import '../sync/outbox_store.dart';
import 'catalog_store.dart';
import 'database.dart';

/// A movement of this device the server has not confirmed: still `pending`,
/// or `rejected` (it never changed the stock; [message] says why).
typedef LocalMove = ({
  String movementId,
  String opId,
  DateTime occurredAt,
  String type,
  String? reason,
  int qtyMilli,
  String? lotCode,
  String? expiresOn,
  String user,
  String? authorizedBy,
  String status,
  String? message,
});

/// Stock entries, corrections and losses on this device, also offline
/// (`AdjustStock`, docs/modelo-datos.md §6): the lots, the movements and
/// the outbox command in one transaction. Local stock counts the movements
/// at once (CatalogStore's "stock local").
class InventoryStore {
  InventoryStore(this.db);

  final AppDatabase db;
  late final _outbox = OutboxStore(db);

  /// Records [a] by [userId]; throws [CatalogException] for a broken rule.
  /// Whether [userId] may (or [AdjustStock.authorizedBy] authorized it) is
  /// checked by the screen before, and by the server again.
  Future<String> recordAdjustStock(
    AdjustStock a, {
    required String userId,
    DateTime? now,
  }) async {
    if (a.problems() case [final first, ...]) throw CatalogException(first);
    final tracks = {
      for (final p in await (db.select(
        db.products,
      )..where((p) => p.id.isIn({for (final l in a.lines) l.productId}))).get())
        p.id: p.tracksLots,
    };
    for (final l in a.lines) {
      final lots = tracks[l.productId];
      if (lots == null) throw const CatalogException('Producto desconocido.');
      if (!lots && l.lotId != null) {
        throw const CatalogException('Este producto no controla lotes.');
      }
      if (lots &&
          l.lotId == null &&
          a.reasonOf(l) != AdjustReason.lotAssignment) {
        throw const CatalogException(
          'Este producto controla lotes: elige uno.',
        );
      }
    }
    final cmd = SyncCommand(
      opId: uuidV7(),
      deviceId: await _outbox.deviceId(),
      userId: userId,
      createdAt: now ?? DateTime.now(),
      type: AdjustStock.type,
      payload: a.toPayload(),
    );
    await db.transaction(() async {
      for (final n in a.newLots) {
        await db
            .into(db.lots)
            .insert(
              LotsCompanion.insert(
                id: n.id,
                productId: n.productId,
                lotCode: n.lotCode.trim(),
                expiresOn: Value(n.expiresOn),
                version: 0,
              ),
            );
      }
      for (final l in a.lines) {
        final r = a.reasonOf(l);
        await db
            .into(db.stockMovements)
            .insert(
              StockMovementsCompanion.insert(
                id: l.movementId,
                productId: l.productId,
                lotId: Value(l.lotId),
                qtyMilli: l.qtyMilli,
                type: r.isLoss ? 'loss' : 'adjustment',
                reason: Value(r.code),
                opId: cmd.opId,
                userId: userId,
                occurredAt: cmd.createdAt,
              ),
            );
      }
      await _outbox.enqueue(cmd);
    });
    return cmd.opId;
  }

  /// [productId]'s movements of this device that are `pending` or
  /// `rejected`, newest first: what the server's kardex does not show yet.
  Future<List<LocalMove>> unconfirmedMoves(String productId) async {
    final rows = await db
        .customSelect(
          'SELECT m.id, m.op_id, m.occurred_at, m.type, m.reason, '
          '  m.qty_milli, l.lot_code, l.expires_on, u.full_name AS user, '
          '  a.full_name AS authorized_by, o.status, o.message '
          'FROM stock_movements m JOIN outbox o ON o.op_id = m.op_id '
          'LEFT JOIN lots l ON l.id = m.lot_id '
          'LEFT JOIN users u ON u.id = m.user_id '
          'LEFT JOIN users a '
          r"  ON a.id = json_extract(o.payload, '$.authorized_by') "
          "WHERE m.product_id = ? AND o.status IN ('pending', 'rejected') "
          'ORDER BY m.occurred_at DESC, m.id DESC',
          variables: [Variable.withString(productId)],
          readsFrom: {db.stockMovements, db.outbox, db.lots, db.users},
        )
        .get();
    return [
      for (final r in rows)
        (
          movementId: r.read<String>('id'),
          opId: r.read<String>('op_id'),
          occurredAt: r.read<DateTime>('occurred_at'),
          type: r.read<String>('type'),
          reason: r.read<String?>('reason'),
          qtyMilli: r.read<int>('qty_milli'),
          lotCode: r.read<String?>('lot_code'),
          expiresOn: r.read<String?>('expires_on'),
          user: r.read<String?>('user') ?? '',
          authorizedBy: r.read<String?>('authorized_by'),
          status: r.read<String>('status'),
          message: r.read<String?>('message'),
        ),
    ];
  }
}
