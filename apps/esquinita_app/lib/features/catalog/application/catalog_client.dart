import 'dart:convert';

import 'package:esquinita_core/esquinita_core.dart';

import '../../../data/remote/server_api.dart';
import '../../../data/sync/server_sync.dart';
import '../../../data/sync/sync_client.dart';
import '../../admin/application/admin_client.dart';

/// Thrown with the Spanish (Peru) [message] for the screen.
final class CatalogFailure implements Exception {
  const CatalogFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// One price change of a presentation, from the server.
typedef PriceChange = ({
  String presentation,
  int oldRetailCents,
  int newRetailCents,
  int? oldWholesaleCents,
  int? newWholesaleCents,
  String? reason,
  String user,
  DateTime at,
});

/// The Administrador's catalog edits (task 5): always online (CLAUDE.md §7).
/// After each one, [afterChange] runs a sync round so this device's
/// replicas get it at once; the others get it on their next round (60 s at
/// most with someone logged in).
class CatalogClient {
  CatalogClient(this._server, {required this.afterChange});

  final ServerSync _server;
  final Future<void> Function() afterChange;

  /// Edit (without its request_id) → the request_id it was sent with, until
  /// it succeeds. Saving the same edit again, after a dropped connection,
  /// reuses it: a server that already applied it answers "applied" again
  /// instead of "the product changed" (user, 2026-12-01). A different edit
  /// gets a new id.
  final _unanswered = <String, String>{};

  /// Sends the edit [build] makes with its request_id.
  Future<void> edit(CatalogEdit Function(String requestId) build) async {
    final key = jsonEncode(build('').toJson()); // request_id '' in all keys
    final edit = build(_unanswered[key] ??= uuidV7());
    if (edit.problems() case [final first, ...]) {
      _unanswered.remove(key);
      throw CatalogFailure(first);
    }
    await _run(
      (api, token) =>
          api.request('POST', '/catalog/edits', token, body: edit.toJson()),
    );
    _unanswered.remove(key);
    await afterChange();
  }

  /// The price history of [productId]'s presentations, newest first.
  Future<List<PriceChange>> priceChanges(String productId) async {
    final body = await _run(
      (api, token) => api.request(
        'GET',
        '/catalog/price_changes?product_id=$productId',
        token,
      ),
    );
    return [
      for (final c in body['changes']! as List)
        if (c case final Map<String, Object?> c)
          (
            presentation: c['presentation']! as String,
            oldRetailCents: c['old_retail_cents']! as int,
            newRetailCents: c['new_retail_cents']! as int,
            oldWholesaleCents: c['old_wholesale_cents'] as int?,
            newWholesaleCents: c['new_wholesale_cents'] as int?,
            reason: c['reason'] as String?,
            user: c['user']! as String,
            at: DateTime.parse(c['at']! as String),
          ),
    ];
  }

  Future<Map<String, Object?>> _run(
    Future<Map<String, Object?>> Function(ServerApi api, String token) f,
  ) async {
    try {
      return await _server.authorized(f);
    } on SyncException catch (e) {
      throw CatalogFailure(e.needsPassword ? AdminClient.lostLogin : e.message);
    } on ApiException catch (e) {
      throw CatalogFailure(message(e));
    }
  }

  /// What the screen says for a refused edit.
  static String message(ApiException e) {
    final Map<String, Object?> body;
    try {
      body = jsonDecode(e.detail ?? '') as Map<String, Object?>;
    } on Object {
      return AdminClient.message(e);
    }
    return switch (body['error']) {
      'not_found' => 'Ya no existe. Sincroniza y vuelve a abrirlo.',
      'stale' =>
        'Alguien cambió esto mientras lo editabas. Vuelve a abrirlo e '
            'intenta de nuevo.',
      'duplicate_barcode' => 'Ese código ya es de «${body['product']}».',
      'name_taken' => 'Ese nombre ya existe.',
      'base_presentation' => 'La presentación base no se puede desactivar.',
      'unknown_reference' => 'Esa categoría o marca ya no está activa.',
      _ => AdminClient.message(e),
    };
  }
}
