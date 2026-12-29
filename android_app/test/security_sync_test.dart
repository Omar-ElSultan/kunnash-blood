import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kunnash_blood/core/blood_engine.dart';
import 'package:kunnash_blood/data/google_drive_sync.dart';
import 'package:kunnash_blood/data/local_backup_service.dart';
import 'package:kunnash_blood/data/local_db.dart';
import 'package:kunnash_blood/data/sync_service.dart';
import 'package:kunnash_blood/domain/ports.dart';
import 'package:kunnash_blood/models/ledger_models.dart';
import 'package:kunnash_blood/state/ledger_controller.dart';
import 'package:kunnash_blood/ui/contact_detail_screen.dart';
import 'package:kunnash_blood/ui/home_screen.dart';
import 'package:kunnash_blood/ui/theme.dart';
import 'package:kunnash_blood/ui/whatsapp_receipt_sheet.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Widget _wrapRtl(Widget child) {
  return MaterialApp(
    theme: buildKunnashTheme(),
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Directionality(textDirection: TextDirection.rtl, child: child),
  );
}

class _FakeBloodServerPort implements BloodServerSyncPort {
  _FakeBloodServerPort(this._handler);

  final Future<SyncResult> Function({
    required String serverUrl,
    required String deviceId,
    required int lastSyncMs,
    required int lastSyncSeq,
    required String authToken,
    required String expectedServerEpoch,
  }) _handler;

  int syncCalls = 0;
  final List<int> seenSinceSeqs = [];
  final List<String> seenEpochs = [];
  final List<String> seenTokens = [];

  @override
  Future<bool> testConnection(String serverUrl) async => true;

  @override
  Future<SyncResult> syncAll({
    required String serverUrl,
    required String deviceId,
    required int lastSyncMs,
    required int lastSyncSeq,
    required String authToken,
    required String expectedServerEpoch,
  }) {
    syncCalls += 1;
    seenSinceSeqs.add(lastSyncSeq);
    seenEpochs.add(expectedServerEpoch);
    seenTokens.add(authToken);
    return _handler(
      serverUrl: serverUrl,
      deviceId: deviceId,
      lastSyncMs: lastSyncMs,
      lastSyncSeq: lastSyncSeq,
      authToken: authToken,
      expectedServerEpoch: expectedServerEpoch,
    );
  }
}

class _FakeGoogleDrivePort implements GoogleDriveSyncPort {
  GoogleAccountInfo? account;
  SyncResult? nextResult;
  int syncCalls = 0;

  @override
  GoogleAccountInfo? get currentAccount => account;

  @override
  Future<GoogleAccountInfo?> signIn() async => account;

  @override
  Future<GoogleAccountInfo?> signInSilently() async => account;

  @override
  Future<void> signOut() async {
    account = null;
  }

  @override
  Future<SyncResult> syncAll({
    required String deviceId,
    required int lastSyncMs,
    bool forceDownloadAll = false,
  }) async {
    syncCalls += 1;
    return nextResult ??
        SyncResult(
          ok: true,
          serverTimeMs: DateTime.now().millisecondsSinceEpoch,
          pushedContacts: 0,
          pushedTransactions: 0,
          pulledContacts: 0,
          pulledTransactions: 0,
          uploadedImages: 0,
          downloadedImages: 0,
        );
  }
}

class _FakeBackupGateway implements BackupGateway {
  int cleanupCalls = 0;
  int? lastTombstoneMs;

  @override
  Future<void> cleanupStaleTempFiles() async {
    cleanupCalls += 1;
  }

  @override
  Future<BackupImportResult> importPayload(
    BackupPayload payload, {
    required BackupImportMode mode,
    required int tombstoneNowMs,
  }) async {
    lastTombstoneMs = tombstoneNowMs;
    return BackupImportResult(
      importedContacts: payload.activeContactsCount,
      importedTransactions: payload.activeTransactionsCount,
      restoredImages: payload.imagesCount,
      mode: mode,
    );
  }

  @override
  Future<BackupPayload?> pickAndParseBackupFile() async => null;

  @override
  Future<BackupExportResult> saveToDevice({
    required String deviceId,
    required String businessName,
    required String currency,
  }) async =>
      const BackupExportResult(
        cancelled: false,
        locationLabel: 'mock.json',
        contactsCount: 0,
        transactionsCount: 0,
        imagesCount: 0,
      );

