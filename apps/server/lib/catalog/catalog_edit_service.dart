import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/auth_service.dart';
import 'package:postgres/postgres.dart';

/// Why an edit was refused; the route answers 404 for [notFound], 409 for
/// the rest, with `{"error": code, ...details}`.
class CatalogEditException implements Exception {
  /// Refused with [code].
  const CatalogEditException(this.code, [this.details = const {}]);

  /// `not_found`: no such product, presentation, barcode, category or brand.
  static const notFound = 'not_found';

  /// Someone changed it after the screen read it: reopen and try again.
  static const stale = 'stale';

  /// Another presentation uses the barcode; `details.product` names it.
  static const duplicateBarcode = 'duplicate_barcode';

  /// Another presentation of the product, category or brand has the name.
  static const nameTaken = 'name_taken';

  /// The base presentation cannot be deactivated.
  static const basePresentation = 'base_presentation';

  /// An unknown or deactivated category or brand was chosen.
  static const unknownReference = 'unknown_reference';

  /// The request_id was used before for another edit or by another user.
  static const requestReused = 'request_reused';

  /// One of the codes above.
  final String code;

  /// Sent with the code.
  final Map<String, Object?> details;
}

/// Applies the Administrador's online catalog edits ([CatalogEdit],
/// docs/modelo-datos.md §6): each in one transaction with its audit, and,
/// for prices, its `price_changes` row. Every change bumps `version`, so the
/// devices get it on their next pull. Nothing is deleted: rows are
/// deactivated.
class CatalogEditService {
  /// Uses [_db].
  CatalogEditService(this._db);

  final SessionExecutor _db;

  /// Applies [edit] by [actor] (who has `catalog.edit`). A [edit] whose
  /// request_id was already applied gets the first answer again, without
  /// applying it twice. Throws [CatalogEditException].
  Future<Map<String, Object?>> apply(AuthUser actor, CatalogEdit edit) async {
    try {
      return await _db.runTx((tx) async {
        // Blocks while a concurrent transaction holds the same request_id,
        // then returns no row: a racing retry also gets the first answer.
        final claimed = await tx.execute(
          Sql.named('''
            insert into catalog_edits (request_id, user_id, device_id, type,
                                       payload)
            values (@r:uuid, @u:uuid, @d:uuid, @t:text, @p:jsonb)
            on conflict (request_id) do nothing
            returning request_id'''),
          parameters: {
            'r': edit.requestId,
            'u': actor.userId,
            'd': actor.deviceId,
            't': edit.type,
            'p': edit.toJson(),
          },
        );
        if (claimed.isEmpty) return _firstAnswer(tx, actor, edit);
        final response = await switch (edit) {
          final UpdateProduct e => _updateProduct(tx, actor, e),
          final AddPresentation e => _addPresentation(tx, actor, e),
          final UpdatePresentation e => _updatePresentation(tx, actor, e),
          final AddBarcode e => _addBarcode(tx, actor, e),
          final RemoveBarcode e => _removeBarcode(tx, actor, e),
          final SaveCatalogName e => _saveName(tx, actor, e),
        };
        await tx.execute(
          Sql.named('''
            update catalog_edits set response = @a:jsonb
            where request_id = @r:uuid'''),
          parameters: {'r': edit.requestId, 'a': response},
        );
        return response;
      });
    } on ServerException catch (e) {
      // Unique names and codes, also when two Administradores race.
      if (e.code == '23505') {
        throw CatalogEditException(
          e.constraintName == 'barcodes_pkey'
              ? CatalogEditException.duplicateBarcode
              : CatalogEditException.nameTaken,
        );
      }
      rethrow;
    }
  }

  /// The price history of the presentations of [productId], newest first.
  Future<List<Map<String, Object?>>> priceChanges(String productId) async {
    final rows = await _db.run(
      (db) => db.execute(
        Sql.named('''
        select c.presentation_id, x.name, c.old_retail_cents,
               c.new_retail_cents, c.old_wholesale_cents,
               c.new_wholesale_cents, c.reason, u.full_name, c.at
        from price_changes c
        join product_presentations x on x.id = c.presentation_id
        join users u on u.id = c.user_id
        where x.product_id = @p:uuid
        order by c.at desc, c.id desc
        limit 200'''),
        parameters: {'p': productId},
      ),
    );
    return [
      for (final r in rows)
        {
          'presentation_id': r[0],
          'presentation': r[1],
          'old_retail_cents': r[2],
          'new_retail_cents': r[3],
          'old_wholesale_cents': r[4],
          'new_wholesale_cents': r[5],
          'reason': r[6],
          'user': r[7],
          'at': (r[8]! as DateTime).toUtc().toIso8601String(),
        },
    ];
  }

