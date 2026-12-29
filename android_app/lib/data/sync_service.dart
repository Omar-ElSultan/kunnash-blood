import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../models/ledger_models.dart';
import 'local_db.dart';
import 'media_sync_helper.dart';

enum SyncProviderMode {
  googleDrive('google_drive', 'حساب جوجل (Google Drive)'),
  bloodServer('blood_server', 'سيرفر Blood مخصص');

  const SyncProviderMode(this.wire, this.labelAr);
  final String wire;
  final String labelAr;

  static SyncProviderMode fromWire(String? value) {
    return value == bloodServer.wire ? SyncProviderMode.bloodServer : SyncProviderMode.googleDrive;
  }
}

enum SyncStatus {
  idle('جاهز للمزامنة'),
  pending('بيانات غير متزامنة'),
  syncing('جاري المزامنة...'),
  synced('تمت المزامنة'),
  offline('بدون اتصال'),
  error('خطأ في المزامنة');

  const SyncStatus(this.labelAr);
  final String labelAr;
}

class SyncResult {
  const SyncResult({
    required this.ok,
    bool? recordsOk,
    required this.serverTimeMs,
    this.serverSeq = 0,
    this.serverEpoch = '',
    this.serverEpochChanged = false,
    this.maxRemoteUpdatedAtMs = 0,
    required this.pushedContacts,
    required this.pushedTransactions,
    required this.pulledContacts,
    required this.pulledTransactions,
    required this.uploadedImages,
    required this.downloadedImages,
    this.failedImageUploads = 0,
    this.mediaError,
    this.syncedContactVersions = const {},
    this.syncedTxVersions = const {},
    this.errorMessage,
  }) : recordsOk = recordsOk ?? ok;

  final bool ok;
  final bool recordsOk;
  final int serverTimeMs;
  final int serverSeq;
  final String serverEpoch;
  final bool serverEpochChanged;
  final int maxRemoteUpdatedAtMs;
  final int pushedContacts;
  final int pushedTransactions;
  final int pulledContacts;
  final int pulledTransactions;
  final int uploadedImages;
  final int downloadedImages;
  final int failedImageUploads;
  final String? mediaError;
  final Map<String, int> syncedContactVersions;
  final Map<String, int> syncedTxVersions;
  final String? errorMessage;
}

/// Pure sync protocol helper (also used by unit tests with MockClient).
class SyncClient {
  SyncClient({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  final http.Client _http;

  String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Map<String, String> _headers(String authToken, {bool json = false}) {
    final map = <String, String>{};
    if (json) {
      map['Content-Type'] = 'application/json; charset=utf-8';
    }
    final trimmed = authToken.trim();
    if (trimmed.isNotEmpty) {
      map['Authorization'] = 'Bearer $trimmed';
    }
    return map;
  }

  Future<bool> checkHealth(String serverUrl) async {
    final base = _normalizeBaseUrl(serverUrl);
    if (base.isEmpty) return false;
    final resp = await _http
        .get(Uri.parse('$base/api/health'))
        .timeout(const Duration(seconds: 6));
    if (resp.statusCode != 200) return false;
    final data = jsonDecode(utf8.decode(resp.bodyBytes));
    return data is Map && data['ok'] == true;
  }

  Future<Map<String, dynamic>> pushAndPull({
    required String serverUrl,
    required String deviceId,
    required int sinceMs,
    int sinceSeq = 0,
    String authToken = '',
    required List<Contact> contacts,
    required List<LedgerTransaction> transactions,
  }) async {
    final base = _normalizeBaseUrl(serverUrl);
    final payload = {
      'device_id': deviceId,
      'since_ms': sinceMs,
      'since_seq': sinceSeq,
      'contacts': contacts.map((c) => c.toJson()).toList(),
      'transactions': transactions.map((t) => t.toJson()).toList(),
    };
    final resp = await _http
        .post(
          Uri.parse('$base/api/sync'),
          headers: _headers(authToken, json: true),
          body: utf8.encode(jsonEncode(payload)),
        )
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw HttpException('HTTP ${resp.statusCode}: ${utf8.decode(resp.bodyBytes)}');
    }
    return jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
  }

  Future<bool> uploadImage({
    required String serverUrl,
    required String imageId,
    required String mime,
    required List<int> bytes,
    String authToken = '',
  }) async {
    final base = _normalizeBaseUrl(serverUrl);
    final body = jsonEncode({
      'mime': mime,
      'data_b64': base64Encode(bytes),
    });
    final resp = await _http
        .post(
          Uri.parse('$base/api/uploads/$imageId'),
          headers: _headers(authToken, json: true),
          body: utf8.encode(body),
        )
        .timeout(const Duration(seconds: 30));
    return resp.statusCode >= 200 && resp.statusCode < 300;
  }

  Future<Map<String, String>?> downloadImage({
    required String serverUrl,
    required String imageId,
    String authToken = '',
  }) async {
    final base = _normalizeBaseUrl(serverUrl);
    final resp = await _http
        .get(
          Uri.parse('$base/api/uploads/$imageId'),
          headers: _headers(authToken),
        )
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final mime = data['mime'] as String? ?? 'image/jpeg';
    final b64 = data['data_b64'] as String? ?? '';
    if (b64.isEmpty) return null;
    return {'mime': mime, 'data_b64': b64};
  }
}

class SyncService {
  SyncService({LocalDatabase? db, SyncClient? client})
      : _db = db ?? LocalDatabase.instance,
        _client = client ?? SyncClient();

