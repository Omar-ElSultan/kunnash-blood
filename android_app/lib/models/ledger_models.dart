import 'package:intl/intl.dart';

final RegExp _safeAssetIdRegex = RegExp(r'^[A-Za-z0-9_-]{1,96}$');

/// Validates that an asset/image/device identifier contains only safe ASCII
/// characters (`A-Z`, `a-z`, `0-9`, `_`, `-`) with length 1..=96.
bool isSafeAssetId(String id) => _safeAssetIdRegex.hasMatch(id);

enum LedgerType {
  customer('customer', 'دفتر العملاء', 'عميل'),
  supplier('supplier', 'دفتر الموردين', 'مورد');

  const LedgerType(this.wire, this.titleAr, this.singularAr);
  final String wire;
  final String titleAr;
  final String singularAr;

  static LedgerType fromWire(String value) {
    return value == 'supplier' ? LedgerType.supplier : LedgerType.customer;
  }
}

enum TxDirection {
  /// You gave money/goods to the contact -> increases what they owe you (لك).
  gave('gave', 1, 'أعطيت'),

  /// You received money/goods from the contact -> decreases what they owe you (عليك).
  took('took', 2, 'أخذت');

  const TxDirection(this.wire, this.code, this.labelAr);
  final String wire;
  final int code;
  final String labelAr;

  static TxDirection fromWire(String value) {
    return value == 'took' ? TxDirection.took : TxDirection.gave;
  }
}

enum BalanceFilter {
  all('الكل'),
  receivable('لك'),
  payable('عليك'),
  settled('متصفي');

  const BalanceFilter(this.labelAr);
  final String labelAr;
}

class Contact {
  const Contact({
    required this.id,
    required this.ledgerType,
    required this.name,
    required this.phone,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.deleted = false,
    this.avatarPreset = '',
    this.avatarImageId = '',
    this.avatarImagePath = '',
    this.synced = false,
  });

  final String id;
  final LedgerType ledgerType;
  final String name;
  final String phone;
  final int createdAtMs;
  final int updatedAtMs;
  final bool deleted;
  final String avatarPreset;
  final String avatarImageId;
  final String avatarImagePath;
  final bool synced;

  bool get hasCustomAvatar => avatarImagePath.isNotEmpty || avatarImageId.isNotEmpty;

