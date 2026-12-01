import 'package:esquinita_core/esquinita_core.dart';
import 'package:postgres/postgres.dart';

/// Applies `AdjustStock` (docs/modelo-datos.md §6) inside the push
/// transaction. Checks that need the database come first, so a refusal
/// leaves nothing behind.
///
/// Who may (user, 2026-12-01):
/// - taking stock out ([AdjustStock.lowersStock]): an author with
///   `inventory.adjust`, or `authorized_by` an Administrador who is active,
///   has `inventory.adjust`, once logged in with the password on this
///   device (so their PIN reached it, ADR-0004) and the device is active;
/// - entries: `inventory.adjust` or `purchases.receive` (Trabajo registers
///   lots when goods arrive, 2026-11-19).
///
/// The server never sees the PIN: it trusts the device checked it, within
/// these conditions. A balance left negative is applied anyway and recorded
/// as a `negative_stock` conflict, never refused (CLAUDE.md §7).
Future<(PushStatus, String?)> applyAdjustStock(
  TxSession tx,
  SyncCommand c,
  AdjustStock a,
) async {
  final author = await _permissions(tx, c.userId);
  final String? refused;
  if (a.lowersStock && !author.contains(Permissions.inventoryAdjust)) {
    refused = await _authorizationProblem(tx, c, a.authorizedBy);
  } else if (!a.lowersStock &&
      !author.contains(Permissions.inventoryAdjust) &&
      !author.contains(Permissions.purchasesReceive)) {
    refused = 'El usuario no puede registrar ingresos de stock.';
  } else {
    refused = null;
  }
  if (refused != null) return (PushStatus.rejected, refused);

  // Products: they exist; lots only where the product tracks them.
  final productIds = {for (final l in a.lines) l.productId}.toList();
  final products = {
    for (final r in await tx.execute(
      Sql.named('''
        select p.id, p.tracks_lots, c.avg_cost_cents, c.on_hand_milli
        from products p join product_costs c on c.product_id = p.id
        where p.id = any(@ids:_uuid)
        for update of c'''),
      parameters: {'ids': productIds},
    ))
      r[0]! as String: (
        lots: r[1]! as bool,
        avg: r[2]! as int,
        onHand: r[3]! as int,
      ),
  };
  if (products.length != productIds.length) {
    return (PushStatus.rejected, 'Producto desconocido.');
  }

  // New lots: an existing one with the same code and expiry is used instead.
  final lotIds = <String, String>{};
  for (final n in a.newLots) {
    if (!(products[n.productId]?.lots ?? false)) {
      return (PushStatus.rejected, 'Este producto no controla lotes.');
    }
    final expires = n.expiresOn == null ? null : DateTime.parse(n.expiresOn!);
    final existing = await tx.execute(
      Sql.named(
        '''
        select id from lots where product_id = @p:uuid
          and lot_code = @code:text and expires_on is not distinct from @e:date''',
      ),
      parameters: {'p': n.productId, 'code': n.lotCode.trim(), 'e': expires},
    );
    if (existing.isNotEmpty) {
      lotIds[n.id] = existing.single[0]! as String;
      continue;
    }
    await tx.execute(
      Sql.named('''
        insert into lots (id, product_id, lot_code, expires_on, version)
        values (@id:uuid, @p:uuid, @code:text, @e:date, 0)'''),
      parameters: {
        'id': n.id,
        'p': n.productId,
        'code': n.lotCode.trim(),
        'e': expires,
      },
    );
    lotIds[n.id] = n.id;
  }
  final known = {
    for (final r in await tx.execute(
      Sql.named('select id, product_id from lots where id = any(@ids:_uuid)'),
      parameters: {
        'ids': [
          for (final l in a.lines)
            if (l.lotId case final id?) lotIds[id] ?? id,
        ],
      },
    ))
      r[0]! as String: r[1]! as String,
  };
  for (final l in a.lines) {
    final tracks = products[l.productId]!.lots;
    final lot = l.lotId == null ? null : lotIds[l.lotId] ?? l.lotId;
    if (lot != null && known[lot] != l.productId) {
      return (PushStatus.rejected, 'Lote desconocido.');
    }
    if (!tracks && lot != null) {
      return (PushStatus.rejected, 'Este producto no controla lotes.');
    }
    // Only the "sin lote" side of a lot assignment goes without a lot.
    if (tracks && lot == null && a.reasonOf(l) != AdjustReason.lotAssignment) {
      return (PushStatus.rejected, 'Este producto controla lotes: elige uno.');
    }
  }

  // §3.4: an entry with a cost moves the average like a receipt, only when
  // its author may see costs (user, 2026-12-01).
  final costed =
      a.unitCostCents != null && author.contains(Permissions.catalogViewCost);
  if (costed) {
    final id = a.lines.first.productId;
    final p = products[id]!;
    final received = a.lines
        .where((l) => a.reasonOf(l) == AdjustReason.entry)
        .fold<int>(0, (t, l) => t + l.qtyMilli);
    await tx.execute(
      Sql.named('''
        update product_costs set avg_cost_cents = @avg:int8,
                                 last_cost_cents = @cost:int8
        where product_id = @p:uuid'''),
      parameters: {
        'p': id,
        'cost': a.unitCostCents,
        'avg': movingAverage(
          onHandMilli: p.onHand,
          avgCents: p.avg,
          qtyMilli: received,
          costCents: a.unitCostCents!,
        ),
      },
    );
  }

  await tx.execute(
    Sql.named('''
      insert into stock_adjustments (id, reason, notes, authorized_by, op_id,
                                     device_id, user_id, occurred_at)
      values (@id:uuid, @r:text, @n:text, @by:uuid, @op:uuid, @d:uuid,
              @u:uuid, @at:timestamptz)'''),
    parameters: {
      'id': a.adjustmentId,
      'r': a.reason.code,
      'n': a.toPayload()['notes'],
      'by': a.authorizedBy,
      'op': c.opId,
      'd': c.deviceId,
      'u': c.userId,
      'at': c.createdAt,
    },
  );
  for (final l in a.lines) {
    final r = a.reasonOf(l);
    final lot = l.lotId == null ? null : lotIds[l.lotId] ?? l.lotId;
    final cost = costed && r == AdjustReason.entry
        ? a.unitCostCents!
        : products[l.productId]!.avg;
    await tx.execute(
      Sql.named(
        '''
        insert into stock_adjustment_lines (id, adjustment_id, product_id,
                                            lot_id, qty_milli, is_loss)
        values (@id:uuid, @a:uuid, @p:uuid, @lot:uuid, @q:int8, @loss:boolean)''',
      ),
      parameters: {
        'id': l.id,
        'a': a.adjustmentId,
        'p': l.productId,
        'lot': lot,
        'q': l.qtyMilli,
        'loss': r.isLoss,
      },
    );
    await tx.execute(
      Sql.named('''
        insert into stock_movements (id, product_id, lot_id, qty_milli, type,
          reason, unit_cost_cents, source_type, source_id, op_id, device_id,
          user_id, occurred_at)
        values (@id:uuid, @p:uuid, @lot:uuid, @q:int8, @t:text, @r:text,
                @cost:int8, 'adjustment_line', @line:uuid, @op:uuid, @d:uuid,
                @u:uuid, @at:timestamptz)'''),
      parameters: {
        'id': l.movementId,
        'p': l.productId,
        'lot': lot,
        'q': l.qtyMilli,
        't': r.isLoss ? 'loss' : 'adjustment',
        'r': r.code,
        'cost': cost,
        'line': l.id,
        'op': c.opId,
        'd': c.deviceId,
        'u': c.userId,
        'at': c.createdAt,
      },
    );
    if (r.loss case final why?) {
      await tx.execute(
        Sql.named('''
          insert into stock_losses (id, product_id, lot_id, qty_milli,
            unit_cost_cents, reason, source_type, source_id, occurred_at)
          values (@id:uuid, @p:uuid, @lot:uuid, @q:int8, @cost:int8, @r:text,
                  'adjustment_line', @line:uuid, @at:timestamptz)'''),
        parameters: {
          'id': uuidV7(),
          'p': l.productId,
          'lot': lot,
          'q': -l.qtyMilli,
          'cost': cost,
          'r': why,
          'line': l.id,
          'at': c.createdAt,
        },
      );
    }
  }

  await tx.execute(
    Sql.named('''
      insert into audit_log (user_id, device_id, action, entity_type,
                             entity_id, after, reason, authorized_by, op_id)
      values (@u:uuid, @d:uuid, 'inventory.adjust', 'stock_adjustments',
              @a:text, @after:jsonb, @r:text, @by:uuid, @op:uuid)'''),
    parameters: {
      'u': c.userId,
      'd': c.deviceId,
      'a': a.adjustmentId,
      'after': {
        'lines': [
          for (final l in a.lines)
            {
              'product_id': l.productId,
              'lot_id': l.lotId == null ? null : lotIds[l.lotId] ?? l.lotId,
              'qty_milli': l.qtyMilli,
              'reason': a.reasonOf(l).code,
            },
        ],
        if (costed) 'unit_cost_cents': a.unitCostCents,
      },
      'r': a.reason.code,
      'by': a.authorizedBy,
      'op': c.opId,
    },
  );

  // Balances this adjustment touched that are left negative: applied, and
  // flagged for review.
  final touched = {
    for (final l in a.lines)
      (l.productId, l.lotId == null ? null : lotIds[l.lotId] ?? l.lotId),
  };
  final negative = <List<Object?>>[];
  for (final (product, lot) in touched) {
    final rows = await tx.execute(
      Sql.named('''
        select qty_milli from stock_balances
        where product_id = @p:uuid and lot_id is not distinct from @lot:uuid
          and qty_milli < 0'''),
      parameters: {'p': product, 'lot': lot},
    );
    if (rows.isNotEmpty) negative.add([product, lot, rows.single[0]]);
  }
  for (final r in negative) {
    await tx.execute(
      Sql.named('''
        insert into sync_conflicts (type, op_id, entity_type, entity_id,
                                    details)
        values ('negative_stock', @op:uuid, 'stock_balances', @p:text,
                jsonb_build_object('product_id', @p:text, 'lot_id', @lot:text,
                                   'qty_milli', @q:int8))'''),
      parameters: {'op': c.opId, 'p': r[0], 'lot': r[1], 'q': r[2]},
    );
  }
  return negative.isEmpty
      ? (PushStatus.applied, null)
      : (
          PushStatus.conflict,
          'Ajuste aplicado, pero el stock quedó negativo: revisar.',
        );
}

