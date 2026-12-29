import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import '../models/ledger_models.dart';
import 'local_db.dart';
import 'media_sync_helper.dart';
import 'sync_service.dart';

class GoogleAccountInfo {
  const GoogleAccountInfo({
    required this.email,
    required this.displayName,
    this.photoUrl,
  });

  final String email;
  final String displayName;
  final String? photoUrl;
}

class DriveFileMeta {
  const DriveFileMeta({
    required this.id,
    required this.name,
    this.modifiedTime,
  });

  final String id;
  final String name;
  final String? modifiedTime;
}

/// Pure Google Drive REST v3 helper (unit-testable with MockClient).
class GoogleDriveClient {
  GoogleDriveClient({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  static const String ledgerFileName = 'kunnash_ledger_v1.json';
  static String imageFileName(String imageId) => 'kunnash_img_$imageId.json';

  static String deviceLedgerFileName(String deviceId) {
    if (!isSafeAssetId(deviceId)) {
      throw ArgumentError.value(deviceId, 'deviceId', 'Unsafe device ID');
    }
    return 'kunnash_device_$deviceId.json';
  }

  final http.Client _http;

  Future<List<DriveFileMeta>> listAppDataFiles(
    Map<String, String> authHeaders,
  ) async {
    final results = <DriveFileMeta>[];
    String? pageToken;

    do {
      final params = <String, String>{
        'spaces': 'appDataFolder',
        'q': 'trashed = false',
        'fields': 'nextPageToken,files(id,name,modifiedTime)',
        'pageSize': '100',
      };
      if (pageToken != null && pageToken.isNotEmpty) {
        params['pageToken'] = pageToken;
      }
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files', params);
      final resp = await _http
          .get(uri, headers: authHeaders)
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        throw HttpException(
          'Drive list failed (${resp.statusCode}): ${utf8.decode(resp.bodyBytes)}',
        );
      }
      final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final files = data['files'] as List?;
      if (files != null) {
        for (final item in files) {
          if (item is Map<String, dynamic>) {
            final id = item['id'] as String?;
            final name = item['name'] as String?;
            if (id != null && id.isNotEmpty && name != null && name.isNotEmpty) {
              results.add(
                DriveFileMeta(
                  id: id,
                  name: name,
                  modifiedTime: item['modifiedTime'] as String?,
                ),
              );
            }
          }
        }
      }
      final next = data['nextPageToken'] as String?;
      pageToken = (next != null && next.isNotEmpty) ? next : null;
    } while (pageToken != null);

    return results;
  }

  Future<String?> findFileId(
    Map<String, String> authHeaders,
    String fileName,
  ) async {
    final escaped = fileName.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'spaces': 'appDataFolder',
      'q': "name = '$escaped' and trashed = false",
      'fields': 'files(id,name,modifiedTime)',
      'pageSize': '1',
    });
    final resp = await _http
        .get(uri, headers: authHeaders)
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw HttpException(
        'Drive find failed (${resp.statusCode}): ${utf8.decode(resp.bodyBytes)}',
      );
    }
    final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final files = data['files'] as List?;
    if (files == null || files.isEmpty) return null;
    final first = files.first;
    if (first is Map<String, dynamic>) {
      return first['id'] as String?;
    }
    return null;
  }

  Future<String?> downloadTextFile(
    Map<String, String> authHeaders,
    String fileId,
  ) async {
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {
      'alt': 'media',
    });
    final resp = await _http
        .get(uri, headers: authHeaders)
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode == 404) return null;
    if (resp.statusCode != 200) {
      throw HttpException(
        'Drive download failed (${resp.statusCode}): ${utf8.decode(resp.bodyBytes)}',
      );
    }
    return utf8.decode(resp.bodyBytes);
  }

  Future<String> upsertJsonFile(
    Map<String, String> authHeaders, {
    required String fileName,
    required String jsonContent,
    String? existingFileId,
  }) async {
    if (existingFileId != null && existingFileId.isNotEmpty) {
      final uri = Uri.https(
        'www.googleapis.com',
        '/upload/drive/v3/files/$existingFileId',
        {'uploadType': 'media', 'fields': 'id'},
      );
      final headers = {
        ...authHeaders,
        'Content-Type': 'application/json; charset=utf-8',
      };
      final resp = await _http
          .patch(uri, headers: headers, body: utf8.encode(jsonContent))
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw HttpException(
          'Drive update failed (${resp.statusCode}): ${utf8.decode(resp.bodyBytes)}',
        );
      }
      final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      return data['id'] as String? ?? existingFileId;
    }

    const boundary = 'kunnash_drive_boundary_v1';
    final metadata = jsonEncode({
      'name': fileName,
      'parents': ['appDataFolder'],
      'mimeType': 'application/json',
    });
    final multipartBody = '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadata\r\n'
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$jsonContent\r\n'
        '--$boundary--\r\n';
    final uri = Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
      'uploadType': 'multipart',
      'fields': 'id',
    });
    final headers = {
      ...authHeaders,
      'Content-Type': 'multipart/related; boundary=$boundary',
    };
    final resp = await _http
        .post(uri, headers: headers, body: utf8.encode(multipartBody))
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Drive create failed (${resp.statusCode}): ${utf8.decode(resp.bodyBytes)}',
      );
    }
    final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final id = data['id'] as String?;
    if (id == null || id.isEmpty) {
      throw const HttpException('Drive create response missing file id');
    }
    return id;
  }
}

