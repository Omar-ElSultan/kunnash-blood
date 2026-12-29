import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/blood_engine.dart';
import '../models/ledger_models.dart';

class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(dir.path, 'kunnash_blood.db');
    _db = await openDatabase(
      dbPath,
      version: 3,
      onCreate: (db, version) async {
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
        await db.execute('''
          CREATE INDEX idx_tx_contact ON transactions(contact_id)
        ''');
        await db.execute('''
          CREATE TABLE pending_uploads (
            image_id TEXT PRIMARY KEY,
            local_path TEXT NOT NULL,
            mime TEXT NOT NULL,
            uploaded INTEGER NOT NULL DEFAULT 0
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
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
      },
    );
    return _db!;
  }

  Future<String> get imagesDirPath async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'note_images'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  Future<String> saveLocalImageCopy(String imageId, String sourcePath) async {
    final dir = await imagesDirPath;
    final ext = p.extension(sourcePath).toLowerCase();
    final safeExt = (ext == '.png' || ext == '.webp' || ext == '.jpg' || ext == '.jpeg')
        ? ext
        : '.jpg';
    final destPath = p.join(dir, '$imageId$safeExt');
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
    final dir = await imagesDirPath;
    final ext = mime.contains('png')
        ? '.png'
        : mime.contains('webp')
            ? '.webp'
            : '.jpg';
    final destPath = p.join(dir, '$imageId$ext');
    final bytes = base64Decode(dataB64);
    await File(destPath).writeAsBytes(bytes, flush: true);
    final db = await database;
    await db.update(
      'transactions',
      {'image_path': destPath},
      where: 'image_id = ?',
      whereArgs: [imageId],
    );
    await db.update(
      'contacts',
      {'avatar_image_path': destPath},
      where: 'avatar_image_id = ?',
      whereArgs: [imageId],
    );
    await db.insert(
      'pending_uploads',
      {
        'image_id': imageId,
        'local_path': destPath,
        'mime': mime,
        'uploaded': markAsUploaded ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return destPath;
  }

  Future<void> clearAllData() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('transactions');
      await txn.delete('contacts');
      await txn.delete('pending_uploads');
    });
  }

  Future<List<Map<String, dynamic>>> getPendingUploads() async {
    final db = await database;
    return db.query('pending_uploads', where: 'uploaded = 0');
  }

  Future<int> getUnsyncedCount() async {
    final db = await database;
    final cRes = await db.rawQuery('SELECT COUNT(*) AS cnt FROM contacts WHERE synced = 0');
    final tRes = await db.rawQuery('SELECT COUNT(*) AS cnt FROM transactions WHERE synced = 0');
    final pRes = await db.rawQuery('SELECT COUNT(*) AS cnt FROM pending_uploads WHERE uploaded = 0');
    final contactsCnt = (cRes.first['cnt'] as num?)?.toInt() ?? 0;
    final txsCnt = (tRes.first['cnt'] as num?)?.toInt() ?? 0;
    final pendingImgs = (pRes.first['cnt'] as num?)?.toInt() ?? 0;
    final records = contactsCnt + txsCnt;
    return records > 0 ? records : pendingImgs;
  }

  Future<void> markSyncedUpTo(int cutoffMs) async {
    final db = await database;
    await db.update(
      'contacts',
      {'synced': 1},
      where: 'synced = 0 AND updated_at_ms <= ?',
      whereArgs: [cutoffMs],
    );
    await db.update(
      'transactions',
      {'synced': 1},
      where: 'synced = 0 AND updated_at_ms <= ?',
      whereArgs: [cutoffMs],
    );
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

  Future<List<Contact>> getContactsUpdatedSince(int sinceMs) async {
    final db = await database;
    final rows = await db.query(
      'contacts',
      where: sinceMs <= 0 ? null : 'updated_at_ms > ?',
      whereArgs: sinceMs <= 0 ? null : [sinceMs],
    );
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

  Future<List<LedgerTransaction>> getTransactionsUpdatedSince(int sinceMs) async {
    final db = await database;
    final rows = await db.query(
      'transactions',
      where: sinceMs <= 0 ? null : 'updated_at_ms > ?',
      whereArgs: sinceMs <= 0 ? null : [sinceMs],
    );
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

  Future<List<ContactSummary>> buildSummaries(LedgerType type) async {
    final engine = BloodEngine.instance;
    final contacts = (await getAllContacts()).where((c) => c.ledgerType == type).toList();
    final txs = await getAllTransactions();

    final givenBy = <String, int>{};
    final recvBy = <String, int>{};
    final countBy = <String, int>{};
    final lastBy = <String, int>{};
    final unsyncedTxBy = <String, bool>{};

    for (final tx in txs) {
      countBy[tx.contactId] = (countBy[tx.contactId] ?? 0) + 1;
      if (!tx.synced) unsyncedTxBy[tx.contactId] = true;
      if (tx.direction == TxDirection.gave) {
        givenBy[tx.contactId] = (givenBy[tx.contactId] ?? 0) + tx.amountPiasters;
      } else {
        recvBy[tx.contactId] = (recvBy[tx.contactId] ?? 0) + tx.amountPiasters;
      }
      final prev = lastBy[tx.contactId] ?? 0;
      if (tx.occurredAtMs > prev) lastBy[tx.contactId] = tx.occurredAtMs;
    }

    final list = contacts.map((c) {
      final given = givenBy[c.id] ?? 0;
      final recv = recvBy[c.id] ?? 0;
      final net = engine.computeBalance(given, recv);
      final status = engine.balanceStatus(net);
      return ContactSummary(
        contact: c,
        totalGiven: given,
        totalReceived: recv,
        netBalance: net,
        balanceStatus: status,
        txCount: countBy[c.id] ?? 0,
        lastActivityMs: lastBy[c.id] ?? c.updatedAtMs,
        hasUnsyncedChanges: !c.synced || (unsyncedTxBy[c.id] ?? false),
      );
    }).toList();

    list.sort((a, b) => b.lastActivityMs.compareTo(a.lastActivityMs));
    return list;
  }
}
