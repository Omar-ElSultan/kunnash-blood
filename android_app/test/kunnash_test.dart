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
import 'package:kunnash_blood/data/sync_service.dart';
import 'package:kunnash_blood/models/ledger_models.dart';
import 'package:kunnash_blood/state/ledger_controller.dart';
import 'package:kunnash_blood/ui/home_screen.dart';
import 'package:kunnash_blood/ui/settings_screen.dart';
import 'package:kunnash_blood/ui/theme.dart';
import 'package:kunnash_blood/ui/whatsapp_receipt_sheet.dart';

class _FakeLedgerController extends LedgerController {
  _FakeLedgerController({
    super.autoSyncDelay,
    this.fakeSignedIn = false,
  });

  final bool fakeSignedIn;
  final List<Contact> _contacts = [];
  final List<LedgerTransaction> _txs = [];
  int syncCallCount = 0;
  BackupPayload? fakePickedBackup;
  BackupImportMode? lastImportMode;
  int importCallCount = 0;

  @override
  Future<BackupPayload?> pickLocalBackupFile() async => fakePickedBackup;

  @override
  Future<BackupImportResult> applyLocalBackup(
    BackupPayload payload, {
    required BackupImportMode mode,
  }) async {
    importCallCount += 1;
    lastImportMode = mode;
    return BackupImportResult(
      importedContacts: payload.activeContactsCount,
      importedTransactions: payload.activeTransactionsCount,
      restoredImages: payload.imagesCount,
      mode: mode,
    );
  }

  @override
  bool get initialized => true;

  @override
  bool get canAutoSyncTarget => fakeSignedIn;

  @override
  int get unsyncedCount =>
      _contacts.where((c) => !c.synced).length + _txs.where((t) => !t.synced).length;

  @override
  bool get hasUnsyncedData => unsyncedCount > 0;

  @override
  SyncStatus get syncStatus =>
      unsyncedCount > 0 ? SyncStatus.pending : super.syncStatus;

  @override
  Future<void> init() async {}

  @override
  Future<void> reload() async {
    notifyListeners();
  }

  @override
  Future<SyncResult?> syncNow({bool forceDownloadAll = false}) async {
    syncCallCount += 1;
    cancelScheduledAutoSync();
    for (int i = 0; i < _contacts.length; i++) {
      _contacts[i] = _contacts[i].copyWith(synced: true);
    }
    for (int i = 0; i < _txs.length; i++) {
      _txs[i] = _txs[i].copyWith(synced: true);
    }
    notifyListeners();
    return SyncResult(
      ok: true,
      serverTimeMs: DateTime.now().millisecondsSinceEpoch,
      pushedContacts: _contacts.length,
      pushedTransactions: _txs.length,
      pulledContacts: 0,
      pulledTransactions: 0,
      uploadedImages: 0,
      downloadedImages: 0,
    );
  }

  @override
  List<ContactSummary> summariesFor(LedgerType type) {
    final engine = BloodEngine.instance;
    return _contacts
        .where((c) => c.ledgerType == type && !c.deleted)
        .map((c) {
          final cTxs = _txs.where((t) => t.contactId == c.id && !t.deleted).toList();
          int given = 0;
          int recv = 0;
          int lastMs = c.updatedAtMs;
          for (final t in cTxs) {
            if (t.direction == TxDirection.gave) {
              given += t.amountPiasters;
            } else {
              recv += t.amountPiasters;
            }
            if (t.occurredAtMs > lastMs) lastMs = t.occurredAtMs;
          }
          final net = engine.computeBalance(given, recv);
          return ContactSummary(
            contact: c,
            totalGiven: given,
            totalReceived: recv,
            netBalance: net,
            balanceStatus: engine.balanceStatus(net),
            txCount: cTxs.length,
            lastActivityMs: lastMs,
            hasUnsyncedChanges: !c.synced || cTxs.any((t) => !t.synced),
          );
        })
        .toList();
  }