class GoogleDriveSyncService {
  GoogleDriveSyncService({
    LocalDatabase? db,
    GoogleDriveClient? client,
    GoogleSignIn? googleSignIn,
    Future<Map<String, String>?> Function()? authHeadersProvider,
  })  : _db = db ?? LocalDatabase.instance,
        _client = client ?? GoogleDriveClient(),
        _googleSignInOverride = googleSignIn,
        _authHeadersProvider = authHeadersProvider;

  static const List<String> _scopes = [
    'https://www.googleapis.com/auth/drive.appdata',
  ];

  final LocalDatabase _db;
  final GoogleDriveClient _client;
  final GoogleSignIn? _googleSignInOverride;
  final Future<Map<String, String>?> Function()? _authHeadersProvider;
  GoogleSignIn? _lazySignIn;

  GoogleSignIn get _googleSignIn =>
      _googleSignInOverride ?? (_lazySignIn ??= GoogleSignIn(scopes: _scopes));

  GoogleAccountInfo? _toInfo(GoogleSignInAccount? user) {
    if (user == null) return null;
    return GoogleAccountInfo(
      email: user.email,
      displayName: (user.displayName ?? '').trim().isNotEmpty
          ? user.displayName!.trim()
          : user.email,
      photoUrl: user.photoUrl,
    );
  }

  GoogleAccountInfo? get currentAccount =>
      _toInfo(_lazySignIn?.currentUser ?? _googleSignInOverride?.currentUser);

  Future<GoogleAccountInfo?> signIn() async {
    try {
      final user = await _googleSignIn.signIn();
      return _toInfo(user);
    } on PlatformException catch (e) {
      final detail = '${e.code} ${e.message ?? ''}';
      if (detail.contains('sign_in_failed') ||
          detail.contains('ApiException: 10') ||
          detail.contains('10:')) {
        throw StateError(
          'تعذر تسجيل الدخول بحساب جوجل (خطأ إعداد OAuth/SHA-1 في Google Cloud Console). '
          'تأكد من إضافة الحزمة com.kunnash.kunnash_blood وبصمة SHA-1 وتفعيل Google Drive API.',
        );
      }
      if (detail.contains('network_error') || detail.contains('7:')) {
        throw StateError('تعذر الاتصال بخدمات جوجل. تحقق من اتصال الإنترنت.');
      }
      throw StateError('تعذر تسجيل الدخول بحساب جوجل: ${e.message ?? e.code}');
    }
  }