  // --- edits -----------------------------------------------------------------

  static const _applied = {'status': 'applied'};

  Future<Map<String, Object?>> _firstAnswer(
    TxSession tx,
    AuthUser actor,
    CatalogEdit edit,
  ) async {
    final row = (await tx.execute(
      Sql.named('''
        select user_id = @u:uuid and payload = @p:jsonb, response
        from catalog_edits where request_id = @r:uuid'''),
      parameters: {
        'r': edit.requestId,
        'u': actor.userId,
        'p': edit.toJson(),
      },
    )).single;
    if (row[0] != true) {
      throw const CatalogEditException(CatalogEditException.requestReused);
    }
    return row[1]! as Map<String, Object?>;
  }

  Future<Map<String, Object?>> _updateProduct(
    TxSession tx,
    AuthUser actor,
    UpdateProduct e,
  ) async {
    final before = await _locked(
      tx,
      'products',
      e.productId,
      'name, description, category_id, brand_id, min_stock_milli, active',
      e.version,
    );
    // A deactivated category or brand stays valid for a product that
    // already has it; a new choice must be active.
    final refs = (await tx.execute(
      Sql.named('''
        select exists (select 1 from categories where id = @c:uuid
                       and (active or id = @oldC:uuid)),
               @b:uuid is null or exists (select 1 from brands
                       where id = @b:uuid
                       and (active or id is not distinct from @oldB:uuid))'''),
      parameters: {
        'c': e.categoryId,
        'oldC': before['category_id'],
        'b': e.brandId,
        'oldB': before['brand_id'],
      },
    )).single;
    if (refs[0] != true || refs[1] != true) {
      throw const CatalogEditException(CatalogEditException.unknownReference);
    }
    final after = {
      'name': e.name.trim(),
      'description': (e.description ?? '').trim().isEmpty
          ? null
          : e.description!.trim(),
      'category_id': e.categoryId,
      'brand_id': e.brandId,
      'min_stock_milli': e.minStockMilli,
      'active': e.active,
    };
    await tx.execute(
      Sql.named('''
        update products set name = @name:text, description = @description:text,
          category_id = @category_id:uuid, brand_id = @brand_id:uuid,
          min_stock_milli = @min_stock_milli:int8, active = @active:boolean
        where id = @id:uuid'''),
      parameters: {...after, 'id': e.productId},
    );
    await _audit(tx, actor, 'catalog.edit', 'products', e.productId, before, {
      ...after,
    });
    return _applied;
  }

  Future<Map<String, Object?>> _addPresentation(
    TxSession tx,
    AuthUser actor,
    AddPresentation e,
  ) async {
    final x = e.presentation;
    final product = await tx.execute(
      Sql.named('select 1 from products where id = @p:uuid'),
      parameters: {'p': e.productId},
    );
    if (product.isEmpty) {
      throw const CatalogEditException(CatalogEditException.notFound);
    }
    final after = {
      'name': x.name.trim(),
      'factor_milli': x.factorMilli,
      'retail_price_cents': x.retailPriceCents,
      'wholesale_price_cents': x.wholesalePriceCents,
      'wholesale_min_milli': x.wholesaleMinMilli,
    };
    await tx.execute(
      Sql.named('''
        insert into product_presentations (id, product_id, name, factor_milli,
          is_base, retail_price_cents, wholesale_price_cents,
          wholesale_min_milli, version)
        values (@id:uuid, @p:uuid, @name:text, @factor_milli:int8, false,
                @retail_price_cents:int8, @wholesale_price_cents:int8,
                @wholesale_min_milli:int8, 0)'''),
      parameters: {...after, 'id': x.id, 'p': e.productId},
    );
    await _audit(
      tx,
      actor,
      'catalog.edit',
      'product_presentations',
      x.id,
      null,
      {...after, 'product_id': e.productId},
    );
    for (final b in x.barcodes) {
      await _assignBarcode(tx, actor, x.id, b);
    }
    return _applied;
  }

