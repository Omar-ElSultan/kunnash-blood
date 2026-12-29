import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/local_backup_service.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import 'theme.dart';

class LocalBackupSection extends StatefulWidget {
  const LocalBackupSection({
    super.key,
    required this.controller,
    this.compact = false,
  });

  final LedgerController controller;
  final bool compact;

  @override
  State<LocalBackupSection> createState() => _LocalBackupSectionState();
}

class _LocalBackupSectionState extends State<LocalBackupSection> {
  bool _busy = false;
  String? _statusMessage;
  bool _statusOk = true;

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String _formatError(Object e) {
    if (e is PlatformException) {
      return e.message ?? e.code;
    }
    if (e is FormatException) {
      return e.message;
    }
    return e.toString().replaceFirst('Bad state: ', '');
  }

  Future<void> _saveToDevice() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final res = await widget.controller.exportBackupToDevice();
      if (!mounted) return;
      if (res.cancelled) {
        setState(() {
          _statusOk = true;
          _statusMessage = 'تم إلغاء الحفظ';
        });
        return;
      }
      final msg =
          'تم حفظ النسخة بنجاح (${res.locationLabel ?? "ملف"}) — ${res.contactsCount} حساب، ${res.transactionsCount} معاملة، ${res.imagesCount} صورة';
      setState(() {
        _statusOk = true;
        _statusMessage = msg;
      });
      _showSnack(msg);
    } catch (e) {
      if (!mounted) return;
      final msg = 'تعذر حفظ النسخة: ${_formatError(e)}';
      setState(() {
        _statusOk = false;
        _statusMessage = msg;
      });
      _showSnack(msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareBackup() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final res = await widget.controller.shareBackupFile();
      if (!mounted) return;
      final msg =
          'تم تجهيز ملف النسخة للمشاركة (${res.contactsCount} حساب، ${res.transactionsCount} معاملة، ${res.imagesCount} صورة)';
      setState(() {
        _statusOk = true;
        _statusMessage = msg;
      });
    } catch (e) {
      if (!mounted) return;
      final msg = 'تعذرت مشاركة النسخة: ${_formatError(e)}';
      setState(() {
        _statusOk = false;
        _statusMessage = msg;
      });
      _showSnack(msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importBackup() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final payload = await widget.controller.pickLocalBackupFile();
      if (!mounted || payload == null) return;
      setState(() => _busy = false);

      final mode = await showDialog<BackupImportMode>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('backup_import_confirm_dialog'),
          title: const Text('استيراد نسخة احتياطية'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'تاريخ النسخة: ${MoneyFormatter.formatDateTime(payload.exportedAtMs)}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text('عدد الحسابات: ${payload.activeContactsCount}'),
              Text('عدد المعاملات: ${payload.activeTransactionsCount}'),
              Text('عدد الصور المرفقة: ${payload.imagesCount}'),
              const SizedBox(height: 12),
              const Text(
                'اختر طريقة الاستعادة:\n'
                '• دمج ذكي: يدمج البيانات دون حذف حساباتك الحالية.\n'
                '• استبدال الكل: يحذف البيانات الحالية ويستبدلها بالنسخة.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: KunnashColors.textSecondary,
                  height: 1.45,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('إلغاء'),
            ),
            TextButton(
              key: const Key('backup_import_replace_btn'),
              style: TextButton.styleFrom(foregroundColor: KunnashColors.red),
              onPressed: () => Navigator.of(ctx).pop(BackupImportMode.replace),
              child: const Text('استبدال الكل'),
            ),
            ElevatedButton(
              key: const Key('backup_import_merge_btn'),
              onPressed: () => Navigator.of(ctx).pop(BackupImportMode.merge),
              child: const Text('دمج ذكي (موصى به)'),
            ),
          ],
        ),
      );

      if (mode == null || !mounted) return;
      setState(() => _busy = true);

      final res = await widget.controller.applyLocalBackup(payload, mode: mode);
      if (!mounted) return;
      final modeLabel = mode == BackupImportMode.replace ? 'استبدال الكل' : 'الدمج الذكي';
      final msg =
          'تم الاستيراد بنجاح ($modeLabel): ${res.importedContacts} حساب، ${res.importedTransactions} معاملة، ${res.restoredImages} صورة';
      setState(() {
        _statusOk = true;
        _statusMessage = msg;
      });
      _showSnack(msg);
    } catch (e) {
      if (!mounted) return;
      final msg = 'تعذر استيراد النسخة: ${_formatError(e)}';
      setState(() {
        _statusOk = false;
        _statusMessage = msg;
      });
      _showSnack(msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final lastBackupMs = ctrl.lastLocalBackupMs;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Icons.sd_storage_outlined,
              size: widget.compact ? 20 : 22,
              color: KunnashColors.primaryDark,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'نسخة احتياطية مستقلة (بدون Gmail)',
                style: TextStyle(
                  fontSize: widget.compact ? 14.5 : 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (_busy)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'احفظ نسخة كاملة (الحسابات، المعاملات، والصور) كملف مستقل على هاتفك أو أرسلها عبر واتساب / تيليجرام، واستعدها في أي وقت بدون Gmail.',
          style: TextStyle(
            fontSize: widget.compact ? 12 : 13,
            color: KunnashColors.textSecondary,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('backup_save_device_btn'),
                onPressed: _busy ? null : _saveToDevice,
                icon: const Icon(Icons.save_alt_rounded, size: 18),
                label: const Text('حفظ على الهاتف'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ElevatedButton.icon(
                key: const Key('backup_share_btn'),
                onPressed: _busy ? null : _shareBackup,
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('واتساب / تيليجرام'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('backup_import_btn'),
          onPressed: _busy ? null : _importBackup,
          icon: const Icon(Icons.upload_file_rounded, size: 18),
          label: const Text('استيراد نسخة احتياطية من ملف'),
        ),
        if (lastBackupMs > 0) ...[
          const SizedBox(height: 8),
          Text(
            'آخر نسخة محلية: ${MoneyFormatter.formatDateTime(lastBackupMs)}',
            style: const TextStyle(
              fontSize: 12,
              color: KunnashColors.textSecondary,
            ),
          ),
        ],
        if (_statusMessage != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _statusOk ? KunnashColors.greenSoft : KunnashColors.redSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _statusMessage!,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: _statusOk ? KunnashColors.green : KunnashColors.red,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
