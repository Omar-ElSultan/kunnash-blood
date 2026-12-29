import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../core/blood_engine.dart';
import '../models/ledger_models.dart';
import 'local_db.dart';

enum BackupImportMode { merge, replace }

class BackupImageEntry {
  const BackupImageEntry({
    required this.id,
    required this.mime,
    required this.dataB64,
  });

  final String id;
  final String mime;
  final String dataB64;

  Map<String, dynamic> toJson() => {
        'id': id,
        'mime': mime,
        'data_b64': dataB64,
      };

  factory BackupImageEntry.fromJson(Map<String, dynamic> m) {
    final idRaw = m['id'];
    final mimeRaw = m['mime'];
    final dataRaw = m['data_b64'];
    if (idRaw is! String || !isSafeAssetId(idRaw)) {
      throw const FormatException('معرّف الصورة في النسخة الاحتياطية غير صالح');
    }
    final mime = mimeRaw is String ? mimeRaw.trim().toLowerCase() : '';
    if (!LocalBackupService.allowedImageMimes.contains(mime)) {
      throw const FormatException('نوع الصورة في النسخة الاحتياطية غير مدعوم');
    }
    if (dataRaw is! String || dataRaw.trim().isEmpty) {
      throw const FormatException('بيانات الصورة في النسخة الاحتياطية غير صالحة');
    }
    return BackupImageEntry(
      id: idRaw,
      mime: mime,
      dataB64: dataRaw,
    );
  }
}

class BackupPayload {
  const BackupPayload({
    this.version = 1,
    required this.exportedAtMs,
    required this.deviceId,
    this.businessName,
    this.currency,
    required this.contacts,
    required this.transactions,
    this.images = const [],
  });

  final int version;
  final int exportedAtMs;
  final String deviceId;
  final String? businessName;
  final String? currency;
  final List<Contact> contacts;
  final List<LedgerTransaction> transactions;
  final List<BackupImageEntry> images;

  int get activeContactsCount => contacts.where((c) => !c.deleted).length;
  int get activeTransactionsCount => transactions.where((t) => !t.deleted).length;
  int get imagesCount => images.length;

  String toJsonString() {
    final map = <String, dynamic>{
      'app': 'omar_kunnash',
      'format': 'omar_kunnash_backup',
      'version': version,
      'exported_at_ms': exportedAtMs,
      'device_id': deviceId,
      'settings': {
        'business_name': businessName,
        'currency': currency,
      },
      'contacts': contacts.map((c) => c.toJson()).toList(),
      'transactions': transactions.map((t) => t.toJson()).toList(),
      'images': images.map((i) => i.toJson()).toList(),
    };
    return jsonEncode(map);
  }