  Future<Map<String, Object?>> _updatePresentation(
    TxSession tx,
    AuthUser actor,
    UpdatePresentation e,
  ) async {
    final before = await _locked(
      tx,
      'product_presentations',
      e.presentationId,
      'name, active, is_base, retail_price_cents, wholesale_price_cents, '
          'wholesale_min_milli',
      e.version,
    );
    if (before['is_base'] == true && !e.active) {
      throw const CatalogEditException(CatalogEditException.basePresentation);
    }
    final prices = {
      'retail_price_cents': e.retailPriceCents,
      'wholesale_price_cents': e.wholesalePriceCents,
      'wholesale_min_milli': e.wholesaleMinMilli,
    };
    final data = {'name': e.name.trim(), 'active': e.active};
    await tx.execute(
      Sql.named('''
        update product_presentations set name = @name:text,
          active = @active:boolean,
          retail_price_cents = @retail_price_cents:int8,
          wholesale_price_cents = @wholesale_price_cents:int8,
          wholesale_min_milli = @wholesale_min_milli:int8
        where id = @id:uuid'''),
      parameters: {...data, ...prices, 'id': e.presentationId},
    );
    Map<String, Object?> pick(Map<String, Object?> m, Iterable<String> keys) =>
        {for (final k in keys) k: m[k]};
    final oldPrices = pick(before, prices.keys);
    if (!_same(oldPrices, prices)) {
      final retailOrWholesale =
          oldPrices['retail_price_cents'] != e.retailPriceCents ||
          oldPrices['wholesale_price_cents'] != e.wholesalePriceCents;
      if (retailOrWholesale) {
        await tx.execute(
          Sql.named('''
            insert into price_changes (id, presentation_id, old_retail_cents,
              new_retail_cents, old_wholesale_cents, new_wholesale_cents,
              reason, user_id, device_id)
            values (@id:uuid, @x:uuid, @oldR:int8, @newR:int8, @oldW:int8,
                    @newW:int8, @why:text, @u:uuid, @d:uuid)'''),
          parameters: {
            'id': uuidV7(),
            'x': e.presentationId,
            'oldR': oldPrices['retail_price_cents'],
            'newR': e.retailPriceCents,
            'oldW': oldPrices['wholesale_price_cents'],
            'newW': e.wholesalePriceCents,
            'why': e.toJson()['reason'],
            'u': actor.userId,
            'd': actor.deviceId,
          },
        );
      }
      await _audit(
        tx,
        actor,
        'catalog.change_price',
        'product_presentations',
        e.presentationId,
        oldPrices,
        prices,
        reason: e.toJson()['reason'] as String?,
      );
    }
    final oldData = pick(before, data.keys);
    if (!_same(oldData, data)) {
      await _audit(
        tx,
        actor,
        'catalog.edit',
        'product_presentations',
        e.presentationId,
        oldData,
        data,
      );
    }
    return _applied;
  }

  Future<Map<String, Object?>> _addBarcode(
    TxSession tx,
    AuthUser actor,
    AddBarcode e,
  ) async {
    final x = await tx.execute(
      Sql.named('select 1 from product_presentations where id = @x:uuid'),
      parameters: {'x': e.presentationId},
    );
    if (x.isEmpty) {
      throw const CatalogEditException(CatalogEditException.notFound);
    }
    await _assignBarcode(tx, actor, e.presentationId, e.barcode);
    return _applied;
  }

  /// New, or moved here if it was removed; refused while another
  /// presentation uses it.
  Future<void> _assignBarcode(
    TxSession tx,
    AuthUser actor,
    String presentationId,
    NewBarcode b,
  ) async {
    final code = b.code.trim();
    final rows = await tx.execute(
      Sql.named('''
        select b.active, b.presentation_id, p.name
        from barcodes b
        join product_presentations x on x.id = b.presentation_id
        join products p on p.id = x.product_id
        where b.code = @c:text
        for update of b'''),
      parameters: {'c': code},
    );
    final after = {
      'presentation_id': presentationId,
      'format': b.format.name,
      'active': true,
    };
    if (rows.isEmpty) {
      await tx.execute(
        Sql.named('''
          insert into barcodes (code, presentation_id, format, generated,
                                version)
          values (@c:text, @x:uuid, @f:text, @g:boolean, 0)'''),
        parameters: {
          'c': code,
          'x': presentationId,
          'f': b.format.name,
          'g': b.generated,
        },
      );
      await _audit(tx, actor, 'catalog.edit', 'barcodes', code, null, after);
      return;
    }
    final [active, owner, productName] = rows.single.toList();
    if (active == true) {
      if (owner == presentationId) return; // already here
      throw CatalogEditException(CatalogEditException.duplicateBarcode, {
        'product': productName,
      });
    }
    await tx.execute(
      Sql.named('''
        update barcodes set presentation_id = @x:uuid, format = @f:text,
                            active = true
        where code = @c:text'''),
      parameters: {'c': code, 'x': presentationId, 'f': b.format.name},
    );
    await _audit(
      tx,
      actor,
      'catalog.edit',
      'barcodes',
      code,
      {'presentation_id': owner, 'active': false},
      after,
    );
  }

