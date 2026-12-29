import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/blood_engine.dart';
import '../data/google_drive_sync.dart';
import '../data/local_backup_service.dart';
import '../data/local_db.dart';
import '../data/sync_service.dart';
import '../domain/ports.dart';
import '../models/ledger_models.dart';

class LedgerController extends ChangeNotifier {
  LedgerController({
    LedgerRepository? repo,
    BloodServerSyncPort? bloodServerSync,
    GoogleDriveSyncPort? googleDriveSync,
    BackupGateway? backupGateway,
    Duration autoSyncDelay = defaultAutoSyncDelay,
    Duration maxAutoSyncWait = const Duration(minutes: 10),
  })  : _repo = repo ?? LocalDatabaseRepository(LocalDatabase.instance),
        _bloodServerSync = bloodServerSync ?? DefaultBloodServerSyncPort(SyncService()),
        _googleDriveSync =
            googleDriveSync ?? DefaultGoogleDriveSyncPort(GoogleDriveSyncService()),
        _backupGateway = backupGateway ?? DefaultBackupGateway(LocalBackupService()),
        _autoSyncDelay = autoSyncDelay,
        _maxAutoSyncWait = maxAutoSyncWait;

  static const Duration defaultAutoSyncDelay = Duration(minutes: 3);
  static const int _maxHlcForwardSkewMs = 86400000;

  final LedgerRepository _repo;
  final BloodServerSyncPort _bloodServerSync;
  final GoogleDriveSyncPort _googleDriveSync;
  final BackupGateway _backupGateway;
  final Duration _autoSyncDelay;
  final Duration _maxAutoSyncWait;
  final Uuid _uuid = const Uuid();

  static const String _prefServerUrl = 'kunnash_server_url';
  static const String _prefBusinessName = 'kunnash_business_name';
  static const String _prefCurrency = 'kunnash_currency';
  static const String _prefDeviceId = 'kunnash_device_id';
  static const String _prefLastSyncMs = 'kunnash_last_sync_ms';
  static const String _prefLastSyncSeq = 'kunnash_last_sync_seq';
  static const String _prefServerEpoch = 'kunnash_server_epoch';
  static const String _prefServerAuthToken = 'kunnash_server_auth_token';
  static const String _prefHlcWatermarkMs = 'kunnash_hlc_watermark_ms';
  static const String _prefAutoSync = 'kunnash_auto_sync';
  static const String _prefSyncMode = 'kunnash_sync_mode';
  static const String _prefLastLocalBackupMs = 'kunnash_last_local_backup_ms';

  bool _initialized = false;
  bool get initialized => _initialized;

  LedgerType _activeLedger = LedgerType.customer;
  LedgerType get activeLedger => _activeLedger;

  BalanceFilter _filter = BalanceFilter.all;
  BalanceFilter get filter => _filter;

  String _searchQuery = '';
  String get searchQuery => _searchQuery;

  List<ContactSummary> _customerSummaries = const [];
  List<ContactSummary> _supplierSummaries = const [];

  String _serverUrl = 'http://10.0.2.2:8080';
  String get serverUrl => _serverUrl;

  String _serverAuthToken = '';
  String get serverAuthToken => _serverAuthToken;

  String _businessName = 'عمر كناش';
  String get businessName => _businessName;

  String _currency = 'ج.م';
  String get currency => _currency;

  String _deviceId = '';
  String get deviceId => _deviceId;

  int _lastSyncMs = 0;
  int get lastSyncMs => _lastSyncMs;

  int _lastSyncSeq = 0;
  int get lastSyncSeq => _lastSyncSeq;

  String _serverEpoch = '';
  String get serverEpoch => _serverEpoch;

  int _hlcWatermarkMs = 0;

  int _lastLocalBackupMs = 0;
  int get lastLocalBackupMs => _lastLocalBackupMs;

  bool _autoSync = true;
  bool get autoSync => _autoSync;

