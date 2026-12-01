import 'package:esquinita_core/esquinita_core.dart';
import 'package:postgres/postgres.dart';

// Rules shared by AdjustStock and CloseInventoryCount (tasks 6 and 7).

/// Why [authorizedBy] cannot authorize taking stock out (or applying a
/// count) on [deviceId]; null when it can: active, with
/// `inventory.adjust`, a password login on that device (so their PIN came
/// down, ADR-0004) and the device active (user, 2026-12-01). The server
/// never sees the PIN: it trusts the device checked it, within these
/// conditions.
Future<String?> authorizationProblem(
  TxSession tx,
  String deviceId,
  String? authorizedBy,
) async {
  if (authorizedBy == null) {
    return 'Sacar stock o aplicar un conteo necesita el PIN de un '
        'Administrador.';
  }
  final row = (await tx.execute(
    Sql.named('''
      select exists (select 1 from users where id = @by:uuid and active),
             exists (select 1 from refresh_tokens
                     where user_id = @by:uuid and device_id = @d:uuid),
             exists (select 1 from devices where id = @d:uuid and active)'''),
    parameters: {'by': authorizedBy, 'd': deviceId},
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
        when !(await userPermissions(tx, authorizedBy)).contains(
          Permissions.inventoryAdjust,
        ) =>
      'Quien autorizó no puede ajustar stock.',
    _ => null,
  };
}

/// The active permission codes of [userId] through their active roles.
Future<Set<String>> userPermissions(TxSession tx, String userId) async => {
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

/// Creates [newLots] (an existing lot with the same code and expiry is used
/// instead) and returns new id → id used; null when one is for a product
/// that does not track lots ([tracksLots]: product → whether it does).
Future<Map<String, String>?> resolveNewLots(
  TxSession tx,
  List<NewLot> newLots, {
  required Map<String, bool> tracksLots,
}) async {
  final lotIds = <String, String>{};
  for (final n in newLots) {
    if (!(tracksLots[n.productId] ?? false)) {
      return null;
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
  return lotIds;
}

/// Records a `negative_stock` conflict for each of the [touched] balances
/// (product, lot) left below 0 by [opId]: applied anyway, never refused
/// (CLAUDE.md §7). Returns them as [product, lot, qty].
Future<List<List<Object?>>> flagNegativeBalances(
  TxSession tx,
  String opId,
  Set<(String, String?)> touched,
) async {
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
      parameters: {'op': opId, 'p': r[0], 'lot': r[1], 'q': r[2]},
    );
  }
  return negative;
}