  @override
  Future<Contact> addContact({
    required LedgerType ledgerType,
    required String name,
    required String phone,
    String avatarPreset = '',
    String? sourceAvatarPath,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final c = Contact(
      id: 'c_${_contacts.length + 1}',
      ledgerType: ledgerType,
      name: name.trim(),
      phone: phone.trim(),
      createdAtMs: now,
      updatedAtMs: now,
      avatarPreset: avatarPreset,
      avatarImagePath: sourceAvatarPath ?? '',
      synced: false,
    );
    _contacts.add(c);
    scheduleAutoSync();
    notifyListeners();
    return c;
  }

  @override
  Future<LedgerTransaction> addTransaction({
    required String contactId,
    required TxDirection direction,
    required int amountPiasters,
    required String note,
    String? sourceImagePath,
    int? occurredAtMs,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final tx = LedgerTransaction(
      id: 't_${_txs.length + 1}',
      contactId: contactId,
      direction: direction,
      amountPiasters: amountPiasters,
      note: note.trim(),
      imageId: '',
      imagePath: '',
      occurredAtMs: occurredAtMs ?? now,
      createdAtMs: now,
      updatedAtMs: now,
      synced: false,
    );
    _txs.add(tx);
    scheduleAutoSync();
    notifyListeners();
    return tx;
  }

  @override
  Future<List<LedgerTransaction>> getTransactionsForContact(String contactId) async {
    return _txs.where((t) => t.contactId == contactId && !t.deleted).toList();
  }
}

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

void main() {
  group('BloodEngine', () {
    final engine = BloodEngine.instance;

    test('validates amounts and computes balances cleanly', () {
      expect(engine.engineVersion, 100);
      expect(engine.validateAmount(0), false);
      expect(engine.validateAmount(-50), false);
      expect(engine.validateAmount(15050), true);
      expect(engine.computeBalance(50000, 20000), 30000);
      expect(engine.balanceStatus(30000), 1);
      expect(engine.computeBalance(10000, 25000), -15000);
      expect(engine.balanceStatus(-15000), -1);
      expect(engine.applyTransaction(10000, 2500, 1), 12500);
      expect(engine.applyTransaction(10000, 2500, 2), 7500);
    });

    test('LWW conflict resolution prefers newer timestamp and tombstone ties', () {
      expect(
        engine.lwwWinner(
          localUpdatedMs: 100,
          remoteUpdatedMs: 200,
          localDeleted: false,
          remoteDeleted: false,
        ),
        2,
      );
      expect(
        engine.lwwWinner(
          localUpdatedMs: 300,
          remoteUpdatedMs: 200,
          localDeleted: false,
          remoteDeleted: false,
        ),
        1,
      );
      expect(
        engine.lwwWinner(
          localUpdatedMs: 200,
          remoteUpdatedMs: 200,
          localDeleted: false,
          remoteDeleted: true,
        ),
        2,
      );
    });
  });

  group('MoneyFormatter', () {
    test('parses Arabic and Western digits to piasters', () {
      expect(MoneyFormatter.parseToPiasters('250'), 25000);
      expect(MoneyFormatter.parseToPiasters('125.5'), 12550);
      expect(MoneyFormatter.parseToPiasters('١٥٠.٧٥'), 15075);
      expect(MoneyFormatter.parseToPiasters('abc'), isNull);
    });

    test('formats amounts cleanly', () {
      expect(MoneyFormatter.format(30000, currency: 'ج.م'), '300 ج.م');
      expect(MoneyFormatter.format(12550, currency: 'ر.س'), '125.50 ر.س');
    });
  });

  group('SyncClient', () {
    test('health, sync, and image upload/download work against mock HTTP', () async {
      final mock = MockClient((req) async {
        if (req.url.path == '/api/health') {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (req.url.path == '/api/sync') {
          final body = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
          expect(body['device_id'], 'dev_test');
          return http.Response(
            jsonEncode({
              'server_time_ms': 1700000000000,
              'contacts': body['contacts'],
              'transactions': body['transactions'],
            }),
            200,
          );
        }
        if (req.url.path == '/api/uploads/img_1' && req.method == 'POST') {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        if (req.url.path == '/api/uploads/img_1' && req.method == 'GET') {
          return http.Response(
            jsonEncode({'id': 'img_1', 'mime': 'image/png', 'data_b64': base64Encode([1, 2, 3])}),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final client = SyncClient(httpClient: mock);
      expect(await client.checkHealth('http://example.com'), true);

      final res = await client.pushAndPull(
        serverUrl: 'http://example.com/',
        deviceId: 'dev_test',
        sinceMs: 0,
        contacts: const [],
        transactions: const [],
      );
      expect(res['server_time_ms'], 1700000000000);

      expect(
        await client.uploadImage(
          serverUrl: 'http://example.com',
          imageId: 'img_1',
          mime: 'image/png',
          bytes: const [1, 2, 3],
        ),
        true,
      );
      final dl = await client.downloadImage(
        serverUrl: 'http://example.com',
        imageId: 'img_1',
      );
      expect(dl?['mime'], 'image/png');
      expect(dl?['data_b64'], base64Encode([1, 2, 3]));
      mock.close();
    });
  });

  group('Contact Avatar Model', () {
    test('avatar fields round-trip through DB map and wire JSON', () {
      const contact = Contact(
        id: 'c_av',
        ledgerType: LedgerType.customer,
        name: 'سارة',
        phone: '+201000000000',
        createdAtMs: 1000,
        updatedAtMs: 2000,
        avatarPreset: 'preset_2',
        avatarImageId: 'av_123',
        avatarImagePath: '/tmp/av_123.jpg',
      );

      final dbMap = contact.toDbMap();
      final fromDb = Contact.fromDbMap(dbMap);
      expect(fromDb.avatarPreset, 'preset_2');
      expect(fromDb.avatarImageId, 'av_123');
      expect(fromDb.avatarImagePath, '/tmp/av_123.jpg');
      expect(fromDb.hasCustomAvatar, true);

      final wireJson = contact.toJson();
      expect(wireJson.containsKey('avatar_image_path'), false);
      expect(wireJson['avatar_preset'], 'preset_2');
      expect(wireJson['avatar_image_id'], 'av_123');

      final fromWire = Contact.fromJson(wireJson);
      expect(fromWire.avatarPreset, 'preset_2');
      expect(fromWire.avatarImageId, 'av_123');
      expect(fromWire.avatarImagePath, '');
    });
  });

  group('GoogleDriveClient', () {
    test('find, download, create, and update files in appDataFolder', () async {
      final mock = MockClient((req) async {
        expect(req.headers['Authorization'], 'Bearer test-token');
        if (req.method == 'GET' && req.url.path == '/drive/v3/files') {
          expect(req.url.queryParameters['spaces'], 'appDataFolder');
          return http.Response(
            jsonEncode({
              'files': [
                {'id': 'file_1', 'name': GoogleDriveClient.ledgerFileName},
              ],
            }),
            200,
          );
        }
        if (req.method == 'GET' &&
            req.url.path == '/drive/v3/files/file_1' &&
            req.url.queryParameters['alt'] == 'media') {
          return http.Response(jsonEncode({'contacts': [], 'transactions': []}), 200);
        }
        if (req.method == 'POST' && req.url.path == '/upload/drive/v3/files') {
          expect(req.url.queryParameters['uploadType'], 'multipart');
          expect(utf8.decode(req.bodyBytes), contains('appDataFolder'));
          return http.Response(jsonEncode({'id': 'new_file_1'}), 200);
        }
        if (req.method == 'PATCH' &&
            req.url.path == '/upload/drive/v3/files/file_1') {
          expect(req.url.queryParameters['uploadType'], 'media');
          return http.Response(jsonEncode({'id': 'file_1'}), 200);
        }
        return http.Response('unexpected', 404);
      });

      final client = GoogleDriveClient(httpClient: mock);
      final headers = {'Authorization': 'Bearer test-token'};

      final foundId = await client.findFileId(
        headers,
        GoogleDriveClient.ledgerFileName,
      );
      expect(foundId, 'file_1');

      final content = await client.downloadTextFile(headers, foundId!);
      expect(content, contains('contacts'));

      final createdId = await client.upsertJsonFile(
        headers,
        fileName: GoogleDriveClient.ledgerFileName,
        jsonContent: '{"ok":true}',
      );
      expect(createdId, 'new_file_1');

      final updatedId = await client.upsertJsonFile(
        headers,
        fileName: GoogleDriveClient.ledgerFileName,
        jsonContent: '{"ok":true}',
        existingFileId: 'file_1',
      );
      expect(updatedId, 'file_1');
      mock.close();
    });
  });

  group('UI Widgets', () {
    testWidgets('shows Customer and Supplier tabs and adds a customer with phone and transaction',
        (tester) async {
      final ctrl = _FakeLedgerController();
      await tester.pumpWidget(_wrapRtl(HomeScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      expect(find.text('دفتر العملاء'), findsOneWidget);
      expect(find.text('دفتر الموردين'), findsOneWidget);

      await tester.tap(find.byKey(const Key('add_contact_fab')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('contact_name_field')), 'أحمد محمد');
      await tester.enterText(find.byKey(const Key('contact_phone_field')), '+201012345678');
      await tester.tap(find.byKey(const Key('save_contact_btn')));
      await tester.pumpAndSettle();

      expect(find.text('أحمد محمد'), findsOneWidget);
      expect(find.byKey(const Key('btn_gave')), findsOneWidget);
      expect(find.byKey(const Key('btn_took')), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_gave')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('tx_amount_field')), '500');
      await tester.enterText(find.byKey(const Key('tx_note_field')), 'بضاعة آجلة');
      await tester.tap(find.byKey(const Key('tx_save_btn')));
      await tester.pumpAndSettle();

      expect(find.text('بضاعة آجلة'), findsOneWidget);
      expect(find.text('500 ج.م'), findsWidgets);
    });

    testWidgets('renders WhatsApp account statement receipt with gave, took, and total',
        (tester) async {
      final contact = Contact(
        id: 'c_1',
        ledgerType: LedgerType.customer,
        name: 'محمود علي',
        phone: '+201122334455',
        createdAtMs: 1700000000000,
        updatedAtMs: 1700000000000,
      );
      final summary = ContactSummary(
        contact: contact,
        totalGiven: 80000,
        totalReceived: 30000,
        netBalance: 50000,
        balanceStatus: 1,
        txCount: 2,
        lastActivityMs: 1700000000000,
      );
      final txs = [
        LedgerTransaction(
          id: 't_1',
          contactId: 'c_1',
          direction: TxDirection.gave,
          amountPiasters: 80000,
          note: 'فاتورة مبيعات',
          imageId: '',
          imagePath: '',
          occurredAtMs: 1700000000000,
          createdAtMs: 1700000000000,
          updatedAtMs: 1700000000000,
        ),
      ];

      await tester.pumpWidget(
        _wrapRtl(
          Scaffold(
            body: WhatsAppReceiptSheet(
              businessName: 'محل النور',
              currency: 'ج.م',
              summary: summary,
              transactions: txs,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('محل النور'), findsOneWidget);
      expect(find.text('محمود علي'), findsOneWidget);
      expect(find.text('أعطيت'), findsOneWidget);
      expect(find.text('أخذت'), findsOneWidget);
      expect(find.text('800 ج.م'), findsWidgets);
      expect(find.text('300 ج.م'), findsOneWidget);
      expect(find.text('500 ج.م'), findsOneWidget);
      expect(find.text('إرسال إلى واتساب'), findsOneWidget);
    });

    testWidgets('picks one of the 5 preset avatars when adding a contact', (tester) async {
      final ctrl = _FakeLedgerController();
      await tester.pumpWidget(_wrapRtl(HomeScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('add_contact_fab')));
      await tester.pumpAndSettle();

      for (int i = 1; i <= 5; i++) {
        expect(find.byKey(Key('avatar_preset_$i')), findsOneWidget);
      }
      expect(find.byKey(const Key('avatar_pick_device_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('avatar_preset_3')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('contact_name_field')), 'سوبرماركت النور');
      await tester.tap(find.byKey(const Key('save_contact_btn')));
      await tester.pumpAndSettle();

      expect(ctrl.summariesFor(LedgerType.customer).single.contact.avatarPreset, 'preset_3');
    });

    testWidgets('tapping cloud icon opens sync sheet with Google sign-in button', (tester) async {
      final ctrl = _FakeLedgerController();
      await tester.pumpWidget(_wrapRtl(HomeScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.cloud_queue_rounded));
      await tester.pumpAndSettle();

      expect(find.text('المزامنة السحابية'), findsOneWidget);
      expect(find.byKey(const Key('cloud_google_signin_btn')), findsOneWidget);
      expect(find.byKey(const Key('backup_save_device_btn')), findsOneWidget);
      expect(find.byKey(const Key('backup_share_btn')), findsOneWidget);
      expect(find.byKey(const Key('backup_import_btn')), findsOneWidget);
    });

    testWidgets('SettingsScreen shows independent backup section and confirms smart merge import',
        (tester) async {
      final ctrl = _FakeLedgerController()
        ..fakePickedBackup = BackupPayload(
          exportedAtMs: 1735466400000,
          deviceId: 'dev_old',
          businessName: 'عمر كناش',
          currency: 'ج.م',
          contacts: const [
            Contact(
              id: 'c_1',
              ledgerType: LedgerType.customer,
              name: 'عميل قديم',
              phone: '01000000000',
              createdAtMs: 1000,
              updatedAtMs: 2000,
            ),
            Contact(
              id: 'c_del',
              ledgerType: LedgerType.supplier,
              name: 'محذوف',
              phone: '',
              createdAtMs: 1000,
              updatedAtMs: 2000,
              deleted: true,
            ),
          ],
          transactions: const [
            LedgerTransaction(
              id: 't_1',
              contactId: 'c_1',
              direction: TxDirection.gave,
              amountPiasters: 15000,
              note: 'فاتورة',
              imageId: 'img_1',
              imagePath: '',
              occurredAtMs: 2000,
              createdAtMs: 2000,
              updatedAtMs: 2000,
            ),
          ],
          images: [
            BackupImageEntry(
              id: 'img_1',
              mime: 'image/png',
              dataB64: base64Encode([1, 2, 3, 4]),
            ),
          ],
        );

      await tester.pumpWidget(_wrapRtl(SettingsScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('backup_import_btn')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byKey(const Key('backup_import_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backup_save_device_btn')), findsOneWidget);
      expect(find.byKey(const Key('backup_share_btn')), findsOneWidget);
      expect(find.byKey(const Key('backup_import_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup_import_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('backup_import_confirm_dialog')), findsOneWidget);
      expect(find.text('عدد الحسابات: 1'), findsOneWidget);
      expect(find.text('عدد المعاملات: 1'), findsOneWidget);
      expect(find.text('عدد الصور المرفقة: 1'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup_import_merge_btn')));
      await tester.pumpAndSettle();

      expect(ctrl.importCallCount, 1);
      expect(ctrl.lastImportMode, BackupImportMode.merge);
      expect(find.textContaining('تم الاستيراد بنجاح'), findsWidgets);
    });

    testWidgets('shows unsynced icons on transaction, detail bar, contact, and app bar until synced',
        (tester) async {
      final ctrl = _FakeLedgerController();
      await tester.pumpWidget(_wrapRtl(HomeScreen(controller: ctrl)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('add_contact_fab')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('contact_name_field')), 'عميل تجريبي');
      await tester.tap(find.byKey(const Key('save_contact_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('btn_gave')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('tx_amount_field')), '250');
      await tester.tap(find.byKey(const Key('tx_save_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('tx_unsynced_icon_t_1')), findsOneWidget);
      expect(find.byKey(const Key('detail_unsynced_icon')), findsOneWidget);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contact_unsynced_icon_c_1')), findsOneWidget);
      expect(find.byKey(const Key('unsynced_appbar_badge')), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      await ctrl.syncNow();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('contact_unsynced_icon_c_1')), findsNothing);
      expect(find.byKey(const Key('unsynced_appbar_badge')), findsNothing);
    });
  });

  group('Sync Tracking & Delayed Auto-Sync', () {
    test('synced flag round-trips through DB map and is omitted from wire JSON', () {
      const contact = Contact(
        id: 'c_sync',
        ledgerType: LedgerType.supplier,
        name: 'مورد',
        phone: '0100',
        createdAtMs: 100,
        updatedAtMs: 200,
        synced: true,
      );
      expect(Contact.fromDbMap(contact.toDbMap()).synced, true);
      expect(contact.toJson().containsKey('synced'), false);
      expect(Contact.fromJson(contact.toJson()).synced, false);

      const tx = LedgerTransaction(
        id: 't_sync',
        contactId: 'c_sync',
        direction: TxDirection.took,
        amountPiasters: 5000,
        note: 'دفعة',
        imageId: '',
        imagePath: '',
        occurredAtMs: 200,
        createdAtMs: 200,
        updatedAtMs: 200,
        synced: true,
      );
      expect(LedgerTransaction.fromDbMap(tx.toDbMap()).synced, true);
      expect(tx.toJson().containsKey('synced'), false);
      expect(LedgerTransaction.fromJson(tx.toJson()).synced, false);
    });

    test('default auto-sync delay is 3 minutes and debounces rapid writes before syncing',
        () async {
      expect(LedgerController.defaultAutoSyncDelay, const Duration(minutes: 3));

      final ctrl = _FakeLedgerController(
        autoSyncDelay: const Duration(milliseconds: 120),
        fakeSignedIn: true,
      );
      await ctrl.addTransaction(
        contactId: 'c_1',
        direction: TxDirection.gave,
        amountPiasters: 1000,
        note: 'أول معاملة',
      );
      expect(ctrl.syncCallCount, 0);
      expect(ctrl.hasScheduledAutoSync, true);

      await Future<void>.delayed(const Duration(milliseconds: 70));
      await ctrl.addTransaction(
        contactId: 'c_1',
        direction: TxDirection.took,
        amountPiasters: 500,
        note: 'تعديل/معاملة ثانية',
      );
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(ctrl.syncCallCount, 0);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(ctrl.syncCallCount, 1);
      expect(ctrl.hasUnsyncedData, false);

      await ctrl.addTransaction(
        contactId: 'c_1',
        direction: TxDirection.gave,
        amountPiasters: 200,
        note: 'قبل الإغلاق',
      );
      expect(ctrl.hasScheduledAutoSync, true);
      ctrl.dispose();
    });
  });

  group('Local Backup', () {
    test('BackupPayload round-trips contacts, avatars, transactions, images, and settings', () {
      final imgB64 = base64Encode([10, 20, 30, 40]);
      final original = BackupPayload(
        version: 1,
        exportedAtMs: 1735466400000,
        deviceId: 'dev_abc',
        businessName: 'متجر عمر',
        currency: 'ر.س',
        contacts: const [
          Contact(
            id: 'c_1',
            ledgerType: LedgerType.customer,
            name: 'أحمد',
            phone: '+201012345678',
            createdAtMs: 1000,
            updatedAtMs: 2000,
            avatarPreset: 'preset_2',
            avatarImageId: 'av_1',
            avatarImagePath: '/local/av_1.jpg',
          ),
          Contact(
            id: 'c_2',
            ledgerType: LedgerType.supplier,
            name: 'مورد محذوف',
            phone: '',
            createdAtMs: 1000,
            updatedAtMs: 2000,
            deleted: true,
          ),
        ],
        transactions: const [
          LedgerTransaction(
            id: 't_1',
            contactId: 'c_1',
            direction: TxDirection.gave,
            amountPiasters: 45050,
            note: 'فاتورة بيع',
            imageId: 'img_1',
            imagePath: '/local/img_1.png',
            occurredAtMs: 2000,
            createdAtMs: 2000,
            updatedAtMs: 2000,
          ),
          LedgerTransaction(
            id: 't_2',
            contactId: 'c_1',
            direction: TxDirection.took,
            amountPiasters: 5000,
            note: 'محذوفة',
            imageId: '',
            imagePath: '',
            occurredAtMs: 2500,
            createdAtMs: 2500,
            updatedAtMs: 2500,
            deleted: true,
          ),
        ],
        images: [
          BackupImageEntry(id: 'img_1', mime: 'image/png', dataB64: imgB64),
        ],
      );

      final encoded = original.toJsonString();
      final decoded = BackupPayload.parse(encoded);

      expect(decoded.version, 1);
      expect(decoded.exportedAtMs, 1735466400000);
      expect(decoded.deviceId, 'dev_abc');
      expect(decoded.businessName, 'متجر عمر');
      expect(decoded.currency, 'ر.س');
      expect(decoded.contacts.length, 2);
      expect(decoded.activeContactsCount, 1);
      expect(decoded.transactions.length, 2);
      expect(decoded.activeTransactionsCount, 1);
      expect(decoded.imagesCount, 1);
      expect(decoded.contacts.first.avatarPreset, 'preset_2');
      expect(decoded.contacts.first.avatarImageId, 'av_1');
      expect(decoded.contacts.first.avatarImagePath, '');
      expect(decoded.transactions.first.imageId, 'img_1');
      expect(decoded.transactions.first.imagePath, '');
      expect(decoded.images.first.dataB64, imgB64);
    });

    test('BackupPayload.parse rejects invalid JSON or missing ledger lists', () {
      expect(() => BackupPayload.parse('not-json'), throwsFormatException);
      expect(() => BackupPayload.parse('[]'), throwsFormatException);
      expect(() => BackupPayload.parse('{"contacts":[]}'), throwsFormatException);
      expect(() => BackupPayload.parse('{"transactions":[]}'), throwsFormatException);
    });
  });

  // Reference dart:io to ensure platform guard stays clean.
  test('host platform check does not crash', () {
    expect(Platform.operatingSystem, isNotEmpty);
  });
}
