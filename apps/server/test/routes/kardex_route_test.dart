import 'package:dart_frog/dart_frog.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:esquinita_server/auth/auth_service.dart';
import 'package:esquinita_server/inventory/kardex_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import '../../routes/inventory/kardex.dart' as kardex;

class _Context extends Mock implements RequestContext {}

class _Auth extends Mock implements AuthService {}

class _Kardex extends Mock implements KardexService {}

AuthUser _user(Set<String> permissions) => AuthUser(
  userId: '019a9a00-0000-7000-8000-0000000000a1',
  deviceId: '019a9a00-0000-7000-8000-0000000000d1',
  username: 'u',
  permissions: permissions,
);

void main() {
  late _Context context;
  late _Kardex service;
  final product = uuidV7();

  setUp(() {
    context = _Context();
    final auth = _Auth();
    service = _Kardex();
    when(() => context.read<AuthService>()).thenReturn(auth);
    when(() => context.read<KardexService>()).thenReturn(service);
    when(() => auth.authenticate('admin')).thenAnswer(
      (_) async =>
          _user({Permissions.inventoryView, Permissions.catalogViewCost}),
    );
    when(
      () => auth.authenticate('staff'),
    ).thenAnswer((_) async => _user({Permissions.inventoryView}));
    when(
      () => auth.authenticate('none'),
    ).thenAnswer((_) async => _user({Permissions.salesCreate}));
    when(
      () => service.kardex(
        any(),
        offset: any(named: 'offset'),
        withCost: any(named: 'withCost'),
      ),
    ).thenAnswer((_) async => {'movements': <Object>[], 'more': false});
  });

  Future<Response> get(String token, {String? query}) {
    when(() => context.request).thenReturn(
      Request(
        'GET',
        Uri.parse('http://localhost/x?${query ?? 'product_id=$product'}'),
        headers: {'authorization': 'Bearer $token'},
      ),
    );
    return kardex.onRequest(context);
  }

  test('costs only with catalog.view_cost', () async {
    expect((await get('staff')).statusCode, 200);
    verify(() => service.kardex(product)).called(1);
    expect(
      (await get('admin', query: 'product_id=$product&offset=100')).statusCode,
      200,
    );
    verify(() => service.kardex(product, offset: 100, withCost: true))
        .called(1);
  });

  test('without inventory.view: 403; a bad id or offset: 400', () async {
    expect((await get('none')).statusCode, 403);
    expect((await get('admin', query: 'product_id=x')).statusCode, 400);
    expect(
      (await get('admin', query: 'product_id=$product&offset=-1')).statusCode,
      400,
    );
  });
}