  SyncProviderMode _syncMode = SyncProviderMode.googleDrive;
  SyncProviderMode get syncMode => _syncMode;

  GoogleAccountInfo? _googleAccount;
  GoogleAccountInfo? get googleAccount => _googleAccount;
  bool get isGoogleSignedIn => _googleAccount != null;

  SyncStatus _syncStatus = SyncStatus.idle;
  SyncStatus get syncStatus => _syncStatus;

  String? _lastSyncError;
  String? get lastSyncError => _lastSyncError;

  int _unsyncedCount = 0;
  int get unsyncedCount => _unsyncedCount;
  bool get hasUnsyncedData => _unsyncedCount > 0;

  Timer? _autoSyncTimer;
  int? _nextAutoSyncAtMs;
  int? get nextAutoSyncAtMs => _nextAutoSyncAtMs;
  bool get hasScheduledAutoSync => _autoSyncTimer?.isActive ?? false;
  int? _firstDirtyAtMs;

  @protected
  bool get canAutoSyncTarget => _syncMode == SyncProviderMode.googleDrive
      ? _googleAccount != null
      : _serverUrl.trim().isNotEmpty;

  bool _syncInProgress = false;

  int _nextHlcMs() {
    final wallMs = DateTime.now().millisecondsSinceEpoch;
    final candidate = math.max(wallMs, _hlcWatermarkMs + 1);
    final bounded = math.min(candidate, wallMs + _maxHlcForwardSkewMs);
    _hlcWatermarkMs = bounded;
    unawaited(_persistHlcWatermark(bounded));
    return bounded;
  }

