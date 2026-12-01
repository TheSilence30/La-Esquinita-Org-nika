import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/inventory/stock_rules.dart';
import 'package:postgres/postgres.dart';

/// Applies `CloseInventoryCount` (docs/modelo-datos.md §6) inside the push
/// transaction: the count, its lines and a `count` movement for each line
/// whose counted quantity differs from the expected one (the device's local
/// stock when that product was counted). Applying needs `inventory.adjust`
/// or a valid `authorized_by` (§4, same rules as AdjustStock).
///
/// `count_overlap` (user, 2026-12-01): a line whose product and lot have
/// movements of other devices made before it was counted but received after
/// the counting device's last pull. The expected stock could not include
/// them, so the difference may count them twice. Applied anyway and flagged
/// for review; nothing is corrected by itself.
Future<(PushStatus, String?)> applyCloseInventoryCount(
  TxSession tx,
  SyncCommand c,
  CloseInventoryCount k,
) async {
  if (!(await userPermissions(
    tx,
    c.userId,
  )).contains(Permissions.inventoryAdjust)) {
    final why = await authorizationProblem(tx, c.deviceId, k.authorizedBy);
    if (why != null) return (PushStatus.rejected, why);
  }

  final productIds = {for (final l in k.lines) l.productId}.toList();
  final products = {
    for (final r in await tx.execute(
      Sql.named('''
        select p.id, p.tracks_lots, c.avg_cost_cents
        from products p join product_costs c on c.product_id = p.id
        where p.id = any(@ids:_uuid)'''),
      parameters: {'ids': productIds},
    ))
      r[0]! as String: (lots: r[1]! as bool, avg: r[2]! as int),
  };
  if (products.length != productIds.length) {
    return (PushStatus.rejected, 'Producto desconocido.');
  }
  final lotIds = await resolveNewLots(
    tx,
    k.newLots,
    tracksLots: {for (final e in products.entries) e.key: e.value.lots},
  );
  if (lotIds == null) {
    return (PushStatus.rejected, 'Este producto no controla lotes.');
  }
  String? lotOf(CountLine l) =>
      l.lotId == null ? null : lotIds[l.lotId] ?? l.lotId;
  final known = {
    for (final r in await tx.execute(
      Sql.named('select id, product_id from lots where id = any(@ids:_uuid)'),
      parameters: {
        'ids': [for (final l in k.lines) ?lotOf(l)],
      },
    ))
      r[0]! as String: r[1]! as String,
  };
  for (final l in k.lines) {
    final lot = lotOf(l);
    if (lot != null && known[lot] != l.productId) {
      return (PushStatus.rejected, 'Lote desconocido.');
    }
    // "Sin lote" is countable on a product with lots (stock sold before it
    // had one); a lot on a product without lots is not.
    if (lot != null && !products[l.productId]!.lots) {
      return (PushStatus.rejected, 'Este producto no controla lotes.');
    }
  }

  await tx.execute(
    Sql.named('''
      insert into inventory_counts (id, status, scope, authorized_by, op_id,
                                    device_id, user_id, opened_at, closed_at)
      values (@id:uuid, 'closed', @scope:text, @by:uuid, @op:uuid, @d:uuid,
              @u:uuid, @opened:timestamptz, @closed:timestamptz)'''),
    parameters: {
      'id': k.countId,
      'scope': k.categoryId == null
          ? k.scope.name
          : '${k.scope.name}:${k.categoryId}',
      'by': k.authorizedBy,
      'op': c.opId,
      'd': c.deviceId,
      'u': c.userId,
      'opened': k.openedAt,
      'closed': c.createdAt,
    },
  );
  final overlaps = <Map<String, Object?>>[];
  for (final l in k.lines) {
    final lot = lotOf(l);
    await tx.execute(
      Sql.named('''
        insert into inventory_count_lines (id, count_id, product_id, lot_id,
          expected_milli, counted_milli, counted_at, counted_by, pulled_at)
        values (@id:uuid, @k:uuid, @p:uuid, @lot:uuid, @e:int8, @n:int8,
                @at:timestamptz, @by:uuid, @pulled:timestamptz)'''),
      parameters: {
        'id': l.id,
        'k': k.countId,
        'p': l.productId,
        'lot': lot,
        'e': l.expectedMilli,
        'n': l.countedMilli,
        'at': l.countedAt,
        'by': l.countedBy,
        'pulled': l.pulledAt,
      },
    );
    if (l.pulledAt case final pulled?) {
      final late = await tx.execute(
        Sql.named('''
          select count(*)::int8, coalesce(sum(m.qty_milli), 0)::int8
          from stock_movements m join sync_inbox i on i.op_id = m.op_id
          where m.product_id = @p:uuid
            and m.lot_id is not distinct from @lot:uuid
            and m.device_id <> @d:uuid
            and m.occurred_at <= @at:timestamptz
            and i.received_at > @pulled:timestamptz'''),
        parameters: {
          'p': l.productId,
          'lot': lot,
          'd': c.deviceId,
          'at': l.countedAt,
          'pulled': pulled,
        },
      );
      final [n, qty] = late.single.toList();
      if (n! as int > 0) {
        overlaps.add({
          'product_id': l.productId,
          'lot_id': lot,
          'movements': n,
          'qty_milli': qty,
          'count_line_id': l.id,
        });
      }
    }
    if (l.differenceMilli == 0) continue;
    await tx.execute(
      Sql.named('''
        insert into stock_movements (id, product_id, lot_id, qty_milli, type,
          unit_cost_cents, source_type, source_id, op_id, device_id, user_id,
          occurred_at)
        values (@id:uuid, @p:uuid, @lot:uuid, @q:int8, 'count', @cost:int8,
                'count_line', @line:uuid, @op:uuid, @d:uuid, @u:uuid,
                @at:timestamptz)'''),
      parameters: {
        'id': l.movementId,
        'p': l.productId,
        'lot': lot,
        'q': l.differenceMilli,
        'cost': products[l.productId]!.avg,
        'line': l.id,
        'op': c.opId,
        'd': c.deviceId,
        'u': l.countedBy,
        'at': l.countedAt,
      },
    );
  }
  for (final o in overlaps) {
    await tx.execute(
      Sql.named('''
        insert into sync_conflicts (type, op_id, entity_type, entity_id,
                                    details)
        values ('count_overlap', @op:uuid, 'inventory_count_lines',
                @line:text, @details:jsonb)'''),
      parameters: {'op': c.opId, 'line': o['count_line_id'], 'details': o},
    );
  }

  await tx.execute(
    Sql.named('''
      insert into audit_log (user_id, device_id, action, entity_type,
                             entity_id, after, authorized_by, op_id)
      values (@u:uuid, @d:uuid, 'inventory.count_close', 'inventory_counts',
              @k:text, @after:jsonb, @by:uuid, @op:uuid)'''),
    parameters: {
      'u': c.userId,
      'd': c.deviceId,
      'k': k.countId,
      'after': {
        'scope': k.scope.name,
        'lines': k.lines.length,
        'differences': k.lines.where((l) => l.differenceMilli != 0).length,
        if (overlaps.isNotEmpty) 'count_overlaps': overlaps.length,
      },
      'by': k.authorizedBy,
      'op': c.opId,
    },
  );

  final negative = await flagNegativeBalances(tx, c.opId, {
    for (final l in k.lines)
      if (l.differenceMilli != 0) (l.productId, lotOf(l)),
  });
  final which = overlaps.length == 1 ? 'producto' : 'productos';
  final notes = [
    if (overlaps.isNotEmpty)
      'Revisar: hubo movimientos de otros equipos durante el conteo '
              '(${overlaps.length} $which).'
          .trim(),
    if (negative.isNotEmpty) 'El stock quedó negativo: revisar.',
  ];
  return notes.isEmpty
      ? (PushStatus.applied, null)
      : (PushStatus.conflict, 'Conteo aplicado. ${notes.join(' ')}');
}
