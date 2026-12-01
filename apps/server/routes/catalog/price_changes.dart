import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/guard.dart';
import 'package:esquinita_server/catalog/catalog_edit_service.dart';

/// `GET /catalog/price_changes?product_id=` — the price history of the
/// product's presentations, newest first: `{"changes": [...]}`.
/// Administrador only (`catalog.edit`).
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.get) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }
  return withAuth(permission: Permissions.catalogEdit, context, (user) async {
    final id = context.request.uri.queryParameters['product_id'] ?? '';
    if (!isUuid(id)) return badRequest('product_id: uuid');
    return Response.json(
      body: {
        'changes': await context.read<CatalogEditService>().priceChanges(id),
      },
    );
  });
}
