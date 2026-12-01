import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/guard.dart';
import 'package:esquinita_server/catalog/catalog_edit_service.dart';

/// `POST /catalog/edits` — one [CatalogEdit] (`{"request_id", "type", ...}`)
/// → `{"status": "applied"}`, or the first answer again for a request_id
/// already applied. 400 for a malformed edit, 404 `not_found`, 409 with the
/// [CatalogEditException] code. Administrador only (`catalog.edit`).
Future<Response> onRequest(RequestContext context) async {
  if (context.request.method != HttpMethod.post) {
    return Response(statusCode: HttpStatus.methodNotAllowed);
  }
  return withAuth(permission: Permissions.catalogEdit, context, (user) async {
    try {
      final edit = CatalogEdit.fromJson(await jsonObject(context.request));
      return Response.json(
        body: await context.read<CatalogEditService>().apply(user, edit),
      );
    } on FormatException catch (e) {
      return badRequest(e.message);
    } on CatalogEditException catch (e) {
      return Response.json(
        statusCode: e.code == CatalogEditException.notFound
            ? HttpStatus.notFound
            : HttpStatus.conflict,
        body: {'error': e.code, ...e.details},
      );
    }
  });
}