  @override
  Future<BackupExportResult> shareBackup({
    required String deviceId,
    required String businessName,
    required String currency,
  }) async =>
      const BackupExportResult(
        cancelled: false,
        locationLabel: 'mock.json',
        contactsCount: 0,
        transactionsCount: 0,
        imagesCount: 0,
      );
}

Future<({Database db, LocalDatabase localDb, Directory tempDir})> _openTempDb() async {
  sqfliteFfiInit();
  final tempDir = await Directory.systemTemp.createTemp('kunnash_db_test_');
  final imagesDir = Directory(p.join(tempDir.path, 'note_images'));
  await imagesDir.create(recursive: true);
  final dbPath = p.join(tempDir.path, 'test.db');
  final db = await databaseFactoryFfi.openDatabase(
    dbPath,
    options: OpenDatabaseOptions(
      version: 4,
      onCreate: (db, version) => LocalDatabase.createSchemaV4(db),
      onUpgrade: LocalDatabase.upgradeSchema,
    ),
  );
  return (
    db: db,
    localDb: LocalDatabase.forTesting(db, imagesDir: imagesDir.path),
    tempDir: tempDir,
  );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('Core Parity Fixture', () {
    test('fixtures/core_parity.json matches BloodEngine and isSafeAssetId', () async {
      final fixtureFile = File(p.join('..', 'fixtures', 'core_parity.json'));
      final data = jsonDecode(await fixtureFile.readAsString()) as Map<String, dynamic>;
      final engine = BloodEngine.instance;

      for (final item in data['validate_amount'] as List) {
        final m = item as Map<String, dynamic>;
        expect(
          engine.validateAmount((m['amount'] as num).toInt()),
          m['expected'] as bool,
          reason: 'validate_amount(${m['amount']})',
        );
      }
      for (final item in data['lww_winner'] as List) {
        final m = item as Map<String, dynamic>;
        expect(
          engine.lwwWinner(
            localUpdatedMs: (m['local_ms'] as num).toInt(),
            remoteUpdatedMs: (m['remote_ms'] as num).toInt(),
            localDeleted: m['local_deleted'] as bool,
            remoteDeleted: m['remote_deleted'] as bool,
          ),
          (m['expected'] as num).toInt(),
        );
      }
      for (final item in data['is_safe_asset_id'] as List) {
        final m = item as Map<String, dynamic>;
        expect(
          isSafeAssetId(m['id'] as String),
          m['expected'] as bool,
          reason: 'is_safe_asset_id(${m['id']})',
        );
      }
    });
  });

  group('Remote JSON Deserialization Hardening', () {
    test('Contact.fromRemoteJson strips local paths, forces unsynced, rejects bad input', () {
      final c = Contact.fromRemoteJson({
        'id': 'c_1',
        'ledger_type': 'supplier',
        'name': 'علي',
        'phone': '0100',
        'avatar_image_id': 'av_safe-123',
        'avatar_image_path': '/etc/passwd',
        'synced': 1,
      });
      expect(c.avatarImagePath, '');
      expect(c.synced, false);

      expect(() => Contact.fromRemoteJson({'id': '   '}), throwsFormatException);
      expect(() => Contact.fromRemoteJson({'id': 123}), throwsFormatException);
      expect(
        () => Contact.fromRemoteJson({'id': 'c_1', 'ledger_type': 'invalid'}),
        throwsFormatException,
      );
      expect(
        () => Contact.fromRemoteJson({'id': 'c_1', 'avatar_image_id': '../escape'}),
        throwsFormatException,
      );
      expect(
        () => Contact.fromRemoteJson({'id': 'c_1', 'avatar_image_id': 99}),
        throwsFormatException,
      );
    });

    test('LedgerTransaction.fromRemoteJson strips local paths, forces unsynced, rejects bad input', () {
      final tx = LedgerTransaction.fromRemoteJson({
        'id': 't_1',
        'contact_id': 'c_1',
        'direction': 'took',
        'amount_piasters': 5000,
        'image_id': 'img_ok-1',
        'image_path': '/secret/file.png',
        'synced': true,
      });
      expect(tx.imagePath, '');
      expect(tx.synced, false);

      expect(
        () => LedgerTransaction.fromRemoteJson({'id': '', 'contact_id': 'c_1'}),
        throwsFormatException,
      );
      expect(
        () => LedgerTransaction.fromRemoteJson({'id': 't_1', 'contact_id': '  '}),
        throwsFormatException,
      );
      expect(
        () => LedgerTransaction.fromRemoteJson({
          'id': 't_1',
          'contact_id': 'c_1',
          'direction': 'bad',
        }),
        throwsFormatException,
      );
      expect(
        () => LedgerTransaction.fromRemoteJson({
          'id': 't_1',
          'contact_id': 'c_1',
          'image_id': 'a/b',
        }),
        throwsFormatException,
      );
    });
  });

  group('Real SQLite LocalDatabase Tests', () {
    test('v3-to-v4 migration drops idx_tx_contact and creates four new indexes', () async {
      final tempDir = await Directory.systemTemp.createTemp('kunnash_mig_');
      final dbPath = p.join(tempDir.path, 'v3.db');
      final db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 3,
          onCreate: (db, _) async {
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
            await db.execute('CREATE INDEX idx_tx_contact ON transactions(contact_id)');
            await db.execute('''
              CREATE TABLE pending_uploads (
                image_id TEXT PRIMARY KEY,
                local_path TEXT NOT NULL,
                mime TEXT NOT NULL,
                uploaded INTEGER NOT NULL DEFAULT 0
              )
            ''');
          },
        ),
      );
      await db.close();

      final upgraded = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 4,
          onUpgrade: LocalDatabase.upgradeSchema,
        ),
      );
      final idxRows = await upgraded.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index'",
      );
      final names = idxRows.map((r) => r['name'] as String).toSet();
      expect(names.contains('idx_tx_contact'), false);
      expect(names.contains('idx_tx_contact_deleted'), true);
      expect(names.contains('idx_tx_synced'), true);
      expect(names.contains('idx_contacts_ledger_deleted'), true);
      expect(names.contains('idx_contacts_synced'), true);

      await upgraded.close();
      await tempDir.delete(recursive: true);
    });

    test('buildAllSummaries, getUnsyncedCount, markRecordsSynced, cascade delete, and traversal guard',
        () async {
      final ctx = await _openTempDb();
      final db = ctx.localDb;
      try {
        await db.upsertContact(const Contact(
          id: 'c1',
          ledgerType: LedgerType.customer,
          name: 'عميل 1',
          phone: '010',
          createdAtMs: 100,
          updatedAtMs: 200,
          synced: true,
        ));
        await db.upsertContact(const Contact(
          id: 'c2',
          ledgerType: LedgerType.supplier,
          name: 'مورد بدون معاملات',
          phone: '011',
          createdAtMs: 100,
          updatedAtMs: 500,
          synced: true,
        ));
        final txWithImg = const LedgerTransaction(
          id: 't1',
          contactId: 'c1',
          direction: TxDirection.gave,
          amountPiasters: 30000,
          note: 'صورة',
          imageId: 'img_1',
          imagePath: '',
          occurredAtMs: 400,
          createdAtMs: 400,
          updatedAtMs: 400,
          synced: false,
        );
        await db.upsertTransaction(txWithImg);
        final savedImgPath = await db.saveDownloadedImage(
          'img_1',
          'image/png',
          base64Encode([1, 2, 3]),
          markAsUploaded: false,
        );

        // Unsynced count sums records + pending uploads (1 unsynced tx + 1 pending image = 2).
        expect(await db.getUnsyncedCount(), 2);

        // Traversal ID must be rejected.
        expect(
          () => db.saveDownloadedImage('../bad', 'image/png', base64Encode([1])),
          throwsArgumentError,
        );

        final summaries = await db.buildAllSummaries();
        expect(summaries[LedgerType.customer]!.length, 1);
        expect(summaries[LedgerType.supplier]!.length, 1);
        expect(summaries[LedgerType.customer]!.first.totalGiven, 30000);
        expect(summaries[LedgerType.customer]!.first.hasUnsyncedChanges, true);
        expect(summaries[LedgerType.supplier]!.first.txCount, 0);

        // In-flight edit with newer updated_at_ms must remain unsynced.
        await db.upsertTransaction(
          txWithImg.copyWith(imagePath: savedImgPath, updatedAtMs: 900, synced: false),
        );
        await db.markRecordsSynced(contactVersions: const {}, txVersions: const {'t1': 400});
        expect((await db.getTransactionById('t1'))!.synced, false);

        // Cascade delete tombstones contact & child tx atomically and drops pending_uploads.
        final c1 = (await db.getContactById('c1'))!;
        final removed = await db.deleteContactCascade(c1, 1000);
        expect(removed.isNotEmpty, true);
        expect((await db.getContactById('c1'))!.deleted, true);
        expect((await db.getTransactionById('t1'))!.deleted, true);
        expect(await db.getPendingUploads(), isEmpty);
      } finally {
        await ctx.db.close();
        await ctx.tempDir.delete(recursive: true);
      }
    });

    test('replaceAllFromBackup tombstones omitted prior rows and keeps DB intact on staged image failure',
        () async {
      final ctx = await _openTempDb();
      final db = ctx.localDb;
      final backupSvc = LocalBackupService(db: db, tempDirOverride: ctx.tempDir);
      try {
        await db.upsertContact(const Contact(
          id: 'c_old',
          ledgerType: LedgerType.customer,
          name: 'قديم',
          phone: '',
          createdAtMs: 100,
          updatedAtMs: 100,
          synced: true,
        ));
        await db.upsertTransaction(const LedgerTransaction(
          id: 't_old',
          contactId: 'c_old',
          direction: TxDirection.gave,
          amountPiasters: 5000,
          note: '',
          imageId: '',
          imagePath: '',
          occurredAtMs: 100,
          createdAtMs: 100,
          updatedAtMs: 100,
          synced: true,
        ));

        // Corrupt base64 image must abort BEFORE touching SQLite.
        final badPayload = BackupPayload(
          exportedAtMs: 500,
          deviceId: 'dev_x',
          contacts: const [
            Contact(
              id: 'c_new',
              ledgerType: LedgerType.customer,
              name: 'جديد',
              phone: '',
              createdAtMs: 500,
              updatedAtMs: 500,
            ),
          ],
          transactions: const [],
          images: const [
            BackupImageEntry(id: 'img_bad', mime: 'image/png', dataB64: '!!!not-base64!!!'),
          ],
        );
        await expectLater(
          backupSvc.importPayload(badPayload, mode: BackupImportMode.replace, tombstoneNowMs: 600),
          throwsFormatException,
        );
        expect((await db.getContactById('c_old'))!.deleted, false);
        expect(await db.getContactById('c_new'), isNull);

        // Valid replace tombstones omitted prior records so cloud sync will not resurrect them.
        final goodPayload = BackupPayload(
          exportedAtMs: 700,
          deviceId: 'dev_x',
          contacts: const [
            Contact(
              id: 'c_new',
              ledgerType: LedgerType.customer,
              name: 'جديد',
              phone: '',
              createdAtMs: 700,
              updatedAtMs: 700,
            ),
          ],
          transactions: const [],
          images: [
            BackupImageEntry(
              id: 'img_ok',
              mime: 'image/png',
              dataB64: base64Encode([9, 8, 7]),
            ),
          ],
        );
        await backupSvc.importPayload(
          goodPayload,
          mode: BackupImportMode.replace,
          tombstoneNowMs: 800,
        );
        expect((await db.getContactById('c_old'))!.deleted, true);
        expect((await db.getContactById('c_old'))!.updatedAtMs, 800);
        expect((await db.getTransactionById('t_old'))!.deleted, true);
        expect((await db.getContactById('c_new'))!.deleted, false);
        final imgPath = p.join(await db.imagesDirPath, 'img_ok.png');
        expect(await File(imgPath).exists(), true);
      } finally {
        await ctx.db.close();
        await ctx.tempDir.delete(recursive: true);
      }
    });
  });

  group('LocalBackupService Validation & Cap', () {
    test('rejects >20 MiB payload, non-Map entries, disallowed MIME, empty dataB64, invalid amounts',
        () {
      final oversized = 'a' * (LocalBackupService.maxBackupBytes + 1);
      expect(() => BackupPayload.parse(oversized), throwsFormatException);

      expect(
        () => BackupPayload.parse(jsonEncode({'contacts': ['bad'], 'transactions': []})),
        throwsFormatException,
      );
      expect(
        () => BackupPayload.parse(jsonEncode({'contacts': [], 'transactions': [42]})),
        throwsFormatException,
      );
      expect(
        () => BackupPayload.parse(jsonEncode({
          'contacts': [],
          'transactions': [],
          'images': [{'id': 'img_1', 'mime': 'text/html', 'data_b64': 'AAAA'}],
        })),
        throwsFormatException,
      );
      expect(
        () => BackupPayload.parse(jsonEncode({
          'contacts': [],
          'transactions': [],
          'images': [{'id': 'img_1', 'mime': 'image/png', 'data_b64': ''}],
        })),
        throwsFormatException,
      );
      expect(
        () => BackupPayload.parse(jsonEncode({
          'contacts': [],
          'transactions': [
            {
              'id': 't1',
              'contact_id': 'c1',
              'direction': 'gave',
              'amount_piasters': 0,
              'deleted': false,
            }
          ],
        })),
        throwsFormatException,
      );

      // Legacy v1 JSON without images/settings still parses.
      final legacy = BackupPayload.parse(jsonEncode({
        'contacts': [{'id': 'c1', 'ledger_type': 'customer', 'name': 'Old'}],
        'transactions': [],
      }));
      expect(legacy.contacts.length, 1);
      expect(legacy.images, isEmpty);
    });
  });

  group('LedgerController with Hexagonal Ports', () {
    test('HLC monotonicity, epoch reset retry, split media outcome, restore reset, and max-wait cap',
        () async {
      final ctx = await _openTempDb();
      final backupGw = _FakeBackupGateway();
      final drivePort = _FakeGoogleDrivePort();
      int callIdx = 0;
      final serverPort = _FakeBloodServerPort(({
        required String serverUrl,
        required String deviceId,
        required int lastSyncMs,
        required int lastSyncSeq,
        required String authToken,
        required String expectedServerEpoch,
      }) async {
        callIdx += 1;
        if (callIdx == 1) {
          return const SyncResult(
            ok: false,
            recordsOk: false,
            serverTimeMs: 0,
            serverSeq: 0,
            serverEpoch: 'epoch_new_2',
            serverEpochChanged: true,
            pushedContacts: 0,
            pushedTransactions: 0,
            pulledContacts: 0,
            pulledTransactions: 0,
            uploadedImages: 0,
            downloadedImages: 0,
          );
        }
        return const SyncResult(
          ok: false,
          recordsOk: true,
          serverTimeMs: 2000,
          serverSeq: 12,
          serverEpoch: 'epoch_new_2',
          pushedContacts: 1,
          pushedTransactions: 0,
          pulledContacts: 0,
          pulledTransactions: 0,
          uploadedImages: 0,
          downloadedImages: 0,
          failedImageUploads: 1,
          mediaError: 'photo upload failed',
          syncedContactVersions: {},
          syncedTxVersions: {},
        );
      });

      SharedPreferences.setMockInitialValues({
        'kunnash_sync_mode': 'blood_server',
        'kunnash_server_url': 'https://kunnash.example.com',
        'kunnash_server_auth_token': 'tok_secret',
        'kunnash_last_sync_seq': 5,
        'kunnash_server_epoch': 'epoch_old_1',
        'kunnash_hlc_watermark_ms': DateTime.now().millisecondsSinceEpoch + 60000,
        'kunnash_auto_sync': false,
      });

      final ctrl = LedgerController(
        repo: LocalDatabaseRepository(ctx.localDb),
        bloodServerSync: serverPort,
        googleDriveSync: drivePort,
        backupGateway: backupGw,
        autoSyncDelay: const Duration(milliseconds: 80),
        maxAutoSyncWait: const Duration(milliseconds: 120),
      );
      try {
        await ctrl.init();
        expect(backupGw.cleanupCalls, 1);
        expect(serverPort.syncCalls, 0);

        // HLC watermark ahead of wall clock keeps monotonic ordering.
        final c = await ctrl.addContact(
          ledgerType: LedgerType.customer,
          name: 'HLC Test',
          phone: '010',
        );
        expect(c.updatedAtMs, greaterThan(DateTime.now().millisecondsSinceEpoch));

        // Epoch change triggers one retry with sinceSeq == 0.
        final res = await ctrl.syncNow();
        expect(serverPort.syncCalls, 2);
        expect(serverPort.seenSinceSeqs, [5, 0]);
        expect(serverPort.seenTokens, ['tok_secret', 'tok_secret']);
        // Split media outcome keeps SyncStatus.pending with media error while committing serverSeq.
        expect(res?.recordsOk, true);
        expect(res?.ok, false);
        expect(ctrl.lastSyncSeq, 12);
        expect(ctrl.serverEpoch, 'epoch_new_2');
        expect(ctrl.syncStatus, SyncStatus.pending);
        expect(ctrl.lastSyncError, 'photo upload failed');

        // restoreFromCloud resets lastSyncSeq to 0.
        await ctrl.restoreFromCloud();
        expect(ctrl.lastSyncSeq, 12); // updated by mock response
        expect(serverPort.seenSinceSeqs.last, 0);

        // Continuous writes hit maxAutoSyncWait cap.
        await ctrl.setAutoSync(true);
        await ctrl.addTransaction(
          contactId: c.id,
          direction: TxDirection.gave,
          amountPiasters: 1000,
          note: 'w1',
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await ctrl.addTransaction(
          contactId: c.id,
          direction: TxDirection.gave,
          amountPiasters: 1000,
          note: 'w2',
        );
        await Future<void>.delayed(const Duration(milliseconds: 110));
        expect(serverPort.syncCalls, greaterThanOrEqualTo(4));
      } finally {
        ctrl.dispose();
        await ctx.db.close();
        await ctx.tempDir.delete(recursive: true);
      }
    });
  });

  group('SyncClient, SyncService & GoogleDriveSyncService Mocks', () {
    test('SyncService attaches Bearer token, sends since_seq, and splits media failure', () async {
      final ctx = await _openTempDb();
      final db = ctx.localDb;
      try {
        final tx = const LedgerTransaction(
          id: 't1',
          contactId: 'c1',
          direction: TxDirection.gave,
          amountPiasters: 5000,
          note: 'n',
          imageId: 'img_fail',
          imagePath: '',
          occurredAtMs: 100,
          createdAtMs: 100,
          updatedAtMs: 100,
          synced: false,
        );
        await db.upsertContact(const Contact(
          id: 'c1',
          ledgerType: LedgerType.customer,
          name: 'A',
          phone: '',
          createdAtMs: 100,
          updatedAtMs: 100,
          synced: false,
        ));
        await db.upsertTransaction(tx);
        await db.saveDownloadedImage(
          'img_fail',
          'image/png',
          base64Encode([1, 2]),
          markAsUploaded: false,
        );

        final mock = MockClient((req) async {
          expect(req.headers['Authorization'], 'Bearer my-tok');
          if (req.url.path == '/api/sync') {
            final body = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
            expect(body['since_seq'], 7);
            return http.Response(
              jsonEncode({
                'server_time_ms': 9999,
                'server_seq': 9,
                'store_epoch': 'ep1',
                'contacts': [],
                'transactions': [],
                'accepted_contact_ids': ['c1'],
                'accepted_tx_ids': ['t1'],
                'rejected_contact_ids': [],
                'rejected_tx_ids': [],
              }),
              200,
            );
          }
          if (req.url.path == '/api/uploads/img_fail' && req.method == 'POST') {
            return http.Response('fail', 500);
          }
          return http.Response('not found', 404);
        });

        final svc = SyncService(db: db, client: SyncClient(httpClient: mock));
        final res = await svc.syncAll(
          serverUrl: 'https://kunnash.example.com',
          deviceId: 'dev_1',
          lastSyncMs: 0,
          lastSyncSeq: 7,
          authToken: 'my-tok',
          expectedServerEpoch: 'ep1',
        );
        expect(res.recordsOk, true);
        expect(res.ok, false);
        expect(res.serverSeq, 9);
        expect(res.failedImageUploads, 1);
        expect(res.syncedContactVersions.containsKey('c1'), true);
        expect(res.syncedTxVersions.containsKey('t1'), true);
        mock.close();
      } finally {
        await ctx.db.close();
        await ctx.tempDir.delete(recursive: true);
      }
    });

    test('GoogleDriveSyncService lists once paginated, merges multi-device + legacy, skips clean upload',
        () async {
      final ctx = await _openTempDb();
      final db = ctx.localDb;
      try {
        int listCalls = 0;
        int uploadCalls = 0;
        final mock = MockClient((req) async {
          if (req.method == 'GET' && req.url.path == '/drive/v3/files') {
            listCalls += 1;
            expect(req.url.queryParameters['q'], 'trashed = false');
            final pageToken = req.url.queryParameters['pageToken'];
            if (pageToken == null) {
              return http.Response(
                jsonEncode({
                  'nextPageToken': 'p2',
                  'files': [
                    {'id': 'legacy_id', 'name': GoogleDriveClient.ledgerFileName},
                    {'id': 'own_id', 'name': 'kunnash_device_dev_a.json'},
                  ],
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'files': [
                  {'id': 'other_id', 'name': 'kunnash_device_dev_b.json'},
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/drive/v3/files/legacy_id') {
            return http.Response(
              jsonEncode({
                'contacts': [
                  {'id': 'c_legacy', 'ledger_type': 'customer', 'name': 'Legacy', 'updated_at_ms': 100}
                ],
                'transactions': [],
              }),
              200,
            );
          }
          if (req.url.path == '/drive/v3/files/other_id') {
            return http.Response(
              jsonEncode({
                'contacts': [
                  {'id': 'c_b', 'ledger_type': 'supplier', 'name': 'From B', 'updated_at_ms': 200}
                ],
                'transactions': [],
              }),
              200,
            );
          }
          if (req.url.path.startsWith('/upload/')) {
            uploadCalls += 1;
            return http.Response(jsonEncode({'id': 'own_id'}), 200);
          }
          return http.Response('not found', 404);
        });

        final svc = GoogleDriveSyncService(
          db: db,
          client: GoogleDriveClient(httpClient: mock),
          authHeadersProvider: () async => {'Authorization': 'Bearer tok'},
        );
        final res = await svc.syncAll(deviceId: 'dev_a', lastSyncMs: 0);
        expect(res.ok, true);
        expect(listCalls, 2); // 1 paginated listing pass (2 pages)
        expect(res.pulledContacts, 2);
        expect(uploadCalls, 0); // clean local DB + existing own file -> skipped!
        expect((await db.getContactById('c_legacy'))?.name, 'Legacy');
        expect((await db.getContactById('c_b'))?.name, 'From B');
        mock.close();
      } finally {
        await ctx.db.close();
        await ctx.tempDir.delete(recursive: true);
      }
    });
  });

  group('UI Regression Tests', () {
    testWidgets('cloud sync sheet renders error containing Arabic success word in red',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'kunnash_sync_mode': 'blood_server',
        'kunnash_server_url': 'https://kunnash.example.com',
        'kunnash_auto_sync': false,
      });
      final repo = _InMemoryLedgerRepository();
      final ctrl = LedgerController(
        repo: repo,
        bloodServerSync: _FakeBloodServerPort(({
          required String serverUrl,
          required String deviceId,
          required int lastSyncMs,
          required int lastSyncSeq,
          required String authToken,
          required String expectedServerEpoch,
        }) async =>
            const SyncResult(
              ok: false,
              recordsOk: false,
              serverTimeMs: 0,
              pushedContacts: 0,
              pushedTransactions: 0,
              pulledContacts: 0,
              pulledTransactions: 0,
              uploadedImages: 0,
              downloadedImages: 0,
              errorMessage: 'لم تتم المزامنة بنجاح',
            )),
        backupGateway: _FakeBackupGateway(),
      );
      await ctrl.init();
      await ctrl.syncNow();
      await tester.pumpWidget(_wrapRtl(HomeScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.cloud_off_rounded));
      await tester.pumpAndSettle();

      final errWidget = tester.widget<Text>(find.text('لم تتم المزامنة بنجاح'));
      expect(errWidget.style?.color, KunnashColors.red);

      ctrl.dispose();
    });

    testWidgets('ContactDetailScreen edit sheet saves without controller disposal error',
        (tester) async {
      SharedPreferences.setMockInitialValues({'kunnash_auto_sync': false});
      final repo = _InMemoryLedgerRepository();
      final ctrl = LedgerController(
        repo: repo,
        googleDriveSync: _FakeGoogleDrivePort(),
        backupGateway: _FakeBackupGateway(),
      );
      await ctrl.init();
      final c = await ctrl.addContact(
        ledgerType: LedgerType.customer,
        name: 'قديم',
        phone: '0100',
      );

      await tester.pumpWidget(
        _wrapRtl(ContactDetailScreen(controller: ctrl, contactId: c.id)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تعديل الاسم والرقم'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('edit_contact_name_field')), 'اسم جديد');
      await tester.tap(find.byKey(const Key('edit_contact_save_btn')));
      await tester.pumpAndSettle();

      expect(ctrl.summaryById(c.id)?.contact.name, 'اسم جديد');

      ctrl.dispose();
    });

    testWidgets('WhatsAppReceiptSheet displays unambiguous Arabic balance labels',
        (tester) async {
      const contact = Contact(
        id: 'c_1',
        ledgerType: LedgerType.customer,
        name: 'خالد',
        phone: '+2010',
        createdAtMs: 1000,
        updatedAtMs: 1000,
      );
      const recvSummary = ContactSummary(
        contact: contact,
        totalGiven: 50000,
        totalReceived: 20000,
        netBalance: 30000,
        balanceStatus: 1,
        txCount: 1,
        lastActivityMs: 1000,
      );
      await tester.pumpWidget(
        _wrapRtl(
          const Scaffold(
            body: WhatsAppReceiptSheet(
              businessName: 'عمر كناش',
              currency: 'ج.م',
              summary: recvSummary,
              transactions: [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('المطلوب سداده'), findsOneWidget);

      const paySummary = ContactSummary(
        contact: contact,
        totalGiven: 10000,
        totalReceived: 40000,
        netBalance: -30000,
        balanceStatus: -1,
        txCount: 1,
        lastActivityMs: 1000,
      );
      await tester.pumpWidget(
        _wrapRtl(
          const Scaffold(
            body: WhatsAppReceiptSheet(
              businessName: 'عمر كناش',
              currency: 'ج.م',
              summary: paySummary,
              transactions: [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('رصيد لكم لدينا'), findsOneWidget);
    });
  });
}

class _InMemoryLedgerRepository implements LedgerRepository {
  final Map<String, Contact> _contacts = {};
  final Map<String, LedgerTransaction> _txs = {};

  @override
  Future<Map<LedgerType, List<ContactSummary>>> buildAllSummaries() async {
    final grouped = <LedgerType, List<ContactSummary>>{
      LedgerType.customer: [],
      LedgerType.supplier: [],
    };
    for (final c in _contacts.values.where((c) => !c.deleted)) {
      final cTxs = _txs.values.where((t) => !t.deleted && t.contactId == c.id).toList();
      int given = 0;
      int recv = 0;
      int last = c.updatedAtMs;
      bool unsyncedTx = false;
      for (final t in cTxs) {
        if (!t.synced) unsyncedTx = true;
        if (t.direction == TxDirection.gave) {
          given += t.amountPiasters;
        } else {
          recv += t.amountPiasters;
        }
        if (t.occurredAtMs > last) last = t.occurredAtMs;
      }
      final net = BloodEngine.instance.computeBalance(given, recv);
      grouped[c.ledgerType]!.add(
        ContactSummary(
          contact: c,
          totalGiven: given,
          totalReceived: recv,
          netBalance: net,
          balanceStatus: BloodEngine.instance.balanceStatus(net),
          txCount: cTxs.length,
          lastActivityMs: last,
          hasUnsyncedChanges: !c.synced || unsyncedTx,
        ),
      );
    }
    return grouped;
  }

  @override
  Future<void> cleanupUnreferencedImages(Iterable<String> candidatePaths) async {}

  @override
  Future<List<String>> deleteContactCascade(Contact contact, int nowMs) async {
    _contacts[contact.id] = contact.copyWith(deleted: true, updatedAtMs: nowMs, synced: false);
    for (final t in _txs.values.where((t) => t.contactId == contact.id && !t.deleted).toList()) {
      _txs[t.id] = t.copyWith(deleted: true, updatedAtMs: nowMs, synced: false);
    }
    return const [];
  }

  @override
  Future<List<LedgerTransaction>> getTransactionsForContact(String contactId) async =>
      _txs.values.where((t) => t.contactId == contactId && !t.deleted).toList();

  @override
  Future<int> getUnsyncedCount() async =>
      _contacts.values.where((c) => !c.synced).length +
      _txs.values.where((t) => !t.synced).length;

  @override
  Future<void> markRecordsSynced({
    required Map<String, int> contactVersions,
    required Map<String, int> txVersions,
  }) async {
    for (final e in contactVersions.entries) {
      final c = _contacts[e.key];
      if (c != null && c.updatedAtMs == e.value) {
        _contacts[e.key] = c.copyWith(synced: true);
      }
    }
    for (final e in txVersions.entries) {
      final t = _txs[e.key];
      if (t != null && t.updatedAtMs == e.value) {
        _txs[e.key] = t.copyWith(synced: true);
      }
    }
  }

  @override
  Future<String> saveLocalImageCopy(String imageId, String sourcePath) async => sourcePath;

  @override
  Future<List<String>> tombstoneTransaction(LedgerTransaction tx, int nowMs) async {
    _txs[tx.id] = tx.copyWith(deleted: true, updatedAtMs: nowMs, synced: false);
    return const [];
  }

  @override
  Future<void> upsertContact(Contact contact) async {
    _contacts[contact.id] = contact;
  }

  @override
  Future<void> upsertTransaction(LedgerTransaction tx) async {
    _txs[tx.id] = tx;
  }
}
