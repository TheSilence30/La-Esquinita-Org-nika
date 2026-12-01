import '../../../data/local/inventory_store.dart';
import '../../../data/remote/server_api.dart';
import '../../../data/sync/server_sync.dart';
import '../../../data/sync/sync_client.dart';

/// Where a kardex row stands.
enum KardexState {
  /// On the server.
  synced,

  /// This device's, not sent or not answered yet.
  pending,

  /// The server refused it: it never changed the stock.
  rejected,
}

/// One movement of the kardex (task 6).
typedef KardexRow = ({
  DateTime at,
  String type,
  String? reason,
  int qtyMilli,
  String? lotCode,
  String? expiresOn,
  String? user,
  String? device,
  String? authorizedBy,

  /// The product's total after it; null for rows not on the server.
  int? balanceMilli,

  /// Only with `catalog.view_cost`.
  int? unitCostCents,
  KardexState state,
  String? message,
});

/// The kardex of a product: [rows] newest first. [online] false: the server
/// was not reachable, so only this device's movements are listed.
typedef KardexView = ({List<KardexRow> rows, bool online, bool more});

/// The server's kardex (every device) with this device's unconfirmed
/// movements on top (user, 2026-12-01). Offline, only those.
class KardexReader {
  KardexReader(this._server, this._inventory, {required this.deviceName});

  final ServerSync _server;
  final InventoryStore _inventory;

  /// This device's name, for its own rows.
  final Future<String?> Function() deviceName;

  Future<KardexView> kardex(String productId, {int offset = 0}) async {
    final local = await _inventory.unconfirmedMoves(productId);
    final here = await deviceName();
    final own = [
      for (final m in local)
        (
          at: m.occurredAt,
          type: m.type,
          reason: m.reason,
          qtyMilli: m.qtyMilli,
          lotCode: m.lotCode,
          expiresOn: m.expiresOn,
          user: m.user,
          device: here,
          authorizedBy: m.authorizedBy,
          balanceMilli: null,
          unitCostCents: null,
          state: m.status == 'rejected'
              ? KardexState.rejected
              : KardexState.pending,
          message: m.message,
        ),
    ];
    Map<String, Object?> body;
    try {
      body = await _server.authorized(
        (api, token) => api.request(
          'GET',
          '/inventory/kardex?product_id=$productId&offset=$offset',
          token,
        ),
      );
    } on SyncException {
      return (rows: own, online: false, more: false);
    } on ApiException {
      return (rows: own, online: false, more: false);
    }
    final ids = {for (final m in local) m.movementId};
    final server = [
      for (final r in body['movements']! as List)
        if (r case final Map<String, Object?> m when !ids.contains(m['id']))
          (
            at: DateTime.parse(m['occurred_at']! as String),
            type: m['type']! as String,
            reason: m['reason'] as String?,
            qtyMilli: m['qty_milli']! as int,
            lotCode: m['lot_code'] as String?,
            expiresOn: m['expires_on'] as String?,
            user: m['user'] as String?,
            device: m['device'] as String?,
            authorizedBy: m['authorized_by'] as String?,
            balanceMilli: m['balance_milli'] as int?,
            unitCostCents: m['unit_cost_cents'] as int?,
            state: KardexState.synced,
            message: null,
          ),
    ];
    return (
      rows: [if (offset == 0) ...own, ...server],
      online: true,
      more: body['more'] == true,
    );
  }
}
