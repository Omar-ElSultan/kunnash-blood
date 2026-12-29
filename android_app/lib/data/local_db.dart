import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/blood_engine.dart';
import '../models/ledger_models.dart';

class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();

  @visibleForTesting
  LocalDatabase.forTesting(Database db, {required String imagesDir})
      : _db = db,
        _imagesDirOverride = imagesDir;

  Database? _db;
  String? _imagesDirOverride;

  static Future<void> createSchemaV4(Database db) async {
    await db.execute('''
      CREATE TABLE contacts (
        id TEXT PRIMARY KEY,
        ledger_type TEXT NOT NULL,
        name TEXT NOT NULL,
        phone TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0,
        avatar_preset TEXT NOT NULL DEFAULT '',
        avatar_image_id TEXT NOT NULL DEFAULT '',
        avatar_image_path TEXT NOT NULL DEFAULT '',
        synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE transactions (
        id TEXT PRIMARY KEY,
        contact_id TEXT NOT NULL,
        direction TEXT NOT NULL,
        amount_piasters INTEGER NOT NULL,
        note TEXT NOT NULL,
        image_id TEXT NOT NULL,
        image_path TEXT NOT NULL,
        occurred_at_ms INTEGER NOT NULL,
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0,
        synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tx_contact_deleted ON transactions(contact_id, deleted)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tx_synced ON transactions(synced)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_contacts_ledger_deleted ON contacts(ledger_type, deleted)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_contacts_synced ON contacts(synced)',
    );
    await db.execute('''
      CREATE TABLE pending_uploads (
        image_id TEXT PRIMARY KEY,
        local_path TEXT NOT NULL,
        mime TEXT NOT NULL,
        uploaded INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  static Future<void> upgradeSchema(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute(
        "ALTER TABLE contacts ADD COLUMN avatar_preset TEXT NOT NULL DEFAULT ''",
      );
      await db.execute(
        "ALTER TABLE contacts ADD COLUMN avatar_image_id TEXT NOT NULL DEFAULT ''",
      );
      await db.execute(
        "ALTER TABLE contacts ADD COLUMN avatar_image_path TEXT NOT NULL DEFAULT ''",
      );
    }
    if (oldVersion < 3) {
      await db.execute(
        'ALTER TABLE contacts ADD COLUMN synced INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE transactions ADD COLUMN synced INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 4) {
      await db.execute('DROP INDEX IF EXISTS idx_tx_contact');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_tx_contact_deleted ON transactions(contact_id, deleted)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_tx_synced ON transactions(synced)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_contacts_ledger_deleted ON contacts(ledger_type, deleted)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_contacts_synced ON contacts(synced)',
      );
    }
  }

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'kunnash_blood.db');
    _db = await openDatabase(
      dbPath,
      version: 4,
      onOpen: (db) async {
        if (db.path != ':memory:' && db.path.isNotEmpty) {
          await db.execute('PRAGMA journal_mode=WAL');
        }
      },
      onCreate: (db, version) => createSchemaV4(db),
      onUpgrade: upgradeSchema,
    );
    return _db!;
  }

  Future<String> get imagesDirPath async {
    final override = _imagesDirOverride;
    if (override != null) {
      final dir = Directory(override);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir.path;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'note_images'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  bool _isPathInsideDir(String targetPath, String dirPath) {
    final normDir = p.normalize(dirPath);
    final normTarget = p.normalize(targetPath);
    return normTarget.startsWith('$normDir${p.separator}');
  }

  static String extensionForMime(String mime) {
    if (mime.contains('png')) return '.png';
    if (mime.contains('webp')) return '.webp';
    return '.jpg';
  }

  Future<String> saveLocalImageCopy(String imageId, String sourcePath) async {
    if (!isSafeAssetId(imageId)) {
      throw ArgumentError.value(imageId, 'imageId', 'Unsafe image ID');
    }
    final dir = await imagesDirPath;
    final ext = p.extension(sourcePath).toLowerCase();
    final safeExt = (ext == '.png' || ext == '.webp' || ext == '.jpg' || ext == '.jpeg')
        ? ext
        : '.jpg';
    final destPath = p.join(dir, '$imageId$safeExt');
    if (!_isPathInsideDir(destPath, dir)) {
      throw ArgumentError.value(imageId, 'imageId', 'Unsafe image destination path');
    }
    await File(sourcePath).copy(destPath);
    final mime = safeExt == '.png'
        ? 'image/png'
        : safeExt == '.webp'
            ? 'image/webp'
            : 'image/jpeg';
    final db = await database;
    await db.insert(
      'pending_uploads',
      {
        'image_id': imageId,
        'local_path': destPath,
        'mime': mime,
        'uploaded': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return destPath;
  }

  Future<String> saveDownloadedImage(
    String imageId,
    String mime,
    String dataB64, {
    bool markAsUploaded = true,
  }) async {
    if (!isSafeAssetId(imageId)) {
      throw ArgumentError.value(imageId, 'imageId', 'Unsafe image ID');
    }
    final dir = await imagesDirPath;
    final ext = extensionForMime(mime);
    final destPath = p.join(dir, '$imageId$ext');
    if (!_isPathInsideDir(destPath, dir)) {
      throw ArgumentError.value(imageId, 'imageId', 'Unsafe image destination path');
    }
    final bytes = base64Decode(dataB64);
    await File(destPath).writeAsBytes(bytes, flush: true);
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'transactions',
        {'image_path': destPath},
        where: 'image_id = ?',
        whereArgs: [imageId],
      );
      await txn.update(
        'contacts',
        {'avatar_image_path': destPath},
        where: 'avatar_image_id = ?',
        whereArgs: [imageId],
      );
      await txn.insert(
        'pending_uploads',
        {
          'image_id': imageId,
          'local_path': destPath,
          'mime': mime,
          'uploaded': markAsUploaded ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    return destPath;
  }

  Future<List<Map<String, dynamic>>> getPendingUploads() async {
    final db = await database;
    return db.query('pending_uploads', where: 'uploaded = 0');
  }

  Future<void> deletePendingUpload(String imageId) async {
    final db = await database;
    await db.delete(
      'pending_uploads',
      where: 'image_id = ?',
      whereArgs: [imageId],
    );
  }

  Future<bool> isImageReferencedByActiveRecord(String imageId) async {
    if (imageId.isEmpty) return false;
    final db = await database;
    final cRes = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM contacts WHERE avatar_image_id = ? AND deleted = 0',
      [imageId],
    );
    if (((cRes.first['cnt'] as num?)?.toInt() ?? 0) > 0) return true;
    final tRes = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM transactions WHERE image_id = ? AND deleted = 0',
      [imageId],
    );
    return ((tRes.first['cnt'] as num?)?.toInt() ?? 0) > 0;
  }

  Future<int> getUnsyncedCount() async {
    final db = await database;
    final cRes = await db.rawQuery('SELECT COUNT(*) AS cnt FROM contacts WHERE synced = 0');
    final tRes = await db.rawQuery('SELECT COUNT(*) AS cnt FROM transactions WHERE synced = 0');
    final pRes = await db.rawQuery('SELECT COUNT(*) AS cnt FROM pending_uploads WHERE uploaded = 0');
    final contactsCnt = (cRes.first['cnt'] as num?)?.toInt() ?? 0;
    final txsCnt = (tRes.first['cnt'] as num?)?.toInt() ?? 0;
    final pendingImgs = (pRes.first['cnt'] as num?)?.toInt() ?? 0;
    return contactsCnt + txsCnt + pendingImgs;
  }

  Future<void> markRecordsSynced({
    required Map<String, int> contactVersions,
    required Map<String, int> txVersions,
  }) async {
    if (contactVersions.isEmpty && txVersions.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      for (final entry in contactVersions.entries) {
        await txn.update(
          'contacts',
          {'synced': 1},
          where: 'id = ? AND updated_at_ms = ?',
          whereArgs: [entry.key, entry.value],
        );
      }
      for (final entry in txVersions.entries) {
        await txn.update(
          'transactions',
          {'synced': 1},
          where: 'id = ? AND updated_at_ms = ?',
          whereArgs: [entry.key, entry.value],
        );
      }
    });
  }

  Future<void> markImageUploaded(String imageId) async {
    final db = await database;
    await db.update(
      'pending_uploads',
      {'uploaded': 1},
      where: 'image_id = ?',
      whereArgs: [imageId],
    );
  }

  Future<List<Contact>> getAllContacts({bool includeDeleted = false}) async {
    final db = await database;
    final rows = await db.query(
      'contacts',
      where: includeDeleted ? null : 'deleted = 0',
      orderBy: 'updated_at_ms DESC',
    );
    return rows.map(Contact.fromDbMap).toList();
  }

  Future<List<Contact>> getUnsyncedContacts() async {
    final db = await database;
    final rows = await db.query('contacts', where: 'synced = 0');
    return rows.map(Contact.fromDbMap).toList();
  }

  Future<Contact?> getContactById(String id) async {
    final db = await database;
    final rows = await db.query('contacts', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return Contact.fromDbMap(rows.first);
  }

  Future<void> upsertContact(Contact contact) async {
    final db = await database;
    await db.insert(
      'contacts',
      contact.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> mergeRemoteContact(
    Contact remote, {
    bool markAsSynced = true,
  }) async {
    final existing = await getContactById(remote.id);
    if (existing == null) {
      await upsertContact(remote.copyWith(synced: markAsSynced));
      return true;
    }
    final winner = BloodEngine.instance.lwwWinner(
      localUpdatedMs: existing.updatedAtMs,
      remoteUpdatedMs: remote.updatedAtMs,
      localDeleted: existing.deleted,
      remoteDeleted: remote.deleted,
    );
    if (winner == 2) {
      final preservedAvatarPath = (remote.avatarImageId.isNotEmpty &&
              remote.avatarImageId == existing.avatarImageId)
          ? existing.avatarImagePath
          : remote.avatarImagePath;
      await upsertContact(
        remote.copyWith(avatarImagePath: preservedAvatarPath, synced: markAsSynced),
      );
      return true;
    }
    return false;
  }

  Future<List<LedgerTransaction>> getAllTransactions({bool includeDeleted = false}) async {
    final db = await database;
    final rows = await db.query(
      'transactions',
      where: includeDeleted ? null : 'deleted = 0',
      orderBy: 'occurred_at_ms DESC, created_at_ms DESC',
    );
    return rows.map(LedgerTransaction.fromDbMap).toList();
  }

  Future<List<LedgerTransaction>> getUnsyncedTransactions() async {
    final db = await database;
    final rows = await db.query('transactions', where: 'synced = 0');
    return rows.map(LedgerTransaction.fromDbMap).toList();
  }

  Future<List<LedgerTransaction>> getTransactionsForContact(String contactId) async {
    final db = await database;
    final rows = await db.query(
      'transactions',
      where: 'contact_id = ? AND deleted = 0',
      whereArgs: [contactId],
      orderBy: 'occurred_at_ms DESC, created_at_ms DESC',
    );
    return rows.map(LedgerTransaction.fromDbMap).toList();
  }

  Future<LedgerTransaction?> getTransactionById(String id) async {
    final db = await database;
    final rows = await db.query('transactions', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return LedgerTransaction.fromDbMap(rows.first);
  }

  Future<void> upsertTransaction(LedgerTransaction tx) async {
    final db = await database;
    await db.insert(
      'transactions',
      tx.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> mergeRemoteTransaction(
    LedgerTransaction remote, {
    bool markAsSynced = true,
  }) async {
    final existing = await getTransactionById(remote.id);
    if (existing == null) {
      await upsertTransaction(remote.copyWith(synced: markAsSynced));
      return true;
    }
    final winner = BloodEngine.instance.lwwWinner(
      localUpdatedMs: existing.updatedAtMs,
      remoteUpdatedMs: remote.updatedAtMs,
      localDeleted: existing.deleted,
      remoteDeleted: remote.deleted,
    );
    if (winner == 2) {
      // Preserve local cached image path when the remote record keeps the same image_id.
      final preservedPath = (remote.imageId.isNotEmpty && remote.imageId == existing.imageId)
          ? existing.imagePath
          : remote.imagePath;
      await upsertTransaction(
        remote.copyWith(imagePath: preservedPath, synced: markAsSynced),
      );
      return true;
    }
    return false;
  }

  /// Atomically tombstones a contact and all of its active transactions.
  /// Returns candidate local image file paths for post-commit cleanup.
  Future<List<String>> deleteContactCascade(Contact contact, int nowMs) async {
    final db = await database;
    final candidatePaths = <String>{};
    final imageIds = <String>{};

    await db.transaction((txn) async {
      final cRows = await txn.query(
        'contacts',
        columns: ['avatar_image_id', 'avatar_image_path'],
        where: 'id = ?',
        whereArgs: [contact.id],
      );
      for (final row in cRows) {
        final id = row['avatar_image_id'] as String? ?? '';
        final path = row['avatar_image_path'] as String? ?? '';
        if (id.isNotEmpty) imageIds.add(id);
        if (path.isNotEmpty) candidatePaths.add(path);
      }
      if (contact.avatarImageId.isNotEmpty) imageIds.add(contact.avatarImageId);
      if (contact.avatarImagePath.isNotEmpty) candidatePaths.add(contact.avatarImagePath);

      final tRows = await txn.query(
        'transactions',
        columns: ['image_id', 'image_path'],
        where: 'contact_id = ? AND deleted = 0',
        whereArgs: [contact.id],
      );
      for (final row in tRows) {
        final id = row['image_id'] as String? ?? '';
        final path = row['image_path'] as String? ?? '';
        if (id.isNotEmpty) imageIds.add(id);
        if (path.isNotEmpty) candidatePaths.add(path);
      }

      await txn.update(
        'contacts',
        {
          'deleted': 1,
          'avatar_image_id': '',
          'avatar_image_path': '',
          'updated_at_ms': nowMs,
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [contact.id],
      );
      await txn.update(
        'transactions',
        {
          'deleted': 1,
          'image_id': '',
          'image_path': '',
          'updated_at_ms': nowMs,
          'synced': 0,
        },
        where: 'contact_id = ? AND deleted = 0',
        whereArgs: [contact.id],
      );
      for (final id in imageIds) {
        await txn.delete(
          'pending_uploads',
          where: 'image_id = ? AND uploaded = 0',
          whereArgs: [id],
        );
      }
    });

    return candidatePaths.toList();
  }

  /// Atomically tombstones a single transaction and removes its unuploaded queue row.
  Future<List<String>> tombstoneTransaction(LedgerTransaction tx, int nowMs) async {
    final db = await database;
    final candidatePaths = <String>{};
    final imageIds = <String>{};

    await db.transaction((txn) async {
      final rows = await txn.query(
        'transactions',
        columns: ['image_id', 'image_path'],
        where: 'id = ?',
        whereArgs: [tx.id],
      );
      for (final row in rows) {
        final id = row['image_id'] as String? ?? '';
        final path = row['image_path'] as String? ?? '';
        if (id.isNotEmpty) imageIds.add(id);
        if (path.isNotEmpty) candidatePaths.add(path);
      }
      if (tx.imageId.isNotEmpty) imageIds.add(tx.imageId);
      if (tx.imagePath.isNotEmpty) candidatePaths.add(tx.imagePath);

      await txn.update(
        'transactions',
        {
          'deleted': 1,
          'image_id': '',
          'image_path': '',
          'updated_at_ms': nowMs,
          'synced': 0,
        },
        where: 'id = ?',
        whereArgs: [tx.id],
      );
      for (final id in imageIds) {
        await txn.delete(
          'pending_uploads',
          where: 'image_id = ? AND uploaded = 0',
          whereArgs: [id],
        );
      }
    });

    return candidatePaths.toList();
  }

  /// Atomically replaces ledger records from a validated backup payload,
  /// converting omitted prior records into tombstones so cloud sync does not
  /// resurrect deleted rows.
  Future<List<String>> replaceAllFromBackup({
    required List<Contact> contacts,
    required List<LedgerTransaction> transactions,
    required Map<String, ({String destPath, String mime})> stagedImages,
    required int tombstoneNowMs,
  }) async {
    final db = await database;
    final removedCandidates = <String>{};

    await db.transaction((txn) async {
      final prevContacts = await txn.query(
        'contacts',
        columns: ['id', 'deleted', 'avatar_image_path'],
      );
      final prevTxs = await txn.query(
        'transactions',
        columns: ['id', 'deleted', 'image_path'],
      );

      final incomingContactIds = contacts.map((c) => c.id).toSet();
      final incomingTxIds = transactions.map((t) => t.id).toSet();

      for (final row in prevContacts) {
        final path = row['avatar_image_path'] as String? ?? '';
        if (path.isNotEmpty) removedCandidates.add(path);
        final id = row['id'] as String;
        final deleted = ((row['deleted'] as num?)?.toInt() ?? 0) != 0;
        if (!deleted && !incomingContactIds.contains(id)) {
          await txn.update(
            'contacts',
            {
              'deleted': 1,
              'avatar_image_id': '',
              'avatar_image_path': '',
              'updated_at_ms': tombstoneNowMs,
              'synced': 0,
            },
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      for (final row in prevTxs) {
        final path = row['image_path'] as String? ?? '';
        if (path.isNotEmpty) removedCandidates.add(path);
        final id = row['id'] as String;
        final deleted = ((row['deleted'] as num?)?.toInt() ?? 0) != 0;
        if (!deleted && !incomingTxIds.contains(id)) {
          await txn.update(
            'transactions',
            {
              'deleted': 1,
              'image_id': '',
              'image_path': '',
              'updated_at_ms': tombstoneNowMs,
              'synced': 0,
            },
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      await txn.delete('pending_uploads');

      final survivingPaths = <String>{};
      for (final c in contacts) {
        final nextPath = (!c.deleted && c.avatarImageId.isNotEmpty)
            ? (stagedImages[c.avatarImageId]?.destPath ?? '')
            : '';
        if (nextPath.isNotEmpty) survivingPaths.add(nextPath);
        await txn.insert(
          'contacts',
          c.copyWith(avatarImagePath: nextPath, synced: false).toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final t in transactions) {
        final nextPath = (!t.deleted && t.imageId.isNotEmpty)
            ? (stagedImages[t.imageId]?.destPath ?? '')
            : '';
        if (nextPath.isNotEmpty) survivingPaths.add(nextPath);
        await txn.insert(
          'transactions',
          t.copyWith(imagePath: nextPath, synced: false).toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final entry in stagedImages.entries) {
        survivingPaths.add(entry.value.destPath);
        await txn.insert(
          'pending_uploads',
          {
            'image_id': entry.key,
            'local_path': entry.value.destPath,
            'mime': entry.value.mime,
            'uploaded': 0,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      removedCandidates.removeAll(survivingPaths);
    });

    return removedCandidates.toList();
  }

  /// Deletes candidate local files inside `note_images/` that are no longer
  /// referenced by any contact, transaction, or pending upload row.
  Future<void> cleanupUnreferencedImages(Iterable<String> candidatePaths) async {
    final cleaned = candidatePaths.where((s) => s.isNotEmpty).toSet();
    if (cleaned.isEmpty) return;

    final dir = await imagesDirPath;
    final db = await database;

    final referenced = <String>{};
    final cRows = await db.rawQuery(
      "SELECT avatar_image_path AS path FROM contacts WHERE avatar_image_path != ''",
    );
    for (final row in cRows) {
      final path = row['path'] as String? ?? '';
      if (path.isNotEmpty) referenced.add(p.normalize(path));
    }
    final tRows = await db.rawQuery(
      "SELECT image_path AS path FROM transactions WHERE image_path != ''",
    );
    for (final row in tRows) {
      final path = row['path'] as String? ?? '';
      if (path.isNotEmpty) referenced.add(p.normalize(path));
    }
    final pRows = await db.rawQuery(
      "SELECT local_path AS path FROM pending_uploads WHERE local_path != ''",
    );
    for (final row in pRows) {
      final path = row['path'] as String? ?? '';
      if (path.isNotEmpty) referenced.add(p.normalize(path));
    }

    for (final candidate in cleaned) {
      final norm = p.normalize(candidate);
      if (!_isPathInsideDir(norm, dir)) continue;
      if (referenced.contains(norm)) continue;
      try {
        final file = File(norm);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        // Ignore transient cleanup failures.
      }
    }
  }

  /// Computes summaries for both customer and supplier ledgers in one SQL query.
  Future<Map<LedgerType, List<ContactSummary>>> buildAllSummaries() async {
    final engine = BloodEngine.instance;
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        c.id, c.ledger_type, c.name, c.phone, c.created_at_ms, c.updated_at_ms,
        c.deleted, c.avatar_preset, c.avatar_image_id, c.avatar_image_path, c.synced,
        COALESCE(SUM(CASE WHEN t.direction = 'gave' THEN t.amount_piasters ELSE 0 END), 0) AS total_given,
        COALESCE(SUM(CASE WHEN t.direction = 'took' THEN t.amount_piasters ELSE 0 END), 0) AS total_received,
        COUNT(t.id) AS tx_count,
        COALESCE(MAX(NULLIF(t.occurred_at_ms, 0)), c.updated_at_ms) AS last_activity_ms,
        MAX(CASE WHEN t.id IS NOT NULL AND t.synced = 0 THEN 1 ELSE 0 END) AS has_unsynced_tx
      FROM contacts c
      LEFT JOIN transactions t ON t.contact_id = c.id AND t.deleted = 0
      WHERE c.deleted = 0
      GROUP BY c.id
    ''');

    final grouped = <LedgerType, List<ContactSummary>>{
      LedgerType.customer: [],
      LedgerType.supplier: [],
    };

    for (final row in rows) {
      final contact = Contact.fromDbMap(row);
      final given = (row['total_given'] as num?)?.toInt() ?? 0;
      final recv = (row['total_received'] as num?)?.toInt() ?? 0;
      final txCount = (row['tx_count'] as num?)?.toInt() ?? 0;
      final lastActivityMs = (row['last_activity_ms'] as num?)?.toInt() ?? contact.updatedAtMs;
      final hasUnsyncedTx = ((row['has_unsynced_tx'] as num?)?.toInt() ?? 0) != 0;
      final net = engine.computeBalance(given, recv);
      final status = engine.balanceStatus(net);
      grouped[contact.ledgerType]!.add(
        ContactSummary(
          contact: contact,
          totalGiven: given,
          totalReceived: recv,
          netBalance: net,
          balanceStatus: status,
          txCount: txCount,
          lastActivityMs: lastActivityMs,
          hasUnsyncedChanges: !contact.synced || hasUnsyncedTx,
        ),
      );
    }

    for (final list in grouped.values) {
      list.sort((a, b) => b.lastActivityMs.compareTo(a.lastActivityMs));
    }
    return grouped;
  }

  Future<List<ContactSummary>> buildSummaries(LedgerType type) async {
    return (await buildAllSummaries())[type] ?? const [];
  }
}
