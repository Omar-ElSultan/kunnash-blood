import 'dart:ffi';
import 'dart:io' show Platform;

typedef _VersionC = Int64 Function();
typedef _VersionDart = int Function();

typedef _ValidateAmountC = Int32 Function(Int64 amountPiasters);
typedef _ValidateAmountDart = int Function(int amountPiasters);

typedef _ComputeBalanceC = Int64 Function(Int64 totalGiven, Int64 totalReceived);
typedef _ComputeBalanceDart = int Function(int totalGiven, int totalReceived);

typedef _BalanceStatusC = Int32 Function(Int64 netPiasters);
typedef _BalanceStatusDart = int Function(int netPiasters);

typedef _ApplyTxC = Int64 Function(Int64 currentNet, Int64 amountPiasters, Int32 direction);
typedef _ApplyTxDart = int Function(int currentNet, int amountPiasters, int direction);

typedef _LwwWinnerC = Int32 Function(
  Int64 localUpdatedMs,
  Int64 remoteUpdatedMs,
  Int32 localDeleted,
  Int32 remoteDeleted,
);
typedef _LwwWinnerDart = int Function(
  int localUpdatedMs,
  int remoteUpdatedMs,
  int localDeleted,
  int remoteDeleted,
);

/// Bridge to the Blood-compiled native library `libkunnash_core.so` (arm64-v8a).
/// Falls back to bit-identical Dart logic on unsupported hosts (e.g. Windows tests
/// or x86_64 emulators) because Blood v0.0.26 supports `android-arm64` for Android.
class BloodEngine {
  BloodEngine._() {
    _tryBindNative();
  }

  static final BloodEngine instance = BloodEngine._();

  bool _isNativeLoaded = false;
  bool get isNativeLoaded => _isNativeLoaded;

  _VersionDart? _versionFn;
  _ValidateAmountDart? _validateAmountFn;
  _ComputeBalanceDart? _computeBalanceFn;
  _BalanceStatusDart? _balanceStatusFn;
  _ApplyTxDart? _applyTxFn;
  _LwwWinnerDart? _lwwWinnerFn;

  void _tryBindNative() {
    try {
      if (!Platform.isAndroid) return;
      final lib = DynamicLibrary.open('libkunnash_core.so');
      _versionFn = lib.lookupFunction<_VersionC, _VersionDart>('kunnash_core_version');
      _validateAmountFn = lib.lookupFunction<_ValidateAmountC, _ValidateAmountDart>(
        'kunnash_validate_amount',
      );
      _computeBalanceFn = lib.lookupFunction<_ComputeBalanceC, _ComputeBalanceDart>(
        'kunnash_compute_balance',
      );
      _balanceStatusFn = lib.lookupFunction<_BalanceStatusC, _BalanceStatusDart>(
        'kunnash_balance_status',
      );
      _applyTxFn = lib.lookupFunction<_ApplyTxC, _ApplyTxDart>('kunnash_apply_transaction');
      _lwwWinnerFn = lib.lookupFunction<_LwwWinnerC, _LwwWinnerDart>('kunnash_lww_winner');
      _isNativeLoaded = true;
    } catch (_) {
      _isNativeLoaded = false;
    }
  }

  /// Returns ABI version (100 = v1.0.0).
  int get engineVersion => _versionFn?.call() ?? 100;

  String get engineModeLabel =>
      _isNativeLoaded ? 'محرك Blood أصلي (arm64-v8a)' : 'وضع التوافق (Dart)';

  /// Validates amount in minor units (piasters / halalas).
  bool validateAmount(int amountPiasters) {
    final fn = _validateAmountFn;
    if (fn != null) {
      return fn(amountPiasters) == 1;
    }
    return amountPiasters > 0 && amountPiasters <= 99999999999;
  }

  /// Computes net balance: positive = لك (receivable), negative = عليك (payable), 0 = متصفي.
  int computeBalance(int totalGiven, int totalReceived) {
    final fn = _computeBalanceFn;
    if (fn != null) {
      return fn(totalGiven, totalReceived);
    }
    return totalGiven - totalReceived;
  }

  /// Returns 1 (لك), -1 (عليك), or 0 (متصفي).
  int balanceStatus(int netPiasters) {
    final fn = _balanceStatusFn;
    if (fn != null) {
      return fn(netPiasters);
    }
    if (netPiasters > 0) return 1;
    if (netPiasters < 0) return -1;
    return 0;
  }

  /// Applies a single transaction: direction 1 = gave (أعطيت), 2 = took (أخذت).
  int applyTransaction(int currentNet, int amountPiasters, int direction) {
    final fn = _applyTxFn;
    if (fn != null) {
      return fn(currentNet, amountPiasters, direction);
    }
    if (!validateAmount(amountPiasters)) return currentNet;
    if (direction == 1) return currentNet + amountPiasters;
    if (direction == 2) return currentNet - amountPiasters;
    return currentNet;
  }

  /// Last-Write-Wins conflict resolver: 1 = keep local, 2 = accept remote, 0 = equal.
  int lwwWinner({
    required int localUpdatedMs,
    required int remoteUpdatedMs,
    required bool localDeleted,
    required bool remoteDeleted,
  }) {
    final ld = localDeleted ? 1 : 0;
    final rd = remoteDeleted ? 1 : 0;
    final fn = _lwwWinnerFn;
    if (fn != null) {
      return fn(localUpdatedMs, remoteUpdatedMs, ld, rd);
    }
    if (remoteUpdatedMs > localUpdatedMs) return 2;
    if (localUpdatedMs > remoteUpdatedMs) return 1;
    if (rd == 1 && ld == 0) return 2;
    if (ld == 1 && rd == 0) return 1;
    return 0;
  }
}