/// Why [authorizedBy] cannot authorize this; null when it can.
Future<String?> _authorizationProblem(
  TxSession tx,
  SyncCommand c,
  String? authorizedBy,
) async {
  if (authorizedBy == null) {
    return 'Sacar stock necesita el PIN de un Administrador.';
  }
  final row = (await tx.execute(
    Sql.named('''
      select exists (select 1 from users where id = @by:uuid and active),
             exists (select 1 from refresh_tokens
                     where user_id = @by:uuid and device_id = @d:uuid),
             exists (select 1 from devices where id = @d:uuid and active)'''),
    parameters: {'by': authorizedBy, 'd': c.deviceId},
  )).single;
  return switch (row) {
    [false, _, _] =>
      'El Administrador que autorizó no existe o está '
          'desactivado.',
    [_, false, _] =>
      'El Administrador que autorizó nunca entró en este '
          'equipo.',
    [_, _, false] => 'El equipo está dado de baja.',
    _
        when !(await _permissions(tx, authorizedBy)).contains(
          Permissions.inventoryAdjust,
        ) =>
      'Quien autorizó no puede ajustar stock.',
    _ => null,
  };
}

/// The active permission codes of [userId] through their active roles.
Future<Set<String>> _permissions(TxSession tx, String userId) async => {
  for (final r in await tx.execute(
    Sql.named('''
      select pe.code from users u
      join user_roles ur on ur.user_id = u.id and ur.active
      join roles ro on ro.id = ur.role_id and ro.active
      join role_permissions rp on rp.role_id = ro.id and rp.active
      join permissions pe on pe.code = rp.permission_code and pe.active
      where u.id = @u:uuid and u.active'''),
    parameters: {'u': userId},
  ))
    r[0]! as String,
};
