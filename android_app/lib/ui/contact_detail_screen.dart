import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/sync_service.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import 'add_transaction_sheet.dart';
import 'contact_avatar.dart';
import 'theme.dart';
import 'whatsapp_receipt_sheet.dart';

class ContactDetailScreen extends StatefulWidget {
  const ContactDetailScreen({
    super.key,
    required this.controller,
    required this.contactId,
  });

  final LedgerController controller;
  final String contactId;

  @override
  State<ContactDetailScreen> createState() => _ContactDetailScreenState();
}

class _ContactDetailScreenState extends State<ContactDetailScreen> {
  static const MethodChannel _channel = MethodChannel('com.kunnash.blood/whatsapp');
  List<LedgerTransaction> _txs = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadTxs();
  }

  Future<void> _loadTxs() async {
    final list = await widget.controller.getTransactionsForContact(widget.contactId);
    if (!mounted) return;
    setState(() {
      _txs = list;
      _loading = false;
    });
  }

  Future<void> _openAddTx(TxDirection direction) async {
    final result = await showModalBottomSheet<AddTransactionResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => AddTransactionSheet(
        initialDirection: direction,
        currency: widget.controller.currency,
      ),
    );
    if (result == null) return;
    await widget.controller.addTransaction(
      contactId: widget.contactId,
      direction: result.direction,
      amountPiasters: result.amountPiasters,
      note: result.note,
      sourceImagePath: result.newImagePath,
      occurredAtMs: result.occurredAtMs,
    );
    await _loadTxs();
  }

  Future<void> _openEditTx(LedgerTransaction tx) async {
    final result = await showModalBottomSheet<AddTransactionResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => AddTransactionSheet(
        initialDirection: tx.direction,
        currency: widget.controller.currency,
        existing: tx,
      ),
    );
    if (result == null) return;
    await widget.controller.updateTransaction(
      tx,
      direction: result.direction,
      amountPiasters: result.amountPiasters,
      note: result.note,
      occurredAtMs: result.occurredAtMs,
      newSourceImagePath: result.newImagePath,
      removeImage: result.removeExistingImage,
    );
    await _loadTxs();
  }

  Future<void> _confirmDeleteTx(LedgerTransaction tx) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف المعاملة'),
        content: const Text('هل أنت متأكد من حذف هذا المبلغ؟ سيتم مزامنة الحذف تلقائياً.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: KunnashColors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.deleteTransaction(tx);
      await _loadTxs();
    }
  }

  Future<void> _editContact(Contact contact) async {
    final result = await showModalBottomSheet<_EditContactResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _EditContactSheet(contact: contact),
    );
    if (result != null) {
      await widget.controller.updateContact(
        contact,
        name: result.name,
        phone: result.phone,
        avatarPreset: result.avatarPreset,
        sourceAvatarPath: result.newPickedPath,
        removeAvatar: result.removedAvatar,
      );
    }
  }

  Future<void> _deleteContact(Contact contact) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('حذف ${contact.name}'),
        content: const Text('سيتم حذف هذا الحساب وجميع معاملاته ومزامنة الحذف.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: KunnashColors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حذف نهائي'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await widget.controller.deleteContact(contact);
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _openWhatsAppSheet(ContactSummary summary) async {
    await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => WhatsAppReceiptSheet(
        businessName: widget.controller.businessName,
        currency: widget.controller.currency,
        summary: summary,
        transactions: _txs,
      ),
    );
  }

  Future<void> _dialPhone(String phone) async {
    if (phone.trim().isEmpty) return;
    try {
      await _channel.invokeMethod('dialPhone', {'phone': phone});
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر فتح تطبيق الاتصال')),
      );
    }
  }

  void _showImageDialog(String path) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              child: Image.file(File(path), fit: BoxFit.contain),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: CircleAvatar(
                backgroundColor: Colors.black54,
                child: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final summary = widget.controller.summaryById(widget.contactId);
        if (summary == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('تفاصيل الحساب')),
            body: const Center(child: Text('تم حذف هذا الحساب')),
          );
        }

        final c = summary.contact;
        final currency = widget.controller.currency;
        final statusColor = summary.balanceStatus > 0
            ? KunnashColors.green
            : (summary.balanceStatus < 0 ? KunnashColors.red : KunnashColors.primary);

        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                ContactAvatar(contact: c, radius: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17),
                      ),
                      Text(
                        c.phone.isNotEmpty ? c.phone : c.ledgerType.singularAr,
                        style: const TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              if (widget.controller.syncStatus == SyncStatus.syncing)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: KunnashColors.accent,
                      ),
                    ),
                  ),
                )
              else if (widget.controller.hasUnsyncedData)
                IconButton(
                  key: const Key('detail_unsynced_icon'),
                  tooltip: 'يوجد بيانات غير متزامنة — اضغط للمزامنة الآن',
                  icon: const Icon(
                    Icons.cloud_upload_rounded,
                    color: KunnashColors.accent,
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final res = await widget.controller.syncNow();
                    await _loadTxs();
                    if (!mounted || res == null) return;
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(
                          res.ok
                              ? 'تمت المزامنة بنجاح'
                              : (res.errorMessage ?? 'تعذرت المزامنة'),
                        ),
                      ),
                    );
                  },
                ),
              if (c.phone.isNotEmpty)
                IconButton(
                  tooltip: 'اتصال',
                  icon: const Icon(Icons.call_outlined),
                  onPressed: () => _dialPhone(c.phone),
                ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'edit') _editContact(c);
                  if (v == 'delete') _deleteContact(c);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('تعديل الاسم والرقم')),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text('حذف الحساب', style: TextStyle(color: KunnashColors.red)),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              Container(
                color: KunnashColors.primaryDark,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _MiniTotal(
                                  label: 'أعطيت',
                                  value: MoneyFormatter.format(
                                    summary.totalGiven,
                                    currency: currency,
                                  ),
                                  color: KunnashColors.red,
                                ),
                              ),
                              Container(width: 1, height: 38, color: KunnashColors.border),
                              Expanded(
                                child: _MiniTotal(
                                  label: 'أخذت',
                                  value: MoneyFormatter.format(
                                    summary.totalReceived,
                                    currency: currency,
                                  ),
                                  color: KunnashColors.green,
                                ),
                              ),
                              Container(width: 1, height: 38, color: KunnashColors.border),
                              Expanded(
                                child: _MiniTotal(
                                  label: 'الإجمالي (${summary.statusLabelAr})',
                                  value: MoneyFormatter.format(
                                    summary.netBalance.abs(),
                                    currency: currency,
                                  ),
                                  color: statusColor,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              key: const Key('send_whatsapp_btn'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: KunnashColors.whatsapp,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 11),
                              ),
                              onPressed: () => _openWhatsAppSheet(summary),
                              icon: const Icon(Icons.send_rounded, size: 18),
                              label: const Text('إرسال إلى واتساب (صورة كشف الحساب)'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _txs.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.receipt_long_outlined,
                                    size: 56,
                                    color: Colors.grey.shade400,
                                  ),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'لا توجد معاملات مسجلة بعد',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: KunnashColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'استخدم أزرار أعطيت أو أخذت بالأسفل لتسجيل أول مبلغ',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: KunnashColors.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: () async {
                              await widget.controller.syncNow();
                              await _loadTxs();
                            },
                            child: ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                              itemCount: _txs.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (context, i) {
                                final tx = _txs[i];
                                final isGave = tx.direction == TxDirection.gave;
                                final color =
                                    isGave ? KunnashColors.red : KunnashColors.green;
                                final soft = isGave
                                    ? KunnashColors.redSoft
                                    : KunnashColors.greenSoft;

                                return Card(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: () => _openEditTx(tx),
                                    onLongPress: () => _confirmDeleteTx(tx),
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.all(10),
                                            decoration: BoxDecoration(
                                              color: soft,
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            child: Icon(
                                              isGave
                                                  ? Icons.arrow_upward_rounded
                                                  : Icons.arrow_downward_rounded,
                                              color: color,
                                              size: 20,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 2,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: soft,
                                                        borderRadius:
                                                            BorderRadius.circular(99),
                                                      ),
                                                      child: Text(
                                                        tx.direction.labelAr,
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight: FontWeight.w800,
                                                          color: color,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Expanded(
                                                      child: Text(
                                                        MoneyFormatter.formatDateTime(
                                                          tx.occurredAtMs,
                                                        ),
                                                        style: const TextStyle(
                                                          fontSize: 11,
                                                          color: KunnashColors
                                                              .textSecondary,
                                                        ),
                                                      ),
                                                    ),
                                                    if (!tx.synced)
                                                      Tooltip(
                                                        message: 'لم تتم المزامنة بعد',
                                                        child: Container(
                                                          key: Key(
                                                            'tx_unsynced_icon_${tx.id}',
                                                          ),
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                            horizontal: 6,
                                                            vertical: 2,
                                                          ),
                                                          decoration: BoxDecoration(
                                                            color:
                                                                KunnashColors.amberSoft,
                                                            borderRadius:
                                                                BorderRadius.circular(99),
                                                          ),
                                                          child: const Row(
                                                            mainAxisSize:
                                                                MainAxisSize.min,
                                                            children: [
                                                              Icon(
                                                                Icons
                                                                    .cloud_upload_outlined,
                                                                size: 13,
                                                                color:
                                                                    KunnashColors.amber,
                                                              ),
                                                              SizedBox(width: 3),
                                                              Text(
                                                                'غير متزامن',
                                                                style: TextStyle(
                                                                  fontSize: 10,
                                                                  fontWeight:
                                                                      FontWeight.w800,
                                                                  color:
                                                                      KunnashColors.amber,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                      )
                                                    else
                                                      Tooltip(
                                                        message: 'تمت المزامنة',
                                                        child: Icon(
                                                          Icons.cloud_done_outlined,
                                                          key: Key(
                                                            'tx_synced_icon_${tx.id}',
                                                          ),
                                                          size: 15,
                                                          color: KunnashColors.green,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                if (tx.note.isNotEmpty) ...[
                                                  const SizedBox(height: 6),
                                                  Text(
                                                    tx.note,
                                                    style: const TextStyle(
                                                      fontSize: 14,
                                                      color: KunnashColors.textPrimary,
                                                    ),
                                                  ),
                                                ],
                                                if (tx.imagePath.isNotEmpty) ...[
                                                  const SizedBox(height: 8),
                                                  GestureDetector(
                                                    onTap: () =>
                                                        _showImageDialog(tx.imagePath),
                                                    child: ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(10),
                                                      child: Image.file(
                                                        File(tx.imagePath),
                                                        height: 92,
                                                        width: 132,
                                                        cacheWidth: 396,
                                                        fit: BoxFit.cover,
                                                        errorBuilder: (_, _, _) =>
                                                            const _MissingAttachmentPlaceholder(),
                                                      ),
                                                    ),
                                                  ),
                                                ] else if (tx.imageId.isNotEmpty) ...[
                                                  const SizedBox(height: 6),
                                                  const _MissingAttachmentPlaceholder(),
                                                ],
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Text(
                                                MoneyFormatter.format(
                                                  tx.amountPiasters,
                                                  currency: currency,
                                                ),
                                                style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w900,
                                                  color: color,
                                                ),
                                              ),
                                              const SizedBox(height: 6),
                                              IconButton(
                                                padding: EdgeInsets.zero,
                                                constraints: const BoxConstraints(),
                                                icon: Icon(
                                                  Icons.delete_outline_rounded,
                                                  size: 18,
                                                  color: Colors.grey.shade500,
                                                ),
                                                onPressed: () => _confirmDeleteTx(tx),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
              ),
            ],
          ),
          bottomNavigationBar: SafeArea(
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: KunnashColors.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      key: const Key('btn_gave'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: KunnashColors.red,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: () => _openAddTx(TxDirection.gave),
                      icon: const Icon(Icons.arrow_upward_rounded),
                      label: const Text('أعطيت'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      key: const Key('btn_took'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: KunnashColors.green,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: () => _openAddTx(TxDirection.took),
                      icon: const Icon(Icons.arrow_downward_rounded),
                      label: const Text('أخذت'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MiniTotal extends StatelessWidget {
  const _MiniTotal({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              color: KunnashColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditContactResult {
  const _EditContactResult({
    required this.name,
    required this.phone,
    this.avatarPreset,
    this.newPickedPath,
    this.removedAvatar = false,
  });

  final String name;
  final String phone;
  final String? avatarPreset;
  final String? newPickedPath;
  final bool removedAvatar;
}

class _EditContactSheet extends StatefulWidget {
  const _EditContactSheet({required this.contact});
  final Contact contact;

  @override
  State<_EditContactSheet> createState() => _EditContactSheetState();
}

class _EditContactSheetState extends State<_EditContactSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late String _selectedPreset;
  late String _selectedImagePath;
  String? _newPickedPath;
  bool _removedAvatar = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.contact.name);
    _phoneCtrl = TextEditingController(text: widget.contact.phone);
    _selectedPreset = widget.contact.avatarPreset;
    _selectedImagePath = widget.contact.avatarImagePath;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 18,
          bottom: MediaQuery.of(context).viewInsets.bottom + 18,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'تعديل بيانات ال${widget.contact.ledgerType.singularAr}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 14),
              ContactAvatarPicker(
                name: _nameCtrl.text,
                selectedPreset: _selectedPreset,
                selectedImagePath: _selectedImagePath,
                onPresetSelected: (presetId) {
                  setState(() {
                    _selectedPreset = presetId;
                    _selectedImagePath = '';
                    _newPickedPath = null;
                    _removedAvatar = false;
                  });
                },
                onImagePicked: (path) {
                  setState(() {
                    _selectedImagePath = path;
                    _newPickedPath = path;
                    _selectedPreset = '';
                    _removedAvatar = false;
                  });
                },
                onClear: () {
                  setState(() {
                    _selectedPreset = '';
                    _selectedImagePath = '';
                    _newPickedPath = null;
                    _removedAvatar = true;
                  });
                },
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('edit_contact_name_field'),
                controller: _nameCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'الاسم',
                  prefixIcon: Icon(Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('edit_contact_phone_field'),
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'رقم الهاتف / واتساب',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              if (_err != null) ...[
                const SizedBox(height: 8),
                Text(_err!, style: const TextStyle(color: KunnashColors.red)),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('إلغاء'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      key: const Key('edit_contact_save_btn'),
                      onPressed: () {
                        if (_nameCtrl.text.trim().isEmpty) {
                          setState(() => _err = 'يرجى كتابة الاسم');
                          return;
                        }
                        Navigator.of(context).pop(
                          _EditContactResult(
                            name: _nameCtrl.text,
                            phone: _phoneCtrl.text,
                            avatarPreset:
                                _selectedPreset.isNotEmpty ? _selectedPreset : null,
                            newPickedPath: _newPickedPath,
                            removedAvatar: _removedAvatar,
                          ),
                        );
                      },
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('حفظ'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MissingAttachmentPlaceholder extends StatelessWidget {
  const _MissingAttachmentPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        Icon(
          Icons.cloud_download_outlined,
          size: 14,
          color: KunnashColors.textSecondary,
        ),
        SizedBox(width: 4),
        Text(
          'صورة مرفقة (تُحمَّل عند المزامنة)',
          style: TextStyle(
            fontSize: 11,
            color: KunnashColors.textSecondary,
          ),
        ),
      ],
    );
  }
}