  Contact copyWith({
    String? id,
    LedgerType? ledgerType,
    String? name,
    String? phone,
    int? createdAtMs,
    int? updatedAtMs,
    bool? deleted,
    String? avatarPreset,
    String? avatarImageId,
    String? avatarImagePath,
    bool? synced,
  }) {
    return Contact(
      id: id ?? this.id,
      ledgerType: ledgerType ?? this.ledgerType,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      deleted: deleted ?? this.deleted,
      avatarPreset: avatarPreset ?? this.avatarPreset,
      avatarImageId: avatarImageId ?? this.avatarImageId,
      avatarImagePath: avatarImagePath ?? this.avatarImagePath,
      synced: synced ?? this.synced,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'ledger_type': ledgerType.wire,
        'name': name,
        'phone': phone,
        'created_at_ms': createdAtMs,
        'updated_at_ms': updatedAtMs,
        'deleted': deleted ? 1 : 0,
        'avatar_preset': avatarPreset,
        'avatar_image_id': avatarImageId,
        'avatar_image_path': avatarImagePath,
        'synced': synced ? 1 : 0,
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'ledger_type': ledgerType.wire,
        'name': name,
        'phone': phone,
        'created_at_ms': createdAtMs,
        'updated_at_ms': updatedAtMs,
        'deleted': deleted,
        'avatar_preset': avatarPreset,
        'avatar_image_id': avatarImageId,
      };

  factory Contact.fromDbMap(Map<String, dynamic> m) => Contact(
        id: m['id'] as String,
        ledgerType: LedgerType.fromWire(m['ledger_type'] as String? ?? 'customer'),
        name: m['name'] as String? ?? '',
        phone: m['phone'] as String? ?? '',
        createdAtMs: (m['created_at_ms'] as num?)?.toInt() ?? 0,
        updatedAtMs: (m['updated_at_ms'] as num?)?.toInt() ?? 0,
        deleted: (m['deleted'] is bool)
            ? (m['deleted'] as bool)
            : ((m['deleted'] as num?)?.toInt() ?? 0) != 0,
        avatarPreset: m['avatar_preset'] as String? ?? '',
        avatarImageId: m['avatar_image_id'] as String? ?? '',
        avatarImagePath: m['avatar_image_path'] as String? ?? '',
        synced: (m['synced'] is bool)
            ? (m['synced'] as bool)
            : ((m['synced'] as num?)?.toInt() ?? 0) != 0,
      );

  factory Contact.fromRemoteJson(Map<String, dynamic> m) {
    final idRaw = m['id'];
    if (idRaw is! String || idRaw.trim().isEmpty) {
      throw const FormatException('Invalid contact id');
    }
    final ledgerRaw = m['ledger_type'];
    if (ledgerRaw != null && ledgerRaw != 'customer' && ledgerRaw != 'supplier') {
      throw const FormatException('Invalid ledger_type');
    }
    final avatarIdRaw = m['avatar_image_id'];
    if (avatarIdRaw != null && avatarIdRaw is! String) {
      throw const FormatException('Invalid avatar_image_id');
    }
    final avatarImageId = (avatarIdRaw as String?) ?? '';
    if (avatarImageId.isNotEmpty && !isSafeAssetId(avatarImageId)) {
      throw const FormatException('Invalid avatar_image_id');
    }
    return Contact(
      id: idRaw,
      ledgerType: LedgerType.fromWire((ledgerRaw as String?) ?? 'customer'),
      name: m['name'] is String ? (m['name'] as String) : '',
      phone: m['phone'] is String ? (m['phone'] as String) : '',
      createdAtMs: (m['created_at_ms'] as num?)?.toInt() ?? 0,
      updatedAtMs: (m['updated_at_ms'] as num?)?.toInt() ?? 0,
      deleted: (m['deleted'] is bool)
          ? (m['deleted'] as bool)
          : ((m['deleted'] as num?)?.toInt() ?? 0) != 0,
      avatarPreset: m['avatar_preset'] is String ? (m['avatar_preset'] as String) : '',
      avatarImageId: avatarImageId,
      avatarImagePath: '',
      synced: false,
    );
  }

  factory Contact.fromJson(Map<String, dynamic> m) => Contact.fromRemoteJson(m);
}

class LedgerTransaction {
  const LedgerTransaction({
    required this.id,
    required this.contactId,
    required this.direction,
    required this.amountPiasters,
    required this.note,
    required this.imageId,
    required this.imagePath,
    required this.occurredAtMs,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.deleted = false,
    this.synced = false,
  });

  final String id;
  final String contactId;
  final TxDirection direction;

  /// Monetary amount in minor units (piasters); valid range is `1..=99_999_999_999`.
  final int amountPiasters;
  final String note;
  final String imageId;
  final String imagePath;
  final int occurredAtMs;
  final int createdAtMs;
  final int updatedAtMs;
  final bool deleted;
  final bool synced;

  bool get hasImage => imagePath.isNotEmpty || imageId.isNotEmpty;

