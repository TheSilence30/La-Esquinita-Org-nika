import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/auth_service.dart';
import 'package:esquinita_server/catalog/catalog_edit_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import '../../routes/catalog/edits.dart' as edits;
import '../../routes/catalog/price_changes.dart' as price_changes;

class _Context extends Mock implements RequestContext {}

class _Auth extends Mock implements AuthService {}

class _Edits extends Mock implements CatalogEditService {}

AuthUser _user(Set<String> permissions) => AuthUser(
  userId: '019a9a00-0000-7000-8000-0000000000a1',
  deviceId: '019a9a00-0000-7000-8000-0000000000d1',
  username: 'u',
  permissions: permissions,
);

void main() {
  late _Context context;
  late _Edits service;
  final edit = RemoveBarcode(requestId: uuidV7(), code: '96385074');

  setUpAll(() {
    registerFallbackValue(_user(const {}));
    registerFallbackValue(edit);
  });

  setUp(() {
    context = _Context();
    final auth = _Auth();
    service = _Edits();
    when(() => context.read<AuthService>()).thenReturn(auth);
    when(() => context.read<CatalogEditService>()).thenReturn(service);
    when(
      () => auth.authenticate('admin'),
    ).thenAnswer((_) async => _user({Permissions.catalogEdit}));
    // Trabajo registers products but does not edit them.
    when(() => auth.authenticate('staff')).thenAnswer(
      (_) async => _user({Permissions.catalogView, Permissions.catalogCreate}),
    );
  });

  void request(String method, Object? body, {String token = 'admin'}) =>
      when(() => context.request).thenReturn(
        Request(
          method,
          Uri.parse('http://localhost/x?product_id=${uuidV7()}'),
          headers: {'authorization': 'Bearer $token'},
          body: body is String ? body : jsonEncode(body),
        ),
      );

  test('Trabajo gets 403 and nothing is applied', () async {
    request('POST', edit.toJson(), token: 'staff');
    expect((await edits.onRequest(context)).statusCode, 403);
    request('GET', null, token: 'staff');
    expect((await price_changes.onRequest(context)).statusCode, 403);
    verifyNever(() => service.apply(any(), any()));
  });

  test('the Administrador: applied', () async {
    when(
      () => service.apply(any(), any()),
    ).thenAnswer((_) async => {'status': 'applied'});
    request('POST', edit.toJson());
    final res = await edits.onRequest(context);
    expect(res.statusCode, 200);
    expect(jsonDecode(await res.body()), {'status': 'applied'});
  });

  test('a malformed edit or a broken rule is a 400', () async {
    for (final body in [
      '[]',
      {'request_id': uuidV7(), 'type': 'product.delete'},
      (edit.toJson()..['code'] = ' '),
    ]) {
      request('POST', body);
      expect((await edits.onRequest(context)).statusCode, 400, reason: '$body');
    }
  });

  test('refusals: 404 not_found, 409 with the code and its details', () async {
    for (final (refusal, status) in [
      (const CatalogEditException(CatalogEditException.notFound), 404),
      (const CatalogEditException(CatalogEditException.stale), 409),
      (
        const CatalogEditException(CatalogEditException.duplicateBarcode, {
          'product': 'Quinua',
        }),
        409,
      ),
    ]) {
      when(() => service.apply(any(), any())).thenThrow(refusal);
      request('POST', edit.toJson());
      final res = await edits.onRequest(context);
      expect(res.statusCode, status);
      expect(jsonDecode(await res.body()), {
        'error': refusal.code,
        ...refusal.details,
      });
    }
  });

  test('price history needs a product id', () async {
    when(() => context.request).thenReturn(
      Request(
        'GET',
        Uri.parse('http://localhost/x?product_id=x'),
        headers: {'authorization': 'Bearer admin'},
      ),
    );
    expect((await price_changes.onRequest(context)).statusCode, 400);
  });
}