  final LocalDatabase _db;
  final SyncClient _client;

  Future<bool> testConnection(String serverUrl) async {
    try {
      return await _client.checkHealth(serverUrl);
    } catch (_) {
      return false;
    }
  }

  Future<SyncResult> syncAll({
    required String serverUrl,
    required String deviceId,
    required int lastSyncMs,
    int lastSyncSeq = 0,
    String authToken = '',
    String expectedServerEpoch = '',
  }) async {
    try {
      // 1. Load dirty local records and capture transmitted versions.
      final localContacts = await _db.getUnsyncedContacts();
      final localTxs = await _db.getUnsyncedTransactions();
      final pushedContactVersions = <String, int>{
        for (final c in localContacts) c.id: c.updatedAtMs,
      };
      final pushedTxVersions = <String, int>{
        for (final t in localTxs) t.id: t.updatedAtMs,
      };

      // 2. Push dirty rows and pull remote delta via monotonic sync_seq cursor.
      final response = await _client.pushAndPull(
        serverUrl: serverUrl,
        deviceId: deviceId,
        sinceMs: lastSyncMs,
        sinceSeq: lastSyncSeq,
        authToken: authToken,
        contacts: localContacts,
        transactions: localTxs,
      );

      final serverTimeMs = (response['server_time_ms'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      final serverSeq = (response['server_seq'] as num?)?.toInt() ?? 0;
      final serverEpoch = response['store_epoch'] as String? ?? '';

      // 3. Detect server database reset before merging or committing cursors.
      final serverEpochChanged = expectedServerEpoch.isNotEmpty &&
          serverEpoch.isNotEmpty &&
          expectedServerEpoch != serverEpoch;
      if (serverEpochChanged) {
        return SyncResult(
          ok: false,
          recordsOk: false,
          serverTimeMs: lastSyncMs,
          serverSeq: 0,
          serverEpoch: serverEpoch,
          serverEpochChanged: true,
          pushedContacts: 0,
          pushedTransactions: 0,
          pulledContacts: 0,
          pulledTransactions: 0,
          uploadedImages: 0,
          downloadedImages: 0,
        );
      }

      final remoteContactsRaw = (response['contacts'] as List?) ?? const [];
      final remoteTxsRaw = (response['transactions'] as List?) ?? const [];
      int maxRemoteUpdatedAtMs = 0;

      int pulledContacts = 0;
      for (final item in remoteContactsRaw) {
        if (item is Map<String, dynamic>) {
          final remote = Contact.fromRemoteJson(item);
          maxRemoteUpdatedAtMs = math.max(maxRemoteUpdatedAtMs, remote.updatedAtMs);
          final changed = await _db.mergeRemoteContact(remote);
          if (changed) pulledContacts += 1;
        }
      }

      int pulledTxs = 0;
      for (final item in remoteTxsRaw) {
        if (item is Map<String, dynamic>) {
          final remote = LedgerTransaction.fromRemoteJson(item);
          maxRemoteUpdatedAtMs = math.max(maxRemoteUpdatedAtMs, remote.updatedAtMs);
          final changed = await _db.mergeRemoteTransaction(remote);
          if (changed) pulledTxs += 1;
        }
      }

      // Commit dirty flags only for IDs explicitly accepted by the server
      // (fallback to all pushed IDs only if a legacy server omits both keys).
      final hasAcceptedContacts = response.containsKey('accepted_contact_ids');
      final hasAcceptedTxs = response.containsKey('accepted_tx_ids');
      final Map<String, int> syncedContactVersions;
      final Map<String, int> syncedTxVersions;
      if (!hasAcceptedContacts && !hasAcceptedTxs) {
        syncedContactVersions = pushedContactVersions;
        syncedTxVersions = pushedTxVersions;
      } else {
        final acceptedC = ((response['accepted_contact_ids'] as List?) ?? const [])
            .whereType<String>()
            .toSet();
        final acceptedT = ((response['accepted_tx_ids'] as List?) ?? const [])
            .whereType<String>()
            .toSet();
        syncedContactVersions = {
          for (final entry in pushedContactVersions.entries)
            if (acceptedC.contains(entry.key)) entry.key: entry.value,
        };
        syncedTxVersions = {
          for (final entry in pushedTxVersions.entries)
            if (acceptedT.contains(entry.key)) entry.key: entry.value,
        };
      }

      // 4. Sync media attachments separately so media failures do not drop accepted records.
      final media = await syncMediaAttachments(
        db: _db,
        upload: (imageId, mime, bytes) => _client.uploadImage(
          serverUrl: serverUrl,
          imageId: imageId,
          mime: mime,
          bytes: bytes,
          authToken: authToken,
        ),
        download: (imageId) async {
          final fetched = await _client.downloadImage(
            serverUrl: serverUrl,
            imageId: imageId,
            authToken: authToken,
          );
          if (fetched == null) return null;
          return (mime: fetched['mime']!, dataB64: fetched['data_b64']!);
        },
        forceDownloadMissing: lastSyncSeq == 0,
      );

      final allOk = media.failedImageUploads == 0 && media.mediaError == null;
      return SyncResult(
        ok: allOk,
        recordsOk: true,
        serverTimeMs: serverTimeMs,
        serverSeq: serverSeq,
        serverEpoch: serverEpoch,
        maxRemoteUpdatedAtMs: maxRemoteUpdatedAtMs,
        pushedContacts: localContacts.length,
        pushedTransactions: localTxs.length,
        pulledContacts: pulledContacts,
        pulledTransactions: pulledTxs,
        uploadedImages: media.uploadedImages,
        downloadedImages: media.downloadedImages,
        failedImageUploads: media.failedImageUploads,
        mediaError: media.mediaError,
        syncedContactVersions: syncedContactVersions,
        syncedTxVersions: syncedTxVersions,
        errorMessage: media.mediaError,
      );
    } on SocketException catch (e) {
      return SyncResult(
        ok: false,
        recordsOk: false,
        serverTimeMs: lastSyncMs,
        pushedContacts: 0,
        pushedTransactions: 0,
        pulledContacts: 0,
        pulledTransactions: 0,
        uploadedImages: 0,
        downloadedImages: 0,
        errorMessage: 'تعذر الاتصال بالسيرفر: ${e.message}',
      );
    } catch (e) {
      return SyncResult(
        ok: false,
        recordsOk: false,
        serverTimeMs: lastSyncMs,
        pushedContacts: 0,
        pushedTransactions: 0,
        pulledContacts: 0,
        pulledTransactions: 0,
        uploadedImages: 0,
        downloadedImages: 0,
        errorMessage: e.toString(),
      );
    }
  }
}
