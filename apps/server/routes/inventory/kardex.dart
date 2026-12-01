import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/guard.dart';
import 'package:esquinita_server/inventory/kardex_service.dart';

/// `GET /inventory/kardex?product_id=&offset=` — a page of the product's
/// stock movements, newest first, with the balance after each:
/// `{"movements": [...], "more": bool}`. `inventory.view`; costs only with
/// `catalog.view_cost`.
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }
  return withAuth(permission: Permissions.inventoryView, context, (user) async {
    final q = context.request.uri.queryParameters;
    final id = q['product_id'] ?? '';
    final offset = int.tryParse(q['offset'] ?? '0') ?? -1;
    if (!isUuid(id)) return badRequest('product_id: uuid');
    if (offset < 0) return badRequest('offset: 0 or more');
    return Response.json(
      body: await context.read<KardexService>().kardex(
        id,
        offset: offset,
        withCost: user.can(Permissions.catalogViewCost),
      ),
    );
  });
}