  LedgerTransaction copyWith({
    String? id,
    String? contactId,
    TxDirection? direction,
    int? amountPiasters,
    String? note,
    String? imageId,
    String? imagePath,
    int? occurredAtMs,
    int? createdAtMs,
    int? updatedAtMs,
    bool? deleted,
    bool? synced,
  }) {
    return LedgerTransaction(
      id: id ?? this.id,
      contactId: contactId ?? this.contactId,
      direction: direction ?? this.direction,
      amountPiasters: amountPiasters ?? this.amountPiasters,
      note: note ?? this.note,
      imageId: imageId ?? this.imageId,
      imagePath: imagePath ?? this.imagePath,
      occurredAtMs: occurredAtMs ?? this.occurredAtMs,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      deleted: deleted ?? this.deleted,
      synced: synced ?? this.synced,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'contact_id': contactId,
        'direction': direction.wire,
        'amount_piasters': amountPiasters,
        'note': note,
        'image_id': imageId,
        'image_path': imagePath,
        'occurred_at_ms': occurredAtMs,
        'created_at_ms': createdAtMs,
        'updated_at_ms': updatedAtMs,
        'deleted': deleted ? 1 : 0,
        'synced': synced ? 1 : 0,
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'contact_id': contactId,
        'direction': direction.wire,
        'amount_piasters': amountPiasters,
        'note': note,
        'image_id': imageId,
        'occurred_at_ms': occurredAtMs,
        'created_at_ms': createdAtMs,
        'updated_at_ms': updatedAtMs,
        'deleted': deleted,
      };

  factory LedgerTransaction.fromDbMap(Map<String, dynamic> m) => LedgerTransaction(
        id: m['id'] as String,
        contactId: m['contact_id'] as String? ?? '',
        direction: TxDirection.fromWire(m['direction'] as String? ?? 'gave'),
        amountPiasters: (m['amount_piasters'] as num?)?.toInt() ?? 0,
        note: m['note'] as String? ?? '',
        imageId: m['image_id'] as String? ?? '',
        imagePath: m['image_path'] as String? ?? '',
        occurredAtMs: (m['occurred_at_ms'] as num?)?.toInt() ?? 0,
        createdAtMs: (m['created_at_ms'] as num?)?.toInt() ?? 0,
        updatedAtMs: (m['updated_at_ms'] as num?)?.toInt() ?? 0,
        deleted: (m['deleted'] is bool)
            ? (m['deleted'] as bool)
            : ((m['deleted'] as num?)?.toInt() ?? 0) != 0,
        synced: (m['synced'] is bool)
            ? (m['synced'] as bool)
            : ((m['synced'] as num?)?.toInt() ?? 0) != 0,
      );

  factory LedgerTransaction.fromRemoteJson(Map<String, dynamic> m) {
    final idRaw = m['id'];
    if (idRaw is! String || idRaw.trim().isEmpty) {
      throw const FormatException('Invalid transaction id');
    }
    final contactIdRaw = m['contact_id'];
    if (contactIdRaw is! String || contactIdRaw.trim().isEmpty) {
      throw const FormatException('Invalid transaction contact_id');
    }
    final dirRaw = m['direction'];
    if (dirRaw != null && dirRaw != 'gave' && dirRaw != 'took') {
      throw const FormatException('Invalid direction');
    }
    final imageIdRaw = m['image_id'];
    if (imageIdRaw != null && imageIdRaw is! String) {
      throw const FormatException('Invalid image_id');
    }
    final imageId = (imageIdRaw as String?) ?? '';
    if (imageId.isNotEmpty && !isSafeAssetId(imageId)) {
      throw const FormatException('Invalid image_id');
    }
    return LedgerTransaction(
      id: idRaw,
      contactId: contactIdRaw,
      direction: TxDirection.fromWire((dirRaw as String?) ?? 'gave'),
      amountPiasters: (m['amount_piasters'] as num?)?.toInt() ?? 0,
      note: m['note'] is String ? (m['note'] as String) : '',
      imageId: imageId,
      imagePath: '',
      occurredAtMs: (m['occurred_at_ms'] as num?)?.toInt() ?? 0,
      createdAtMs: (m['created_at_ms'] as num?)?.toInt() ?? 0,
      updatedAtMs: (m['updated_at_ms'] as num?)?.toInt() ?? 0,
      deleted: (m['deleted'] is bool)
          ? (m['deleted'] as bool)
          : ((m['deleted'] as num?)?.toInt() ?? 0) != 0,
      synced: false,
    );
  }

  factory LedgerTransaction.fromJson(Map<String, dynamic> m) =>
      LedgerTransaction.fromRemoteJson(m);
}

class ContactSummary {
  const ContactSummary({
    required this.contact,
    required this.totalGiven,
    required this.totalReceived,
    required this.netBalance,
    required this.balanceStatus,
    required this.txCount,
    required this.lastActivityMs,
    this.hasUnsyncedChanges = false,
  });

