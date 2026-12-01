import 'package:drift/native.dart';
import 'package:esquinita_app/data/local/database.dart';
import 'package:esquinita_app/data/remote/server_api.dart';
import 'package:esquinita_app/data/sync/server_sync.dart';
import 'package:esquinita_app/features/auth/application/local_auth.dart';
import 'package:esquinita_app/features/catalog/application/catalog_client.dart';
import 'package:esquinita_core/esquinita_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_server.dart';

// The catalog edits against the fake server: the request_id kept across
// retries of the same edit, a sync round after each save, Spanish refusals.
void main() {
  late AppDatabase db;
  late FakeServer server;
  late CatalogClient client;
  var rounds = 0;
  final presentation = uuidV7();

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    server = FakeServer(await testHasher.hash('4821'));
    final auth = LocalAuth(
      db: db,
      apiFor: (_) => server,
      verifyPin: verifyPinArgon2,
      platform: 'android',
    );
    await auth.setUpDevice(
      serverUrl: 'http://pc:8080',
      deviceName: 'PC caja',
      username: 'Administrador',
      password: 'admin-1234',
    );
    await auth.loginWithPassword('Administrador', 'admin-1234');
    rounds = 0;
    client = CatalogClient(
      ServerSync(db: db, apiFor: (_) => server, currentUserId: () => adminId),
      afterChange: () async => rounds++,
    );
  });

  tearDown(() => db.close());

  CatalogEdit Function(String) price(int cents) =>
      (id) => UpdatePresentation(
        requestId: id,
        presentationId: presentation,
        version: 4,
        name: 'Unidad',
        active: true,
        retailPriceCents: cents,
      );

  List<String> sentIds() => [
    for (final r in server.requests)
      if (r.$2 == '/catalog/edits') r.$3!['request_id']! as String,
  ];

  Matcher fails(String text) => throwsA(
    isA<CatalogFailure>().having((e) => e.message, 'message', contains(text)),
  );

  test('a save sends the edit, then syncs', () async {
    await client.edit(price(1350));
    expect(server.requests.single.$3, {
      ...price(1350)(sentIds().single).toJson(),
    });
    expect(isUuid(sentIds().single), isTrue);
    expect(rounds, 1);
  });

  test('saving the same edit again after a dropped connection reuses its '
      'request_id; another edit gets a new one', () async {
    server.editFailures.add(const ApiException(ApiFailure.offline, 'timeout'));
    await expectLater(client.edit(price(1350)), fails('Sin conexión'));
    expect(rounds, 0);
    await client.edit(price(1350)); // the retry: maybe already applied
    await client.edit(price(1350)); // a new save of the same price
    await client.edit(price(1400));
    final ids = sentIds();
    expect(ids[1], ids[0]); // the server answers the first result again
    expect(ids[2], isNot(ids[0])); // after a success, a new edit
    expect(ids[3], isNot(ids[2]));
    expect(rounds, 3);
  });

  test('refusals in Spanish (Peru)', () async {
    for (final (body, text) in [
      ('{"error":"stale"}', 'Alguien cambió esto'),
      ('{"error":"duplicate_barcode","product":"Quinua"}', '«Quinua»'),
      ('{"error":"name_taken"}', 'Ese nombre ya existe'),
      ('{"error":"base_presentation"}', 'presentación base'),
      ('{"error":"unknown_reference"}', 'categoría o marca'),
    ]) {
      server.editFailures.add(ApiException(ApiFailure.rejected, body));
      await expectLater(client.edit(price(1350)), fails(text));
    }
    server.editFailures.add(const ApiException(ApiFailure.notFound));
    await expectLater(client.edit(price(1350)), fails('Ya no existe'));
    expect(rounds, 0);
  });

  test('a broken rule never reaches the server', () async {
    await expectLater(client.edit(price(-1)), fails('Precio'));
    expect(server.requests, isEmpty);
  });

  test('the price history, newest first as the server sends it', () async {
    server.priceChanges = [
      {
        'presentation_id': presentation,
        'presentation': 'Unidad',
        'old_retail_cents': 1200,
        'new_retail_cents': 1350,
        'old_wholesale_cents': null,
        'new_wholesale_cents': 1100,
        'reason': 'Subió el costo',
        'user': 'Administrador',
        'at': '2026-12-01T19:05:00.000Z',
      },
    ];
    final h = (await client.priceChanges(uuidV7())).single;
    expect(h.newRetailCents, 1350);
    expect(h.newWholesaleCents, 1100);
    expect(h.reason, 'Subió el costo');
    expect(h.at, DateTime.utc(2026, 12, 1, 19, 5));
    expect(rounds, 0);
  });
}
