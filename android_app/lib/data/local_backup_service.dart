import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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

  factory BackupImageEntry.fromJson(Map<String, dynamic> m) => BackupImageEntry(
        id: m['id'] as String? ?? '',
        mime: m['mime'] as String? ?? 'image/jpeg',
        dataB64: m['data_b64'] as String? ?? '',
      );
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
        contacts.add(Contact.fromJson(item));
      } else if (item is Map) {
        contacts.add(Contact.fromJson(Map<String, dynamic>.from(item)));
      }
    }

    final txs = <LedgerTransaction>[];
    for (final item in txsRaw) {
      if (item is Map<String, dynamic>) {
        txs.add(LedgerTransaction.fromJson(item));
      } else if (item is Map) {
        txs.add(LedgerTransaction.fromJson(Map<String, dynamic>.from(item)));
      }
    }

    final images = <BackupImageEntry>[];
    final imagesRaw = decoded['images'];
    if (imagesRaw is List) {
      for (final item in imagesRaw) {
        final map = item is Map<String, dynamic>
            ? item
            : (item is Map ? Map<String, dynamic>.from(item) : null);
        if (map == null) continue;
        final entry = BackupImageEntry.fromJson(map);
        if (entry.id.isNotEmpty && entry.dataB64.isNotEmpty) {
          images.add(entry);
        }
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
  LocalBackupService({LocalDatabase? db}) : _db = db ?? LocalDatabase.instance;

  static const MethodChannel _channel = MethodChannel('com.kunnash.blood/backup');
  final LocalDatabase _db;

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
    final tempDir = await getTemporaryDirectory();
    final suggestedName = suggestedFileName(payload.exportedAtMs);
    final tempFile = File(p.join(tempDir.path, suggestedName));
    await tempFile.writeAsString(payload.toJsonString(), flush: true);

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
    final tempDir = await getTemporaryDirectory();
    final fileName = suggestedFileName(payload.exportedAtMs);
    final tempFile = File(p.join(tempDir.path, fileName));
    await tempFile.writeAsString(payload.toJsonString(), flush: true);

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
  }) async {
    int importedContacts = 0;
    int importedTransactions = 0;

    if (mode == BackupImportMode.replace) {
      await _db.clearAllData();
      for (final c in payload.contacts) {
        await _db.upsertContact(c.copyWith(synced: false));
        if (!c.deleted) importedContacts += 1;
      }
      for (final t in payload.transactions) {
        await _db.upsertTransaction(t.copyWith(synced: false));
        if (!t.deleted) importedTransactions += 1;
      }
    } else {
      for (final c in payload.contacts) {
        final changed = await _db.mergeRemoteContact(c, markAsSynced: false);
        if (changed && !c.deleted) importedContacts += 1;
      }
      for (final t in payload.transactions) {
        final changed = await _db.mergeRemoteTransaction(t, markAsSynced: false);
        if (changed && !t.deleted) importedTransactions += 1;
      }
    }

    int restoredImages = 0;
    for (final img in payload.images) {
      if (img.id.isEmpty || img.dataB64.isEmpty) continue;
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
}
