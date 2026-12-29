import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/blood_engine.dart';
import '../models/ledger_models.dart';
import 'local_db.dart';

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
    required this.serverTimeMs,
    required this.pushedContacts,
    required this.pushedTransactions,
    required this.pulledContacts,
    required this.pulledTransactions,
    required this.uploadedImages,
    required this.downloadedImages,
    this.errorMessage,
  });

  final bool ok;
  final int serverTimeMs;
  final int pushedContacts;
  final int pushedTransactions;
  final int pulledContacts;
  final int pulledTransactions;
  final int uploadedImages;
  final int downloadedImages;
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
    required List<Contact> contacts,
    required List<LedgerTransaction> transactions,
  }) async {
    final base = _normalizeBaseUrl(serverUrl);
    final payload = {
      'device_id': deviceId,
      'since_ms': sinceMs,
      'contacts': contacts.map((c) => c.toJson()).toList(),
      'transactions': transactions.map((t) => t.toJson()).toList(),
    };
    final resp = await _http
        .post(
          Uri.parse('$base/api/sync'),
          headers: {'Content-Type': 'application/json; charset=utf-8'},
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
  }) async {
    final base = _normalizeBaseUrl(serverUrl);
    final body = jsonEncode({
      'mime': mime,
      'data_b64': base64Encode(bytes),
    });
    final resp = await _http
        .post(
          Uri.parse('$base/api/uploads/$imageId'),
          headers: {'Content-Type': 'application/json; charset=utf-8'},
          body: utf8.encode(body),
        )
        .timeout(const Duration(seconds: 30));
    return resp.statusCode >= 200 && resp.statusCode < 300;
  }

  Future<Map<String, String>?> downloadImage({
    required String serverUrl,
    required String imageId,
  }) async {
    final base = _normalizeBaseUrl(serverUrl);
    final resp = await _http
        .get(Uri.parse('$base/api/uploads/$imageId'))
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
  }) async {
    try {
      // 1. Upload pending note images first so remote devices can download them.
      final pendingUploads = await _db.getPendingUploads();
      int uploadedImages = 0;
      for (final row in pendingUploads) {
        final imageId = row['image_id'] as String;
        final localPath = row['local_path'] as String;
        final mime = row['mime'] as String? ?? 'image/jpeg';
        final file = File(localPath);
        if (!await file.exists()) {
          await _db.markImageUploaded(imageId);
          continue;
        }
        final bytes = await file.readAsBytes();
        final ok = await _client.uploadImage(
          serverUrl: serverUrl,
          imageId: imageId,
          mime: mime,
          bytes: bytes,
        );
        if (ok) {
          await _db.markImageUploaded(imageId);
          uploadedImages += 1;
        }
      }

      // 2. Push local changes (all updated since lastSyncMs) and pull remote delta.
      final localContacts = await _db.getContactsUpdatedSince(lastSyncMs);
      final localTxs = await _db.getTransactionsUpdatedSince(lastSyncMs);

      final response = await _client.pushAndPull(
        serverUrl: serverUrl,
        deviceId: deviceId,
        sinceMs: lastSyncMs,
        contacts: localContacts,
        transactions: localTxs,
      );

      final serverTimeMs = (response['server_time_ms'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;
      final remoteContactsRaw = (response['contacts'] as List?) ?? const [];
      final remoteTxsRaw = (response['transactions'] as List?) ?? const [];

      int pulledContacts = 0;
      for (final item in remoteContactsRaw) {
        if (item is Map<String, dynamic>) {
          final changed = await _db.mergeRemoteContact(Contact.fromJson(item));
          if (changed) pulledContacts += 1;
        }
      }

      int pulledTxs = 0;
      for (final item in remoteTxsRaw) {
        if (item is Map<String, dynamic>) {
          final changed = await _db.mergeRemoteTransaction(LedgerTransaction.fromJson(item));
          if (changed) pulledTxs += 1;
        }
      }

      // 3. Download any missing image attachments referenced by transactions or contact avatars.
      int downloadedImages = 0;
      final neededIds = <String>{};
      final allTxs = await _db.getAllTransactions();
      for (final tx in allTxs) {
        if (tx.imageId.isEmpty) continue;
        final needsDownload = tx.imagePath.isEmpty || !await File(tx.imagePath).exists();
        if (needsDownload) neededIds.add(tx.imageId);
      }
      final allContacts = await _db.getAllContacts();
      for (final c in allContacts) {
        if (c.avatarImageId.isEmpty) continue;
        final needsDownload =
            c.avatarImagePath.isEmpty || !await File(c.avatarImagePath).exists();
        if (needsDownload) neededIds.add(c.avatarImageId);
      }
      for (final imageId in neededIds) {
        final fetched = await _client.downloadImage(
          serverUrl: serverUrl,
          imageId: imageId,
        );
        if (fetched != null) {
          await _db.saveDownloadedImage(
            imageId,
            fetched['mime']!,
            fetched['data_b64']!,
          );
          downloadedImages += 1;
        }
      }

      // Ensure engine symbol check is exercised during sync.
      BloodEngine.instance.engineVersion;

      return SyncResult(
        ok: true,
        serverTimeMs: serverTimeMs,
        pushedContacts: localContacts.length,
        pushedTransactions: localTxs.length,
        pulledContacts: pulledContacts,
        pulledTransactions: pulledTxs,
        uploadedImages: uploadedImages,
        downloadedImages: downloadedImages,
      );
    } on SocketException catch (e) {
      return SyncResult(
        ok: false,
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