  Future<Map<String, Object?>> _removeBarcode(
    TxSession tx,
    AuthUser actor,
    RemoveBarcode e,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        update barcodes set active = false
        where code = @c:text and active
        returning presentation_id'''),
      parameters: {'c': e.code},
    );
    if (rows.isEmpty) {
      final exists = await tx.execute(
        Sql.named('select 1 from barcodes where code = @c:text'),
        parameters: {'c': e.code},
      );
      if (exists.isEmpty) {
        throw const CatalogEditException(CatalogEditException.notFound);
      }
      return _applied; // already removed
    }
    await _audit(
      tx,
      actor,
      'catalog.edit',
      'barcodes',
      e.code,
      {'presentation_id': rows.single[0], 'active': true},
      {'presentation_id': rows.single[0], 'active': false},
    );
    return _applied;
  }

  Future<Map<String, Object?>> _saveName(
    TxSession tx,
    AuthUser actor,
    SaveCatalogName e,
  ) async {
    final table = e.brand ? 'brands' : 'categories';
    final after = {'name': e.name.trim(), 'active': e.active};
    final Map<String, Object?>? before;
    if (e.version == null) {
      before = null;
      await tx.execute(
        Sql.named(
          e.brand
              ? '''
                insert into brands (id, name, active, version)
                values (@id:uuid, @name:text, @active:boolean, 0)'''
              : '''
                insert into categories (id, name, sort_order, active, version)
                values (@id:uuid, @name:text,
                        (select coalesce(max(sort_order), 0) + 1
                         from categories),
                        @active:boolean, 0)''',
        ),
        parameters: {...after, 'id': e.id},
      );
    } else {
      before = await _locked(tx, table, e.id, 'name, active', e.version!);
      await tx.execute(
        Sql.named('''
          update $table set name = @name:text, active = @active:boolean
          where id = @id:uuid'''),
        parameters: {...after, 'id': e.id},
      );
    }
    await _audit(tx, actor, 'catalog.edit', table, e.id, before, after);
    return _applied;
  }

  // --- internals -------------------------------------------------------------

  /// [columns] of the row [id] of [table], locked; refused when missing or
  /// when its version is not [version].
  Future<Map<String, Object?>> _locked(
    TxSession tx,
    String table,
    String id,
    String columns,
    int version,
  ) async {
    final rows = await tx.execute(
      Sql.named(
        'select version, $columns from $table where id = @id:uuid for update',
      ),
      parameters: {'id': id},
    );
    if (rows.isEmpty) {
      throw const CatalogEditException(CatalogEditException.notFound);
    }
    final row = rows.single.toColumnMap();
    if (row['version'] != version) {
      throw const CatalogEditException(CatalogEditException.stale);
    }
    return row..remove('version');
  }

  static bool _same(Map<String, Object?> a, Map<String, Object?> b) =>
      a.keys.every((k) => a[k] == b[k]);

  Future<void> _audit(
    Session tx,
    AuthUser actor,
    String action,
    String entityType,
    String entityId,
    Map<String, Object?>? before,
    Map<String, Object?>? after, {
    String? reason,
  }) => tx.execute(
    Sql.named('''
      insert into audit_log (user_id, device_id, action, entity_type,
                             entity_id, before, after, reason)
      values (@u:uuid, @d:uuid, @a:text, @t:text, @e:text, @b:jsonb,
              @af:jsonb, @why:text)'''),
    parameters: {
      'u': actor.userId,
      'd': actor.deviceId,
      'a': action,
      't': entityType,
      'e': entityId,
      'b': before,
      'af': after,
      'why': reason,
    },
  );
}
