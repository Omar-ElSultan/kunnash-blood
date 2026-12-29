import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/blood_engine.dart';
import '../data/google_drive_sync.dart';
import '../data/local_backup_service.dart';
import '../data/local_db.dart';
import '../data/sync_service.dart';
import '../models/ledger_models.dart';

class LedgerController extends ChangeNotifier {
  LedgerController({
    LocalDatabase? db,
    SyncService? syncService,
    GoogleDriveSyncService? googleDriveSync,
    LocalBackupService? localBackupService,
    Duration autoSyncDelay = defaultAutoSyncDelay,
  })  : _db = db ?? LocalDatabase.instance,
        _syncService = syncService ?? SyncService(),
        _googleDriveSync = googleDriveSync ?? GoogleDriveSyncService(),
        _localBackup = localBackupService ?? LocalBackupService(),
        _autoSyncDelay = autoSyncDelay;

  static const Duration defaultAutoSyncDelay = Duration(minutes: 3);

  final LocalDatabase _db;
  final SyncService _syncService;
  final GoogleDriveSyncService _googleDriveSync;
  final LocalBackupService _localBackup;
  final Duration _autoSyncDelay;
  final Uuid _uuid = const Uuid();

  static const String _prefServerUrl = 'kunnash_server_url';
  static const String _prefBusinessName = 'kunnash_business_name';
  static const String _prefCurrency = 'kunnash_currency';
  static const String _prefDeviceId = 'kunnash_device_id';
  static const String _prefLastSyncMs = 'kunnash_last_sync_ms';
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

  String _businessName = 'عمر كناش';
  String get businessName => _businessName;

  String _currency = 'ج.م';
  String get currency => _currency;

  String _deviceId = '';
  String get deviceId => _deviceId;

  int _lastSyncMs = 0;
  int get lastSyncMs => _lastSyncMs;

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

  @protected
  bool get canAutoSyncTarget => _syncMode == SyncProviderMode.googleDrive
      ? _googleAccount != null
      : _serverUrl.trim().isNotEmpty;

