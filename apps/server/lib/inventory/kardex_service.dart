import 'package:postgres/postgres.dart';

/// The kardex of a product: every stock movement from every device, newest
/// first, with the balance after each one (CLAUDE.md §6.1: stock only
/// changes through movements).
class KardexService {
  /// Reads from [_db].
  KardexService(this._db);

  final SessionExecutor _db;

  /// Most movements per page.
  static const pageSize = 100;

  /// A page of [productId]'s movements, newest first, skipping [offset].
  /// Costs only [withCost]. `balance_milli` is the product's total after
  /// the movement, in the order the movements happened (`occurred_at`, the
  /// device's clock).
  Future<Map<String, Object?>> kardex(
    String productId, {
    int offset = 0,
    bool withCost = false,
  }) => _db.run((db) async {
    final rows = await db.execute(
      Sql.named('''
        select m.id, m.occurred_at, m.type, m.qty_milli, m.reason,
               m.unit_cost_cents, l.lot_code, l.expires_on::text,
               u.full_name, d.name, au.full_name, m.op_id,
               (sum(m.qty_milli) over (order by m.occurred_at, m.id))::int8
        from stock_movements m
        left join lots l on l.id = m.lot_id
        left join users u on u.id = m.user_id
        left join devices d on d.id = m.device_id
        left join stock_adjustment_lines al
          on m.source_type = 'adjustment_line' and al.id = m.source_id
        left join stock_adjustments a on a.id = al.adjustment_id
        left join users au on au.id = a.authorized_by
        where m.product_id = @p:uuid
        order by m.occurred_at desc, m.id desc
        offset @skip:int8 limit @n:int8'''),
      parameters: {'p': productId, 'skip': offset, 'n': pageSize + 1},
    );
    return {
      'movements': [
        for (final r in rows.take(pageSize))
          {
            'id': r[0],
            'occurred_at': (r[1]! as DateTime).toUtc().toIso8601String(),
            'type': r[2],
            'qty_milli': r[3],
            'reason': r[4],
            if (withCost) 'unit_cost_cents': r[5],
            'lot_code': r[6],
            'expires_on': r[7],
            'user': r[8],
            'device': r[9],
            'authorized_by': r[10],
            'op_id': r[11],
            'balance_milli': r[12],
          },
      ],
      'more': rows.length > pageSize,
    };
  });
}