  static BackupPayload parse(String rawJson) {
    if (utf8.encode(rawJson).length > LocalBackupService.maxBackupBytes) {
      throw const FormatException(
        'حجم النسخة الاحتياطية يتجاوز الحد المسموح (20 ميجابايت)',
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      throw const FormatException('ملف النسخة الاحتياطية غير صالح أو تالف');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('ملف النسخة الاحتياطية غير صالح أو تالف');
    }
    final contactsRaw = decoded['contacts'];
    final txsRaw = decoded['transactions'];
    if (contactsRaw is! List || txsRaw is! List) {
      throw const FormatException('ملف النسخة الاحتياطية غير صالح أو تالف');
    }

    final contacts = <Contact>[];
    for (final item in contactsRaw) {
      if (item is Map<String, dynamic>) {
        contacts.add(Contact.fromRemoteJson(item));
      } else if (item is Map) {
        contacts.add(Contact.fromRemoteJson(Map<String, dynamic>.from(item)));
      } else {
        throw const FormatException('عنصر جهة اتصال غير صالح في النسخة الاحتياطية');
      }
    }

    final txs = <LedgerTransaction>[];
    for (final item in txsRaw) {
      final LedgerTransaction tx;
      if (item is Map<String, dynamic>) {
        tx = LedgerTransaction.fromRemoteJson(item);
      } else if (item is Map) {
        tx = LedgerTransaction.fromRemoteJson(Map<String, dynamic>.from(item));
      } else {
        throw const FormatException('عنصر معاملة غير صالح في النسخة الاحتياطية');
      }
      if (!tx.deleted && !BloodEngine.instance.validateAmount(tx.amountPiasters)) {
        throw const FormatException('قيمة معاملة غير صالحة في النسخة الاحتياطية');
      }
      txs.add(tx);
    }

    final images = <BackupImageEntry>[];
    final imagesRaw = decoded['images'];
    if (imagesRaw != null) {
      if (imagesRaw is! List) {
        throw const FormatException('قائمة الصور في النسخة الاحتياطية غير صالحة');
      }
      for (final item in imagesRaw) {
        final Map<String, dynamic> map;
        if (item is Map<String, dynamic>) {
          map = item;
        } else if (item is Map) {
          map = Map<String, dynamic>.from(item);
        } else {
          throw const FormatException('عنصر صورة غير صالح في النسخة الاحتياطية');
        }
        images.add(BackupImageEntry.fromJson(map));
      }
    }

    String? businessName;
    String? currency;
    final settings = decoded['settings'];
    if (settings is Map) {
      final bn = settings['business_name'];
      final cur = settings['currency'];
      if (bn is String && bn.trim().isNotEmpty) businessName = bn.trim();
      if (cur is String && cur.trim().isNotEmpty) currency = cur.trim();
    }

    final exportedAtMs = (decoded['exported_at_ms'] as num?)?.toInt() ??
        (decoded['updated_at_ms'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;

    return BackupPayload(
      version: (decoded['version'] as num?)?.toInt() ?? 1,
      exportedAtMs: exportedAtMs,
      deviceId: decoded['device_id'] as String? ?? '',
      businessName: businessName,
      currency: currency,
      contacts: contacts,
      transactions: txs,
      images: images,
    );
  }
}

class BackupExportResult {
  const BackupExportResult({
    required this.cancelled,
    this.locationLabel,
    required this.contactsCount,
    required this.transactionsCount,
    required this.imagesCount,
  });

  final bool cancelled;
  final String? locationLabel;
  final int contactsCount;
  final int transactionsCount;
  final int imagesCount;
}

class BackupImportResult {
  const BackupImportResult({
    required this.importedContacts,
    required this.importedTransactions,
    required this.restoredImages,
    required this.mode,
  });

  final int importedContacts;
  final int importedTransactions;
  final int restoredImages;
  final BackupImportMode mode;
}

class LocalBackupService {
  LocalBackupService({
    LocalDatabase? db,
    Directory? tempDirOverride,
  })  : _db = db ?? LocalDatabase.instance,
        _tempDirOverride = tempDirOverride;

  static const int maxBackupBytes = 20 * 1024 * 1024;
  static const Set<String> allowedImageMimes = {
    'image/jpeg',
    'image/png',
    'image/webp',
  };
  static const MethodChannel _channel = MethodChannel('com.kunnash.blood/backup');
  static const Uuid _uuid = Uuid();

  final LocalDatabase _db;
  final Directory? _tempDirOverride;

  static String suggestedFileName(int epochMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    String two(int n) => n.toString().padLeft(2, '0');
    return 'omar_kunnash_backup_${dt.year}${two(dt.month)}${two(dt.day)}_${two(dt.hour)}${two(dt.minute)}.json';
  }

  static String _mimeForPath(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    if (ext == '.png') return 'image/png';
    if (ext == '.webp') return 'image/webp';
    return 'image/jpeg';
  }

  Future<Directory> _baseTempDir() async {
    return _tempDirOverride ?? await getTemporaryDirectory();
  }

  Future<Directory> _backupsTempDir() async {
    final temp = await _baseTempDir();
    final dir = Directory(p.join(temp.path, 'shared_backups'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  String _encodeAndCheckSize(BackupPayload payload) {
    final jsonStr = payload.toJsonString();
    if (utf8.encode(jsonStr).length > maxBackupBytes) {
      throw const FormatException(
        'حجم النسخة الاحتياطية يتجاوز الحد المسموح (20 ميجابايت)',
      );
    }
    return jsonStr;
  }

  Future<BackupPayload> buildPayload({
    required String deviceId,
    required String businessName,
    required String currency,
  }) async {
    final contacts = await _db.getAllContacts(includeDeleted: true);
    final transactions = await _db.getAllTransactions(includeDeleted: true);

    final imagePaths = <String, String>{};
    for (final c in contacts) {
      if (c.deleted) continue;
      if (c.avatarImageId.isNotEmpty && c.avatarImagePath.isNotEmpty) {
        imagePaths[c.avatarImageId] = c.avatarImagePath;
      }
    }
    for (final t in transactions) {
      if (t.deleted) continue;
      if (t.imageId.isNotEmpty && t.imagePath.isNotEmpty) {
        imagePaths[t.imageId] = t.imagePath;
      }
    }

    final images = <BackupImageEntry>[];
    for (final entry in imagePaths.entries) {
      if (!isSafeAssetId(entry.key)) continue;
      final file = File(entry.value);
      if (!await file.exists()) continue;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) continue;
      images.add(
        BackupImageEntry(
          id: entry.key,
          mime: _mimeForPath(entry.value),
          dataB64: base64Encode(bytes),
        ),
      );
    }

    return BackupPayload(
      version: 1,
      exportedAtMs: DateTime.now().millisecondsSinceEpoch,
      deviceId: deviceId,
      businessName: businessName,
      currency: currency,
      contacts: contacts,
      transactions: transactions,
      images: images,
    );
  }

  Future<BackupExportResult> saveToDevice({
    required String deviceId,
    required String businessName,
    required String currency,
  }) async {
    final payload = await buildPayload(
      deviceId: deviceId,
      businessName: businessName,
      currency: currency,
    );
    final jsonStr = _encodeAndCheckSize(payload);
    final backupsDir = await _backupsTempDir();
    final suggestedName = suggestedFileName(payload.exportedAtMs);
    final tempFile = File(p.join(backupsDir.path, suggestedName));
    await tempFile.writeAsString(jsonStr, flush: true);

    try {
      final savedName = await _channel.invokeMethod<String>(
        'saveBackupFileToDevice',
        {
          'sourcePath': tempFile.path,
          'suggestedName': suggestedName,
        },
      );
      if (savedName == null || savedName.trim().isEmpty) {
        return BackupExportResult(
          cancelled: true,
          contactsCount: payload.activeContactsCount,
          transactionsCount: payload.activeTransactionsCount,
          imagesCount: payload.imagesCount,
        );
      }
      return BackupExportResult(
        cancelled: false,
        locationLabel: savedName.trim(),
        contactsCount: payload.activeContactsCount,
        transactionsCount: payload.activeTransactionsCount,
        imagesCount: payload.imagesCount,
      );
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  Future<BackupExportResult> shareBackup({
    required String deviceId,
    required String businessName,
    required String currency,
  }) async {
    final payload = await buildPayload(
      deviceId: deviceId,
      businessName: businessName,
      currency: currency,
    );
    final jsonStr = _encodeAndCheckSize(payload);
    final backupsDir = await _backupsTempDir();
    final fileName = suggestedFileName(payload.exportedAtMs);
    final tempFile = File(p.join(backupsDir.path, fileName));
    await tempFile.writeAsString(jsonStr, flush: true);

    final activeContacts = payload.activeContactsCount;
    final activeTxs = payload.activeTransactionsCount;
    await _channel.invokeMethod<String>(
      'shareBackupFile',
      {
        'filePath': tempFile.path,
        'subject': 'نسخة احتياطية - $businessName',
        'text':
            'نسخة احتياطية كاملة من تطبيق عمر كناش ($activeContacts حساب، $activeTxs معاملة)',
      },
    );

    return BackupExportResult(
      cancelled: false,
      locationLabel: fileName,
      contactsCount: activeContacts,
      transactionsCount: activeTxs,
      imagesCount: payload.imagesCount,
    );
  }

  Future<BackupPayload?> pickAndParseBackupFile() async {
    final tempPath = await _channel.invokeMethod<String>('pickBackupFile');
    if (tempPath == null || tempPath.trim().isEmpty) return null;
    final tempFile = File(tempPath);
    try {
      if (await tempFile.length() > maxBackupBytes) {
        throw const FormatException(
          'حجم النسخة الاحتياطية يتجاوز الحد المسموح (20 ميجابايت)',
        );
      }
      final raw = await tempFile.readAsString();
      return BackupPayload.parse(raw);
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  Future<BackupImportResult> importPayload(
    BackupPayload payload, {
    required BackupImportMode mode,
    required int tombstoneNowMs,
  }) async {
    if (mode == BackupImportMode.replace) {
      final imagesDir = await _db.imagesDirPath;
      final restoreId = _uuid.v4().replaceAll('-', '');
      final stagingDir = Directory(p.join(imagesDir, '.staging', restoreId));
      final stagedEntries = <String, ({String stagedPath, String destPath, String mime})>{};

      if (payload.images.isNotEmpty) {
        await stagingDir.create(recursive: true);
      }
      try {
        for (final img in payload.images) {
          if (!isSafeAssetId(img.id)) {
            throw const FormatException('معرّف الصورة في النسخة الاحتياطية غير صالح');
          }
          if (!allowedImageMimes.contains(img.mime.toLowerCase())) {
            throw const FormatException('نوع الصورة في النسخة الاحتياطية غير مدعوم');
          }
          final ext = LocalDatabase.extensionForMime(img.mime);
          final stagedPath = p.join(stagingDir.path, '${img.id}$ext');
          final destPath = p.join(imagesDir, '${img.id}$ext');
          final normDir = p.normalize(imagesDir);
          final normDest = p.normalize(destPath);
          if (!normDest.startsWith('$normDir${p.separator}')) {
            throw const FormatException('مسار الصورة في النسخة الاحتياطية غير صالح');
          }
          final bytes = base64Decode(img.dataB64);
          await File(stagedPath).writeAsBytes(bytes, flush: true);
          stagedEntries[img.id] = (
            stagedPath: stagedPath,
            destPath: destPath,
            mime: img.mime,
          );
        }
      } catch (_) {
        if (await stagingDir.exists()) {
          await stagingDir.delete(recursive: true);
        }
        rethrow;
      }

      final dbImages = stagedEntries.map(
        (id, val) => MapEntry(id, (destPath: val.destPath, mime: val.mime)),
      );
      final removedPaths = await _db.replaceAllFromBackup(
        contacts: payload.contacts,
        transactions: payload.transactions,
        stagedImages: dbImages,
        tombstoneNowMs: tombstoneNowMs,
      );

      for (final entry in stagedEntries.values) {
        final stagedFile = File(entry.stagedPath);
        if (!await stagedFile.exists()) continue;
        try {
          await stagedFile.rename(entry.destPath);
        } on FileSystemException {
          await stagedFile.copy(entry.destPath);
          await stagedFile.delete();
        }
      }
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
      await _db.cleanupUnreferencedImages(removedPaths);

      return BackupImportResult(
        importedContacts: payload.activeContactsCount,
        importedTransactions: payload.activeTransactionsCount,
        restoredImages: stagedEntries.length,
        mode: mode,
      );
    }

    int importedContacts = 0;
    int importedTransactions = 0;
    for (final c in payload.contacts) {
      final changed = await _db.mergeRemoteContact(c, markAsSynced: false);
      if (changed && !c.deleted) importedContacts += 1;
    }
    for (final t in payload.transactions) {
      final changed = await _db.mergeRemoteTransaction(t, markAsSynced: false);
      if (changed && !t.deleted) importedTransactions += 1;
    }

    int restoredImages = 0;
    for (final img in payload.images) {
      await _db.saveDownloadedImage(
        img.id,
        img.mime,
        img.dataB64,
        markAsUploaded: false,
      );
      restoredImages += 1;
    }

    return BackupImportResult(
      importedContacts: importedContacts,
      importedTransactions: importedTransactions,
      restoredImages: restoredImages,
      mode: mode,
    );
  }

  /// Removes stale temporary files older than 24h in `shared_backups/` and
  /// `shared_receipts/`, plus staging directories older than 1h in `.staging/`.
  Future<void> cleanupStaleTempFiles() async {
    final now = DateTime.now();
    final temp = await _baseTempDir();
    final cutoffFiles = now.subtract(const Duration(hours: 24));
    for (final sub in const ['shared_backups', 'shared_receipts']) {
      final dir = Directory(p.join(temp.path, sub));
      if (!await dir.exists()) continue;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoffFiles)) {
            await entity.delete();
          }
        } catch (_) {
          // Ignore individual file errors during housekeeping.
        }
      }
    }

    final imagesDir = await _db.imagesDirPath;
    final stagingRoot = Directory(p.join(imagesDir, '.staging'));
    if (await stagingRoot.exists()) {
      final cutoffStaging = now.subtract(const Duration(hours: 1));
      await for (final entity in stagingRoot.list()) {
        if (entity is! Directory) continue;
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoffStaging)) {
            await entity.delete(recursive: true);
          }
        } catch (_) {
          // Ignore individual directory errors during housekeeping.
        }
      }
    }
  }
}