  bool _syncInProgress = false;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = prefs.getString(_prefServerUrl) ?? 'http://10.0.2.2:8080';
    final savedBusinessName = prefs.getString(_prefBusinessName);
    _businessName = (savedBusinessName == null ||
            savedBusinessName.trim().isEmpty ||
            savedBusinessName.trim() == 'كناش بلوط')
        ? 'عمر كناش'
        : savedBusinessName;
    _currency = prefs.getString(_prefCurrency) ?? 'ج.م';
    _lastSyncMs = prefs.getInt(_prefLastSyncMs) ?? 0;
    _lastLocalBackupMs = prefs.getInt(_prefLastLocalBackupMs) ?? 0;
    _autoSync = prefs.getBool(_prefAutoSync) ?? true;
    _syncMode = SyncProviderMode.fromWire(prefs.getString(_prefSyncMode));
    var dev = prefs.getString(_prefDeviceId) ?? '';
    if (dev.isEmpty) {
      dev = 'dev_${_uuid.v4().substring(0, 12)}';
      await prefs.setString(_prefDeviceId, dev);
    }
    _deviceId = dev;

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
    _customerSummaries = await _db.buildSummaries(LedgerType.customer);
    _supplierSummaries = await _db.buildSummaries(LedgerType.supplier);
    _unsyncedCount = await _db.getUnsyncedCount();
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
    return _db.getTransactionsForContact(contactId);
  }

  Future<Contact> addContact({
    required LedgerType ledgerType,
    required String name,
    required String phone,
    String avatarPreset = '',
    String? sourceAvatarPath,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    String avatarImageId = '';
    String savedAvatarPath = '';
    String effectivePreset = avatarPreset;
    if (sourceAvatarPath != null && sourceAvatarPath.trim().isNotEmpty) {
      avatarImageId = 'av_${_uuid.v4().replaceAll('-', '')}';
      savedAvatarPath = await _db.saveLocalImageCopy(avatarImageId, sourceAvatarPath);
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
    await _db.upsertContact(contact);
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
    final now = DateTime.now().millisecondsSinceEpoch;
    String nextPreset = existing.avatarPreset;
    String nextAvatarId = existing.avatarImageId;
    String nextAvatarPath = existing.avatarImagePath;

    if (removeAvatar) {
      nextPreset = '';
      nextAvatarId = '';
      nextAvatarPath = '';
    } else if (sourceAvatarPath != null && sourceAvatarPath.trim().isNotEmpty) {
      nextAvatarId = 'av_${_uuid.v4().replaceAll('-', '')}';
      nextAvatarPath = await _db.saveLocalImageCopy(nextAvatarId, sourceAvatarPath);
      nextPreset = '';
    } else if (avatarPreset != null) {
      nextPreset = avatarPreset;
      if (avatarPreset.isNotEmpty) {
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
    await _db.upsertContact(updated);
    await reload();
    scheduleAutoSync();
  }

  Future<void> deleteContact(Contact existing) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.upsertContact(
      existing.copyWith(deleted: true, updatedAtMs: now, synced: false),
    );
    final txs = await _db.getTransactionsForContact(existing.id);
    for (final tx in txs) {
      await _db.upsertTransaction(
        tx.copyWith(deleted: true, updatedAtMs: now, synced: false),
      );
    }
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
    final now = DateTime.now().millisecondsSinceEpoch;
    String imageId = '';
    String savedPath = '';
    if (sourceImagePath != null && sourceImagePath.trim().isNotEmpty) {
      imageId = 'img_${_uuid.v4().replaceAll('-', '')}';
      savedPath = await _db.saveLocalImageCopy(imageId, sourceImagePath);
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
    await _db.upsertTransaction(tx);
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
    final now = DateTime.now().millisecondsSinceEpoch;
    String imageId = existing.imageId;
    String imagePath = existing.imagePath;

    if (removeImage) {
      imageId = '';
      imagePath = '';
    } else if (newSourceImagePath != null && newSourceImagePath.trim().isNotEmpty) {
      imageId = 'img_${_uuid.v4().replaceAll('-', '')}';
      imagePath = await _db.saveLocalImageCopy(imageId, newSourceImagePath);
    }

    await _db.upsertTransaction(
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
    await reload();
    scheduleAutoSync();
  }

  Future<void> deleteTransaction(LedgerTransaction existing) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.upsertTransaction(
      existing.copyWith(deleted: true, updatedAtMs: now, synced: false),
    );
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

  Future<SyncResult?> restoreFromCloud() {
    return syncNow(forceDownloadAll: true);
  }

  Future<void> updateSettings({
    required String serverUrl,
    required String businessName,
    required String currency,
    required bool autoSync,
    SyncProviderMode? syncMode,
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
    final result = await _localBackup.saveToDevice(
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
    final result = await _localBackup.shareBackup(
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
    return _localBackup.pickAndParseBackupFile();
  }

  Future<BackupImportResult> applyLocalBackup(
    BackupPayload payload, {
    required BackupImportMode mode,
  }) async {
    final result = await _localBackup.importPayload(payload, mode: mode);
    final prefs = await SharedPreferences.getInstance();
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

  Future<bool> testServerConnection(String url) => _syncService.testConnection(url);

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
    _nextAutoSyncAtMs = DateTime.now().add(_autoSyncDelay).millisecondsSinceEpoch;
    _autoSyncTimer = Timer(_autoSyncDelay, () {
      _autoSyncTimer = null;
      _nextAutoSyncAtMs = null;
      unawaited(syncNow());
    });
    notifyListeners();
  }

  Future<SyncResult?> syncNow({bool forceDownloadAll = false}) async {
    if (_syncInProgress) return null;
    if (_syncMode == SyncProviderMode.bloodServer && _serverUrl.trim().isEmpty) {
      _syncStatus = SyncStatus.error;
      _lastSyncError = 'يرجى إدخال رابط سيرفر Blood في الإعدادات أولاً';
      notifyListeners();
      return SyncResult(
        ok: false,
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
    final syncStartedAtMs = DateTime.now().millisecondsSinceEpoch;
    _syncInProgress = true;
    _syncStatus = SyncStatus.syncing;
    _lastSyncError = null;
    notifyListeners();

    try {
      final result = _syncMode == SyncProviderMode.googleDrive
          ? await _googleDriveSync.syncAll(
              deviceId: _deviceId,
              lastSyncMs: _lastSyncMs,
              forceDownloadAll: forceDownloadAll,
            )
          : await _syncService.syncAll(
              serverUrl: _serverUrl,
              deviceId: _deviceId,
              lastSyncMs: forceDownloadAll ? 0 : _lastSyncMs,
            );
      if (result.ok) {
        await _db.markSyncedUpTo(syncStartedAtMs);
        _lastSyncMs = result.serverTimeMs;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_prefLastSyncMs, _lastSyncMs);
        await reload();
        if (_unsyncedCount == 0) {
          _syncStatus = SyncStatus.synced;
          _lastSyncError = null;
        } else {
          _syncStatus = SyncStatus.pending;
          scheduleAutoSync();
        }
      } else {
        _syncStatus = SyncStatus.offline;
        _lastSyncError = result.errorMessage;
      }
      return result;
    } finally {
      _syncInProgress = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    cancelScheduledAutoSync();
    super.dispose();
  }
}