  Future<GoogleAccountInfo?> signInSilently() async {
    try {
      final user = await _googleSignIn.signInSilently();
      return _toInfo(user);
    } catch (_) {
      return null;
    }
  }

  Future<void> signOut() async {
    try {
      await _googleSignIn.signOut();
    } catch (_) {
      // Ignore sign-out errors on unsupported hosts.
    }
  }

  DriveFileMeta? _pickMostRecent(List<DriveFileMeta>? list) {
    if (list == null || list.isEmpty) return null;
    DriveFileMeta best = list.first;
    for (final item in list.skip(1)) {
      final a = item.modifiedTime ?? '';
      final b = best.modifiedTime ?? '';
      if (a.compareTo(b) > 0) best = item;
    }
    return best;
  }

  Future<SyncResult> syncAll({
    required String deviceId,
    required int lastSyncMs,
    bool forceDownloadAll = false,
  }) async {
    try {
      final Map<String, String>? authHeaders;
      if (_authHeadersProvider != null) {
        authHeaders = await _authHeadersProvider();
      } else {
        var user = _googleSignIn.currentUser;
        user ??= await _googleSignIn.signInSilently();
        authHeaders = user == null ? null : await user.authHeaders;
      }

      if (authHeaders == null) {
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
          errorMessage: 'يرجى تسجيل الدخول بحساب جوجل (Gmail) أولاً',
        );
      }

      // 1. List appDataFolder once (paginated) and index by filename.
      final allFiles = await _client.listAppDataFiles(authHeaders);
      final filesByName = <String, List<DriveFileMeta>>{};
      for (final f in allFiles) {
        filesByName.putIfAbsent(f.name, () => []).add(f);
      }

      final ownFileName = GoogleDriveClient.deviceLedgerFileName(deviceId);
      final localHasNoContacts = (await _db.getAllContacts(includeDeleted: true)).isEmpty;

      // 2. Download and LWW-merge all per-device ledger files plus legacy v1 seed.
      final filesToRead = <DriveFileMeta>[];
      for (final entry in filesByName.entries) {
        final name = entry.key;
        final isLegacy = name == GoogleDriveClient.ledgerFileName;
        final isDevice = name.startsWith('kunnash_device_') && name.endsWith('.json');
        if (!isLegacy && !isDevice) continue;
        if (name == ownFileName && !forceDownloadAll && !localHasNoContacts) continue;
        filesToRead.addAll(entry.value);
      }

      int pulledContacts = 0;
      int pulledTxs = 0;
      int maxRemoteUpdatedAtMs = 0;

      for (final meta in filesToRead) {
        final remoteText = await _client.downloadTextFile(authHeaders, meta.id);
        if (remoteText == null || remoteText.trim().isEmpty) continue;
        final parsed = jsonDecode(remoteText) as Map<String, dynamic>;
        final remoteContacts = (parsed['contacts'] as List?) ?? const [];
        for (final item in remoteContacts) {
          if (item is Map<String, dynamic>) {
            final remote = Contact.fromRemoteJson(item);
            maxRemoteUpdatedAtMs = math.max(maxRemoteUpdatedAtMs, remote.updatedAtMs);
            final changed = await _db.mergeRemoteContact(remote);
            if (changed) pulledContacts += 1;
          }
        }
        final remoteTxs = (parsed['transactions'] as List?) ?? const [];
        for (final item in remoteTxs) {
          if (item is Map<String, dynamic>) {
            final remote = LedgerTransaction.fromRemoteJson(item);
            maxRemoteUpdatedAtMs = math.max(maxRemoteUpdatedAtMs, remote.updatedAtMs);
            final changed = await _db.mergeRemoteTransaction(remote);
            if (changed) pulledTxs += 1;
          }
        }
      }

      // 3. Capture dirty records; upload this device's file only if dirty or missing on Drive.
      final dirtyContacts = await _db.getUnsyncedContacts();
      final dirtyTxs = await _db.getUnsyncedTransactions();
      final pushedContactVersions = <String, int>{
        for (final c in dirtyContacts) c.id: c.updatedAtMs,
      };
      final pushedTxVersions = <String, int>{
        for (final t in dirtyTxs) t.id: t.updatedAtMs,
      };

      final existingOwn = _pickMostRecent(filesByName[ownFileName]);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      int pushedContactsCount = 0;
      int pushedTxsCount = 0;
      if (dirtyContacts.isNotEmpty || dirtyTxs.isNotEmpty || existingOwn == null) {
        final allContacts = await _db.getAllContacts(includeDeleted: true);
        final allTxs = await _db.getAllTransactions(includeDeleted: true);
        final snapshot = jsonEncode({
          'version': 1,
          'device_id': deviceId,
          'updated_at_ms': nowMs,
          'contacts': allContacts.map((c) => c.toJson()).toList(),
          'transactions': allTxs.map((t) => t.toJson()).toList(),
        });
        await _client.upsertJsonFile(
          authHeaders,
          fileName: ownFileName,
          jsonContent: snapshot,
          existingFileId: existingOwn?.id,
        );
        pushedContactsCount = allContacts.length;
        pushedTxsCount = allTxs.length;
      }

      // 4. Sync image attachments using the pre-fetched Drive index (zero N+1 lookups).
      final media = await syncMediaAttachments(
        db: _db,
        upload: (imageId, mime, bytes) async {
          final fileName = GoogleDriveClient.imageFileName(imageId);
          final existingImg = _pickMostRecent(filesByName[fileName]);
          final payload = jsonEncode({
            'id': imageId,
            'mime': mime,
            'data_b64': base64Encode(bytes),
          });
          final savedId = await _client.upsertJsonFile(
            authHeaders!,
            fileName: fileName,
            jsonContent: payload,
            existingFileId: existingImg?.id,
          );
          filesByName.putIfAbsent(fileName, () => []).add(
            DriveFileMeta(id: savedId, name: fileName),
          );
          return true;
        },
        download: (imageId) async {
          final fileName = GoogleDriveClient.imageFileName(imageId);
          final remoteImg = _pickMostRecent(filesByName[fileName]);
          if (remoteImg == null) return null;
          final imgJson = await _client.downloadTextFile(authHeaders!, remoteImg.id);
          if (imgJson == null || imgJson.trim().isEmpty) return null;
          final imgMap = jsonDecode(imgJson) as Map<String, dynamic>;
          final mime = imgMap['mime'] as String? ?? 'image/jpeg';
          final b64 = imgMap['data_b64'] as String? ?? '';
          if (b64.isEmpty) return null;
          return (mime: mime, dataB64: b64);
        },
        forceDownloadMissing: forceDownloadAll,
      );

      final allOk = media.failedImageUploads == 0 && media.mediaError == null;
      return SyncResult(
        ok: allOk,
        recordsOk: true,
        serverTimeMs: nowMs,
        maxRemoteUpdatedAtMs: maxRemoteUpdatedAtMs,
        pushedContacts: pushedContactsCount,
        pushedTransactions: pushedTxsCount,
        pulledContacts: pulledContacts,
        pulledTransactions: pulledTxs,
        uploadedImages: media.uploadedImages,
        downloadedImages: media.downloadedImages,
        failedImageUploads: media.failedImageUploads,
        mediaError: media.mediaError,
        syncedContactVersions: pushedContactVersions,
        syncedTxVersions: pushedTxVersions,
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
        errorMessage: 'تعذر الاتصال بجوجل درايف: ${e.message}',
      );
    } on HttpException catch (e) {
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
        errorMessage: 'خطأ من Google Drive: ${e.message}',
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
        errorMessage: 'فشلت المزامنة مع جوجل درايف: $e',
      );
    }
  }
}
