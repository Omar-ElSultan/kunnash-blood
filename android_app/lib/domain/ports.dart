import '../data/google_drive_sync.dart';
import '../data/local_backup_service.dart';
import '../data/local_db.dart';
import '../data/sync_service.dart';
import '../models/ledger_models.dart';

abstract interface class LedgerRepository {
  Future<Map<LedgerType, List<ContactSummary>>> buildAllSummaries();
  Future<int> getUnsyncedCount();
  Future<List<LedgerTransaction>> getTransactionsForContact(String contactId);
  Future<void> upsertContact(Contact contact);
  Future<List<String>> deleteContactCascade(Contact contact, int nowMs);
  Future<void> upsertTransaction(LedgerTransaction tx);
  Future<List<String>> tombstoneTransaction(LedgerTransaction tx, int nowMs);
  Future<String> saveLocalImageCopy(String imageId, String sourcePath);
  Future<void> markRecordsSynced({
    required Map<String, int> contactVersions,
    required Map<String, int> txVersions,
  });
  Future<void> cleanupUnreferencedImages(Iterable<String> candidatePaths);
}

abstract interface class BloodServerSyncPort {
  Future<bool> testConnection(String serverUrl);
  Future<SyncResult> syncAll({
    required String serverUrl,
    required String deviceId,
    required int lastSyncMs,
    required int lastSyncSeq,
    required String authToken,
    required String expectedServerEpoch,
  });
}

abstract interface class GoogleDriveSyncPort {
  GoogleAccountInfo? get currentAccount;
  Future<GoogleAccountInfo?> signIn();
  Future<GoogleAccountInfo?> signInSilently();
  Future<void> signOut();
  Future<SyncResult> syncAll({
    required String deviceId,
    required int lastSyncMs,
    bool forceDownloadAll = false,
  });
}

abstract interface class BackupGateway {
  Future<BackupExportResult> saveToDevice({
    required String deviceId,
    required String businessName,
    required String currency,
  });
  Future<BackupExportResult> shareBackup({
    required String deviceId,
    required String businessName,
    required String currency,
  });
  Future<BackupPayload?> pickAndParseBackupFile();
  Future<BackupImportResult> importPayload(
    BackupPayload payload, {
    required BackupImportMode mode,
    required int tombstoneNowMs,
  });
  Future<void> cleanupStaleTempFiles();
}

class LocalDatabaseRepository implements LedgerRepository {
  const LocalDatabaseRepository(this._db);

  final LocalDatabase _db;

  @override
  Future<Map<LedgerType, List<ContactSummary>>> buildAllSummaries() =>
      _db.buildAllSummaries();

  @override
  Future<int> getUnsyncedCount() => _db.getUnsyncedCount();

  @override
  Future<List<LedgerTransaction>> getTransactionsForContact(String contactId) =>
      _db.getTransactionsForContact(contactId);

  @override
  Future<void> upsertContact(Contact contact) => _db.upsertContact(contact);

  @override
  Future<List<String>> deleteContactCascade(Contact contact, int nowMs) =>
      _db.deleteContactCascade(contact, nowMs);

  @override
  Future<void> upsertTransaction(LedgerTransaction tx) =>
      _db.upsertTransaction(tx);

  @override
  Future<List<String>> tombstoneTransaction(LedgerTransaction tx, int nowMs) =>
      _db.tombstoneTransaction(tx, nowMs);

  @override
  Future<String> saveLocalImageCopy(String imageId, String sourcePath) =>
      _db.saveLocalImageCopy(imageId, sourcePath);

  @override
  Future<void> markRecordsSynced({
    required Map<String, int> contactVersions,
    required Map<String, int> txVersions,
  }) =>
      _db.markRecordsSynced(
        contactVersions: contactVersions,
        txVersions: txVersions,
      );

  @override
  Future<void> cleanupUnreferencedImages(Iterable<String> candidatePaths) =>
      _db.cleanupUnreferencedImages(candidatePaths);
}

class DefaultBloodServerSyncPort implements BloodServerSyncPort {
  const DefaultBloodServerSyncPort(this._service);

  final SyncService _service;

  @override
  Future<bool> testConnection(String serverUrl) =>
      _service.testConnection(serverUrl);

  @override
  Future<SyncResult> syncAll({
    required String serverUrl,
    required String deviceId,
    required int lastSyncMs,
    required int lastSyncSeq,
    required String authToken,
    required String expectedServerEpoch,
  }) =>
      _service.syncAll(
        serverUrl: serverUrl,
        deviceId: deviceId,
        lastSyncMs: lastSyncMs,
        lastSyncSeq: lastSyncSeq,
        authToken: authToken,
        expectedServerEpoch: expectedServerEpoch,
      );
}

class DefaultGoogleDriveSyncPort implements GoogleDriveSyncPort {
  const DefaultGoogleDriveSyncPort(this._service);

  final GoogleDriveSyncService _service;

  @override
  GoogleAccountInfo? get currentAccount => _service.currentAccount;

  @override
  Future<GoogleAccountInfo?> signIn() => _service.signIn();

  @override
  Future<GoogleAccountInfo?> signInSilently() => _service.signInSilently();

  @override
  Future<void> signOut() => _service.signOut();

  @override
  Future<SyncResult> syncAll({
    required String deviceId,
    required int lastSyncMs,
    bool forceDownloadAll = false,
  }) =>
      _service.syncAll(
        deviceId: deviceId,
        lastSyncMs: lastSyncMs,
        forceDownloadAll: forceDownloadAll,
      );
}

class DefaultBackupGateway implements BackupGateway {
  const DefaultBackupGateway(this._service);

  final LocalBackupService _service;

  @override
  Future<BackupExportResult> saveToDevice({
    required String deviceId,
    required String businessName,
    required String currency,
  }) =>
      _service.saveToDevice(
        deviceId: deviceId,
        businessName: businessName,
        currency: currency,
      );

  @override
  Future<BackupExportResult> shareBackup({
    required String deviceId,
    required String businessName,
    required String currency,
  }) =>
      _service.shareBackup(
        deviceId: deviceId,
        businessName: businessName,
        currency: currency,
      );

  @override
  Future<BackupPayload?> pickAndParseBackupFile() =>
      _service.pickAndParseBackupFile();

  @override
  Future<BackupImportResult> importPayload(
    BackupPayload payload, {
    required BackupImportMode mode,
    required int tombstoneNowMs,
  }) =>
      _service.importPayload(
        payload,
        mode: mode,
        tombstoneNowMs: tombstoneNowMs,
      );

  @override
  Future<void> cleanupStaleTempFiles() => _service.cleanupStaleTempFiles();
}