  Future<void> _persistHlcWatermark(int value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefHlcWatermarkMs, value);
    } catch (_) {
      // Non-fatal persistence miss; watermark remains in memory.
    }
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = prefs.getString(_prefServerUrl) ?? 'http://10.0.2.2:8080';
    _serverAuthToken = prefs.getString(_prefServerAuthToken) ?? '';
    final savedBusinessName = prefs.getString(_prefBusinessName);
    _businessName = (savedBusinessName == null ||
            savedBusinessName.trim().isEmpty ||
            savedBusinessName.trim() == 'كناش بلوط')
        ? 'عمر كناش'
        : savedBusinessName;
    _currency = prefs.getString(_prefCurrency) ?? 'ج.م';
    _lastSyncMs = prefs.getInt(_prefLastSyncMs) ?? 0;
    _lastSyncSeq = prefs.getInt(_prefLastSyncSeq) ?? 0;
    _serverEpoch = prefs.getString(_prefServerEpoch) ?? '';
    _hlcWatermarkMs = prefs.getInt(_prefHlcWatermarkMs) ?? 0;
    _lastLocalBackupMs = prefs.getInt(_prefLastLocalBackupMs) ?? 0;
    _autoSync = prefs.getBool(_prefAutoSync) ?? true;
    _syncMode = SyncProviderMode.fromWire(prefs.getString(_prefSyncMode));
    var dev = prefs.getString(_prefDeviceId) ?? '';
    if (dev.isEmpty) {
      dev = 'dev_${_uuid.v4().substring(0, 12)}';
      await prefs.setString(_prefDeviceId, dev);
    }
    _deviceId = dev;

    try {
      await _backupGateway.cleanupStaleTempFiles();
    } catch (_) {
      // Ignore temp cleanup I/O failures on startup.
    }

    await reload();
    _initialized = true;
    notifyListeners();

    if (_syncMode == SyncProviderMode.googleDrive) {
      _googleAccount = await _googleDriveSync.signInSilently();
      notifyListeners();
      if (_autoSync && _googleAccount != null) {
        unawaited(syncNow());
      }
    } else if (_autoSync && _serverUrl.trim().isNotEmpty) {
      unawaited(syncNow());
    }
  }

  Future<void> reload() async {
    final grouped = await _repo.buildAllSummaries();
    _customerSummaries = grouped[LedgerType.customer] ?? const [];
    _supplierSummaries = grouped[LedgerType.supplier] ?? const [];
    _unsyncedCount = await _repo.getUnsyncedCount();
    if (!_syncInProgress) {
      if (_unsyncedCount > 0 &&
          _syncStatus != SyncStatus.offline &&
          _syncStatus != SyncStatus.error) {
        _syncStatus = SyncStatus.pending;
      } else if (_unsyncedCount == 0 && _syncStatus == SyncStatus.pending) {
        _syncStatus = _lastSyncMs > 0 ? SyncStatus.synced : SyncStatus.idle;
      }
    }
    notifyListeners();
  }

  void setActiveLedger(LedgerType type) {
    if (_activeLedger == type) return;
    _activeLedger = type;
    notifyListeners();
  }

  void setFilter(BalanceFilter next) {
    if (_filter == next) return;
    _filter = next;
    notifyListeners();
  }

  void setSearchQuery(String q) {
    _searchQuery = q;
    notifyListeners();
  }

  List<ContactSummary> summariesFor(LedgerType type) {
    return type == LedgerType.customer ? _customerSummaries : _supplierSummaries;
  }

  List<ContactSummary> get filteredSummaries {
    final source = summariesFor(_activeLedger);
    final q = _searchQuery.trim().toLowerCase();
    return source.where((s) {
      if (_filter == BalanceFilter.receivable && s.balanceStatus <= 0) return false;
      if (_filter == BalanceFilter.payable && s.balanceStatus >= 0) return false;
      if (_filter == BalanceFilter.settled && s.balanceStatus != 0) return false;
      if (q.isNotEmpty) {
        final inName = s.contact.name.toLowerCase().contains(q);
        final inPhone = s.contact.phone.toLowerCase().contains(q);
        if (!inName && !inPhone) return false;
      }
      return true;
    }).toList();
  }

  /// Total receivable (لك) for the specified ledger.
  int totalReceivable(LedgerType type) {
    int sum = 0;
    for (final s in summariesFor(type)) {
      if (s.netBalance > 0) sum += s.netBalance;
    }
    return sum;
  }

  /// Total payable (عليك) for the specified ledger (returned as positive magnitude).
  int totalPayable(LedgerType type) {
    int sum = 0;
    for (final s in summariesFor(type)) {
      if (s.netBalance < 0) sum += s.netBalance.abs();
    }
    return sum;
  }

  int netTotal(LedgerType type) {
    return BloodEngine.instance.computeBalance(
      totalReceivable(type),
      totalPayable(type),
    );
  }

  ContactSummary? summaryById(String contactId) {
    for (final s in summariesFor(LedgerType.customer)) {
      if (s.contact.id == contactId) return s;
    }
    for (final s in summariesFor(LedgerType.supplier)) {
      if (s.contact.id == contactId) return s;
    }
    return null;
  }

  Future<List<LedgerTransaction>> getTransactionsForContact(String contactId) {
    return _repo.getTransactionsForContact(contactId);
  }

  Future<Contact> addContact({
    required LedgerType ledgerType,
    required String name,
    required String phone,
    String avatarPreset = '',
    String? sourceAvatarPath,
  }) async {
    final now = _nextHlcMs();
    String avatarImageId = '';
    String savedAvatarPath = '';
    String effectivePreset = avatarPreset;
    if (sourceAvatarPath != null && sourceAvatarPath.trim().isNotEmpty) {
      avatarImageId = 'av_${_uuid.v4().replaceAll('-', '')}';
      savedAvatarPath = await _repo.saveLocalImageCopy(avatarImageId, sourceAvatarPath);
      effectivePreset = '';
    }
    final contact = Contact(
      id: 'c_${_uuid.v4()}',
      ledgerType: ledgerType,
      name: name.trim(),
      phone: phone.trim(),
      createdAtMs: now,
      updatedAtMs: now,
      avatarPreset: effectivePreset,
      avatarImageId: avatarImageId,
      avatarImagePath: savedAvatarPath,
      synced: false,
    );
    await _repo.upsertContact(contact);
    await reload();
    scheduleAutoSync();
    return contact;
  }

  Future<void> updateContact(
    Contact existing, {
    required String name,
    required String phone,
    String? avatarPreset,
    String? sourceAvatarPath,
    bool removeAvatar = false,
  }) async {
    final now = _nextHlcMs();
    String nextPreset = existing.avatarPreset;
    String nextAvatarId = existing.avatarImageId;
    String nextAvatarPath = existing.avatarImagePath;
    String? oldPathToClean;

    if (removeAvatar) {
      if (existing.avatarImagePath.isNotEmpty) {
        oldPathToClean = existing.avatarImagePath;
      }
      nextPreset = '';
      nextAvatarId = '';
      nextAvatarPath = '';
    } else if (sourceAvatarPath != null && sourceAvatarPath.trim().isNotEmpty) {
      if (existing.avatarImagePath.isNotEmpty) {
        oldPathToClean = existing.avatarImagePath;
      }
      nextAvatarId = 'av_${_uuid.v4().replaceAll('-', '')}';
      nextAvatarPath = await _repo.saveLocalImageCopy(nextAvatarId, sourceAvatarPath);
      nextPreset = '';
    } else if (avatarPreset != null) {
      nextPreset = avatarPreset;
      if (avatarPreset.isNotEmpty) {
        if (existing.avatarImagePath.isNotEmpty) {
          oldPathToClean = existing.avatarImagePath;
        }
        nextAvatarId = '';
        nextAvatarPath = '';
      }
    }

    final updated = existing.copyWith(
      name: name.trim(),
      phone: phone.trim(),
      updatedAtMs: now,
      avatarPreset: nextPreset,
      avatarImageId: nextAvatarId,
      avatarImagePath: nextAvatarPath,
      synced: false,
    );
    await _repo.upsertContact(updated);
    if (oldPathToClean != null) {
      await _repo.cleanupUnreferencedImages([oldPathToClean]);
    }
    await reload();
    scheduleAutoSync();
  }

  Future<void> deleteContact(Contact existing) async {
    final now = _nextHlcMs();
    final removed = await _repo.deleteContactCascade(existing, now);
    await _repo.cleanupUnreferencedImages(removed);
    await reload();
    scheduleAutoSync();
  }

  Future<LedgerTransaction> addTransaction({
    required String contactId,
    required TxDirection direction,
    required int amountPiasters,
    required String note,
    String? sourceImagePath,
    int? occurredAtMs,
  }) async {
    if (!BloodEngine.instance.validateAmount(amountPiasters)) {
      throw ArgumentError('المبلغ غير صحيح');
    }
    final now = _nextHlcMs();
    String imageId = '';
    String savedPath = '';
    if (sourceImagePath != null && sourceImagePath.trim().isNotEmpty) {
      imageId = 'img_${_uuid.v4().replaceAll('-', '')}';
      savedPath = await _repo.saveLocalImageCopy(imageId, sourceImagePath);
    }

    final tx = LedgerTransaction(
      id: 't_${_uuid.v4()}',
      contactId: contactId,
      direction: direction,
      amountPiasters: amountPiasters,
      note: note.trim(),
      imageId: imageId,
      imagePath: savedPath,
      occurredAtMs: occurredAtMs ?? now,
      createdAtMs: now,
      updatedAtMs: now,
      synced: false,
    );
    await _repo.upsertTransaction(tx);
    await reload();
    scheduleAutoSync();
    return tx;
  }

  Future<void> updateTransaction(
    LedgerTransaction existing, {
    required TxDirection direction,
    required int amountPiasters,
    required String note,
    required int occurredAtMs,
    String? newSourceImagePath,
    bool removeImage = false,
  }) async {
    if (!BloodEngine.instance.validateAmount(amountPiasters)) {
      throw ArgumentError('المبلغ غير صحيح');
    }
    final now = _nextHlcMs();
    String imageId = existing.imageId;
    String imagePath = existing.imagePath;
    String? oldPathToClean;

    if (removeImage) {
      if (existing.imagePath.isNotEmpty) oldPathToClean = existing.imagePath;
      imageId = '';
      imagePath = '';
    } else if (newSourceImagePath != null && newSourceImagePath.trim().isNotEmpty) {
      if (existing.imagePath.isNotEmpty) oldPathToClean = existing.imagePath;
      imageId = 'img_${_uuid.v4().replaceAll('-', '')}';
      imagePath = await _repo.saveLocalImageCopy(imageId, newSourceImagePath);
    }

    await _repo.upsertTransaction(
      existing.copyWith(
        direction: direction,
        amountPiasters: amountPiasters,
        note: note.trim(),
        occurredAtMs: occurredAtMs,
        imageId: imageId,
        imagePath: imagePath,
        updatedAtMs: now,
        synced: false,
      ),
    );
    if (oldPathToClean != null) {
      await _repo.cleanupUnreferencedImages([oldPathToClean]);
    }
    await reload();
    scheduleAutoSync();
  }

  Future<void> deleteTransaction(LedgerTransaction existing) async {
    final now = _nextHlcMs();
    final removed = await _repo.tombstoneTransaction(existing, now);
    await _repo.cleanupUnreferencedImages(removed);
    await reload();
    scheduleAutoSync();
  }

  Future<void> setSyncMode(SyncProviderMode mode) async {
    if (_syncMode == mode) return;
    _syncMode = mode;
    _lastSyncError = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefSyncMode, mode.wire);
    notifyListeners();
  }

  Future<void> setAutoSync(bool value) async {
    _autoSync = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefAutoSync, value);
    if (!_autoSync) {
      cancelScheduledAutoSync();
    } else if (hasUnsyncedData && !hasScheduledAutoSync) {
      scheduleAutoSync();
    }
    notifyListeners();
  }

  Future<GoogleAccountInfo?> signInWithGoogle() async {
    try {
      final account = await _googleDriveSync.signIn();
      if (account == null) return null;
      _googleAccount = account;
      _syncMode = SyncProviderMode.googleDrive;
      _lastSyncError = null;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefSyncMode, SyncProviderMode.googleDrive.wire);
      notifyListeners();
      await syncNow(forceDownloadAll: true);
      return account;
    } catch (e) {
      _syncStatus = SyncStatus.error;
      _lastSyncError = e.toString().replaceFirst('Bad state: ', '');
      notifyListeners();
      rethrow;
    }
  }

  Future<void> signOutGoogle() async {
    await _googleDriveSync.signOut();
    cancelScheduledAutoSync();
    _googleAccount = null;
    _syncStatus = _unsyncedCount > 0 ? SyncStatus.pending : SyncStatus.idle;
    _lastSyncError = null;
    notifyListeners();
  }

  Future<SyncResult?> restoreFromCloud() async {
    _lastSyncSeq = 0;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefLastSyncSeq, 0);
    return syncNow(forceDownloadAll: true);
  }

  Future<void> updateSettings({
    required String serverUrl,
    required String businessName,
    required String currency,
    required bool autoSync,
    SyncProviderMode? syncMode,
    String? serverAuthToken,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = serverUrl.trim();
    _businessName = businessName.trim().isEmpty ? 'عمر كناش' : businessName.trim();
    _currency = currency.trim().isEmpty ? 'ج.م' : currency.trim();
    _autoSync = autoSync;
    if (syncMode != null) {
      _syncMode = syncMode;
      await prefs.setString(_prefSyncMode, _syncMode.wire);
    }
    if (serverAuthToken != null) {
      _serverAuthToken = serverAuthToken.trim();
      await prefs.setString(_prefServerAuthToken, _serverAuthToken);
    }

    await prefs.setString(_prefServerUrl, _serverUrl);
    await prefs.setString(_prefBusinessName, _businessName);
    await prefs.setString(_prefCurrency, _currency);
    await prefs.setBool(_prefAutoSync, _autoSync);
    if (!_autoSync) {
      cancelScheduledAutoSync();
    } else if (hasUnsyncedData && !hasScheduledAutoSync) {
      scheduleAutoSync();
    }
    notifyListeners();
  }

  Future<BackupExportResult> exportBackupToDevice() async {
    final result = await _backupGateway.saveToDevice(
      deviceId: _deviceId,
      businessName: _businessName,
      currency: _currency,
    );
    if (!result.cancelled) {
      _lastLocalBackupMs = DateTime.now().millisecondsSinceEpoch;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefLastLocalBackupMs, _lastLocalBackupMs);
      notifyListeners();
    }
    return result;
  }

  Future<BackupExportResult> shareBackupFile() async {
    final result = await _backupGateway.shareBackup(
      deviceId: _deviceId,
      businessName: _businessName,
      currency: _currency,
    );
    _lastLocalBackupMs = DateTime.now().millisecondsSinceEpoch;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefLastLocalBackupMs, _lastLocalBackupMs);
    notifyListeners();
    return result;
  }

  Future<BackupPayload?> pickLocalBackupFile() {
    return _backupGateway.pickAndParseBackupFile();
  }

  Future<BackupImportResult> applyLocalBackup(
    BackupPayload payload, {
    required BackupImportMode mode,
  }) async {
    final result = await _backupGateway.importPayload(
      payload,
      mode: mode,
      tombstoneNowMs: _nextHlcMs(),
    );
    final prefs = await SharedPreferences.getInstance();
    if (mode == BackupImportMode.replace) {
      _lastSyncSeq = 0;
      await prefs.setInt(_prefLastSyncSeq, 0);
    }
    if (payload.businessName != null &&
        payload.businessName!.trim().isNotEmpty &&
        (mode == BackupImportMode.replace || _businessName == 'عمر كناش')) {
      _businessName = payload.businessName!.trim();
      await prefs.setString(_prefBusinessName, _businessName);
    }
    if (payload.currency != null &&
        payload.currency!.trim().isNotEmpty &&
        (mode == BackupImportMode.replace || _currency == 'ج.م')) {
      _currency = payload.currency!.trim();
      await prefs.setString(_prefCurrency, _currency);
    }
    await reload();
    scheduleAutoSync();
    return result;
  }

  Future<bool> testServerConnection(String url) => _bloodServerSync.testConnection(url);

  @protected
  void cancelScheduledAutoSync() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = null;
    _nextAutoSyncAtMs = null;
  }

  @protected
  void scheduleAutoSync() {
    cancelScheduledAutoSync();
    if (!_autoSync || !canAutoSyncTarget) {
      notifyListeners();
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    _firstDirtyAtMs ??= now;
    final remainingMax = (_firstDirtyAtMs! + _maxAutoSyncWait.inMilliseconds) - now;
    final delayMs = math.max(0, math.min(_autoSyncDelay.inMilliseconds, remainingMax));
    _nextAutoSyncAtMs = now + delayMs;
    _autoSyncTimer = Timer(Duration(milliseconds: delayMs), () {
      _autoSyncTimer = null;
      _nextAutoSyncAtMs = null;
      _firstDirtyAtMs = null;
      unawaited(syncNow());
    });
    notifyListeners();
  }

  Future<SyncResult?> syncNow({bool forceDownloadAll = false}) {
    return _syncNowInternal(
      forceDownloadAll: forceDownloadAll,
      allowEpochRetry: true,
    );
  }

  Future<SyncResult?> _syncNowInternal({
    required bool forceDownloadAll,
    required bool allowEpochRetry,
  }) async {
    if (_syncInProgress) return null;
    if (_syncMode == SyncProviderMode.bloodServer && _serverUrl.trim().isEmpty) {
      _syncStatus = SyncStatus.error;
      _lastSyncError = 'يرجى إدخال رابط سيرفر Blood في الإعدادات أولاً';
      notifyListeners();
      return SyncResult(
        ok: false,
        recordsOk: false,
        serverTimeMs: _lastSyncMs,
        pushedContacts: 0,
        pushedTransactions: 0,
        pulledContacts: 0,
        pulledTransactions: 0,
        uploadedImages: 0,
        downloadedImages: 0,
        errorMessage: _lastSyncError,
      );
    }

    cancelScheduledAutoSync();
    _syncInProgress = true;
    _syncStatus = SyncStatus.syncing;
    _lastSyncError = null;
    notifyListeners();

    bool retryEpoch = false;
    String? nextEpochOnRetry;
    SyncResult? resultToReturn;
    try {
      final result = _syncMode == SyncProviderMode.googleDrive
          ? await _googleDriveSync.syncAll(
              deviceId: _deviceId,
              lastSyncMs: _lastSyncMs,
              forceDownloadAll: forceDownloadAll,
            )
          : await _bloodServerSync.syncAll(
              serverUrl: _serverUrl,
              deviceId: _deviceId,
              lastSyncMs: _lastSyncMs,
              lastSyncSeq: forceDownloadAll ? 0 : _lastSyncSeq,
              authToken: _serverAuthToken,
              expectedServerEpoch: _serverEpoch,
            );

      if (result.serverEpochChanged && allowEpochRetry) {
        _lastSyncSeq = 0;
        _serverEpoch = result.serverEpoch;
        nextEpochOnRetry = result.serverEpoch;
        retryEpoch = true;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_prefLastSyncSeq, 0);
        await prefs.setString(_prefServerEpoch, _serverEpoch);
      } else if (result.recordsOk) {
        await _repo.markRecordsSynced(
          contactVersions: result.syncedContactVersions,
          txVersions: result.syncedTxVersions,
        );
        _lastSyncMs = result.serverTimeMs;
        if (result.serverSeq > _lastSyncSeq || forceDownloadAll) {
          _lastSyncSeq = result.serverSeq;
        }
        if (result.serverEpoch.isNotEmpty) {
          _serverEpoch = result.serverEpoch;
        }
        if (result.maxRemoteUpdatedAtMs > _hlcWatermarkMs) {
          _hlcWatermarkMs = result.maxRemoteUpdatedAtMs;
        }
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_prefLastSyncMs, _lastSyncMs);
        await prefs.setInt(_prefLastSyncSeq, _lastSyncSeq);
        if (_serverEpoch.isNotEmpty) {
          await prefs.setString(_prefServerEpoch, _serverEpoch);
        }
        await prefs.setInt(_prefHlcWatermarkMs, _hlcWatermarkMs);
        await reload();

        if (!result.ok) {
          _syncStatus = SyncStatus.pending;
          _lastSyncError = result.mediaError ?? result.errorMessage;
          scheduleAutoSync();
        } else if (_unsyncedCount == 0) {
          _syncStatus = SyncStatus.synced;
          _lastSyncError = null;
          _firstDirtyAtMs = null;
        } else {
          _syncStatus = SyncStatus.pending;
          scheduleAutoSync();
        }
        resultToReturn = result;
      } else {
        _syncStatus = SyncStatus.offline;
        _lastSyncError = result.errorMessage;
        resultToReturn = result;
      }
    } finally {
      _syncInProgress = false;
      notifyListeners();
    }
    if (retryEpoch && nextEpochOnRetry != null) {
      return _syncNowInternal(
        forceDownloadAll: true,
        allowEpochRetry: false,
      );
    }
    return resultToReturn;
  }

  @override
  void dispose() {
    cancelScheduledAutoSync();
    super.dispose();
  }
}