  final Contact contact;
  final int totalGiven;
  final int totalReceived;
  final int netBalance;

  /// `1` (receivable / `لك`), `-1` (payable / `عليك`), or `0` (settled / `متصفي`).
  final int balanceStatus;
  final int txCount;
  final int lastActivityMs;
  final bool hasUnsyncedChanges;

  String get statusLabelAr {
    if (balanceStatus > 0) return 'لك';
    if (balanceStatus < 0) return 'عليك';
    return 'متصفي';
  }
}

class MoneyFormatter {
  MoneyFormatter._();

  static final NumberFormat _intFmt = NumberFormat('#,##0', 'en_US');

  /// Converts integer minor units (piasters) into a clean formatted string.
  static String format(int piasters, {String currency = 'ج.م', bool showSign = false}) {
    final absVal = piasters.abs();
    final major = absVal ~/ 100;
    final minor = absVal % 100;
    final numPart = minor == 0
        ? _intFmt.format(major)
        : '${_intFmt.format(major)}.${minor.toString().padLeft(2, '0')}';
    final sign = showSign
        ? (piasters > 0 ? '+ ' : (piasters < 0 ? '- ' : ''))
        : '';
    return '$sign$numPart $currency';
  }

  /// Parses user-entered decimal text (including Arabic-Indic digits) into piasters.
  static int? parseToPiasters(String raw) {
    final normalized = _normalizeDigits(raw)
        .replaceAll(',', '')
        .replaceAll('،', '.')
        .replaceAll(' ', '')
        .trim();
    if (normalized.isEmpty) return null;
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(normalized)) return null;

    final parts = normalized.split('.');
    final major = int.tryParse(parts[0]);
    if (major == null) return null;
    int minor = 0;
    if (parts.length == 2) {
      final frac = parts[1].padRight(2, '0');
      minor = int.tryParse(frac) ?? 0;
    }
    return major * 100 + minor;
  }

  static String _normalizeDigits(String input) {
    const arabicIndic = '٠١٢٣٤٥٦٧٨٩';
    const easternArabic = '۰۱۲۳۴۵۶۷۸۹';
    final buf = StringBuffer();
    for (final ch in input.runes) {
      final s = String.fromCharCode(ch);
      final idx1 = arabicIndic.indexOf(s);
      if (idx1 >= 0) {
        buf.write(idx1);
        continue;
      }
      final idx2 = easternArabic.indexOf(s);
      if (idx2 >= 0) {
        buf.write(idx2);
        continue;
      }
      buf.write(s);
    }
    return buf.toString();
  }

  static String formatDate(int epochMs) {
    if (epochMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    return DateFormat('yyyy/MM/dd', 'en_US').format(dt);
  }

  static String formatTime(int epochMs) {
    if (epochMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final time = DateFormat('hh:mm', 'en_US').format(dt);
    final period = dt.hour < 12 ? 'ص' : 'م';
    return '$time $period';
  }

  static String formatDateTime(int epochMs) {
    if (epochMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final time = DateFormat('hh:mm', 'en_US').format(dt);
    final period = dt.hour < 12 ? 'ص' : 'م';
    return '${DateFormat('yyyy/MM/dd', 'en_US').format(dt)}  $time $period';
  }
}
