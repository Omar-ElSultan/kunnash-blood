import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import '../core/blood_engine.dart';
import '../models/ledger_models.dart';
import 'local_db.dart';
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

/// Pure Google Drive REST v3 helper (unit-testable with MockClient).
class GoogleDriveClient {
  GoogleDriveClient({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  static const String ledgerFileName = 'kunnash_ledger_v1.json';
  static String imageFileName(String imageId) => 'kunnash_img_$imageId.json';

  final http.Client _http;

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
  })  : _db = db ?? LocalDatabase.instance,
        _client = client ?? GoogleDriveClient(),
        _googleSignInOverride = googleSignIn;

  static const List<String> _scopes = [
    'https://www.googleapis.com/auth/drive.appdata',
  ];

  final LocalDatabase _db;
  final GoogleDriveClient _client;
  final GoogleSignIn? _googleSignInOverride;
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

  Future<SyncResult> syncAll({
    required String deviceId,
    required int lastSyncMs,
    bool forceDownloadAll = false,
  }) async {
    try {
      var user = _googleSignIn.currentUser;
      user ??= await _googleSignIn.signInSilently();
      if (user == null) {
        return SyncResult(
          ok: false,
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

      final authHeaders = await user.authHeaders;
      final ledgerFileId = await _client.findFileId(
        authHeaders,
        GoogleDriveClient.ledgerFileName,
      );

      int pulledContacts = 0;
      int pulledTxs = 0;
      if (ledgerFileId != null) {
        final remoteText = await _client.downloadTextFile(authHeaders, ledgerFileId);
        if (remoteText != null && remoteText.trim().isNotEmpty) {
          final parsed = jsonDecode(remoteText) as Map<String, dynamic>;
          final remoteContacts = (parsed['contacts'] as List?) ?? const [];
          for (final item in remoteContacts) {
            if (item is Map<String, dynamic>) {
              final changed = await _db.mergeRemoteContact(Contact.fromJson(item));
              if (changed || forceDownloadAll) pulledContacts += changed ? 1 : 0;
            }
          }
          final remoteTxs = (parsed['transactions'] as List?) ?? const [];
          for (final item in remoteTxs) {
            if (item is Map<String, dynamic>) {
              final changed =
                  await _db.mergeRemoteTransaction(LedgerTransaction.fromJson(item));
              if (changed) pulledTxs += 1;
            }
          }
        }
      }

      // Upload pending local note & avatar images.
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
        final fileName = GoogleDriveClient.imageFileName(imageId);
        final existingImgId = await _client.findFileId(authHeaders, fileName);
        final payload = jsonEncode({
          'id': imageId,
          'mime': mime,
          'data_b64': base64Encode(bytes),
        });
        await _client.upsertJsonFile(
          authHeaders,
          fileName: fileName,
          jsonContent: payload,
          existingFileId: existingImgId,
        );
        await _db.markImageUploaded(imageId);
        uploadedImages += 1;
      }

      // Download any missing images referenced by transactions or contact avatars.
      int downloadedImages = 0;
      final neededIds = <String>{};
      final activeTxs = await _db.getAllTransactions();
      for (final tx in activeTxs) {
        if (tx.imageId.isEmpty) continue;
        final missing = tx.imagePath.isEmpty || !await File(tx.imagePath).exists();
        if (missing) neededIds.add(tx.imageId);
      }
      final activeContacts = await _db.getAllContacts();
      for (final c in activeContacts) {
        if (c.avatarImageId.isEmpty) continue;
        final missing =
            c.avatarImagePath.isEmpty || !await File(c.avatarImagePath).exists();
        if (missing) neededIds.add(c.avatarImageId);
      }

      for (final imageId in neededIds) {
        final fileName = GoogleDriveClient.imageFileName(imageId);
        final remoteImgFileId = await _client.findFileId(authHeaders, fileName);
        if (remoteImgFileId == null) continue;
        final imgJson = await _client.downloadTextFile(authHeaders, remoteImgFileId);
        if (imgJson == null || imgJson.trim().isEmpty) continue;
        final imgMap = jsonDecode(imgJson) as Map<String, dynamic>;
        final mime = imgMap['mime'] as String? ?? 'image/jpeg';
        final b64 = imgMap['data_b64'] as String? ?? '';
        if (b64.isEmpty) continue;
        await _db.saveDownloadedImage(imageId, mime, b64);
        downloadedImages += 1;
      }

      // Push full merged snapshot (including tombstones) back to appDataFolder.
      final allContacts = await _db.getAllContacts(includeDeleted: true);
      final allTxs = await _db.getAllTransactions(includeDeleted: true);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final snapshot = jsonEncode({
        'version': 1,
        'device_id': deviceId,
        'updated_at_ms': nowMs,
        'contacts': allContacts.map((c) => c.toJson()).toList(),
        'transactions': allTxs.map((t) => t.toJson()).toList(),
      });
      await _client.upsertJsonFile(
        authHeaders,
        fileName: GoogleDriveClient.ledgerFileName,
        jsonContent: snapshot,
        existingFileId: ledgerFileId,
      );

      // Ensure native Blood core symbol remains linked/verified during sync.
      BloodEngine.instance.engineVersion;

      return SyncResult(
        ok: true,
        serverTimeMs: nowMs,
        pushedContacts: allContacts.length,
        pushedTransactions: allTxs.length,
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
        errorMessage: 'تعذر الاتصال بجوجل درايف: ${e.message}',
      );
    } on HttpException catch (e) {
      return SyncResult(
        ok: false,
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
