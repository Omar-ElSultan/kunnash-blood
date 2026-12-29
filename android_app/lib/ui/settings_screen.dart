import 'package:flutter/material.dart';

import '../core/blood_engine.dart';
import '../data/sync_service.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import 'local_backup_section.dart';
import 'theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});
  final LedgerController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _urlCtrl;
  late TextEditingController _tokenCtrl;
  late TextEditingController _businessCtrl;
  late String _currency;
  late bool _autoSync;
  late SyncProviderMode _syncMode;
  bool _testing = false;
  bool _googleBusy = false;
  String? _testMessage;
  bool? _testOk;
  String? _googleMessage;
  bool? _googleOk;

  static const List<String> _currencies = ['ج.م', 'ر.س', 'د.م', 'د.إ', 'د.ك', r'$'];

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.controller.serverUrl);
    _tokenCtrl = TextEditingController(text: widget.controller.serverAuthToken);
    _businessCtrl = TextEditingController(text: widget.controller.businessName);
    _currency = widget.controller.currency;
    _autoSync = widget.controller.autoSync;
    _syncMode = widget.controller.syncMode;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _businessCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSettings() async {
    await widget.controller.updateSettings(
      serverUrl: _urlCtrl.text,
      businessName: _businessCtrl.text,
      currency: _currency,
      autoSync: _autoSync,
      syncMode: _syncMode,
      serverAuthToken: _tokenCtrl.text,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم حفظ الإعدادات')),
    );
  }

  Future<void> _testConnection() async {
    setState(() {
      _testing = true;
      _testMessage = null;
      _testOk = null;
    });
    final ok = await widget.controller.testServerConnection(_urlCtrl.text.trim());
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = ok;
      _testMessage = ok
          ? 'الاتصال بسيرفر Blood ناجح!'
          : 'تعذر الوصول إلى السيرفر. تأكد من تشغيله وصحة الرابط.';
    });
  }

  Future<void> _syncNow({bool restore = false}) async {
    await _saveSettings();
    final res = restore
        ? await widget.controller.restoreFromCloud()
        : await widget.controller.syncNow();
    if (!mounted || res == null) return;
    final msg = res.ok
        ? 'تمت المزامنة (رفع: ${res.pushedContacts}/${res.pushedTransactions}، استلام: ${res.pulledContacts}/${res.pulledTransactions})'
        : (res.errorMessage ?? 'فشلت المزامنة');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _signInGoogle() async {
    setState(() {
      _googleBusy = true;
      _googleMessage = null;
      _googleOk = null;
    });
    try {
      final acc = await widget.controller.signInWithGoogle();
      if (!mounted) return;
      if (acc != null) {
        setState(() {
          _syncMode = SyncProviderMode.googleDrive;
          _googleOk = true;
          _googleMessage = 'تم الربط بنجاح بحساب ${acc.email}';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _googleOk = false;
        _googleMessage = e.toString().replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _googleBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final engine = BloodEngine.instance;

    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات والمزامنة')),
      body: ListenableBuilder(
        listenable: ctrl,
        builder: (context, _) {
          final account = ctrl.googleAccount;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'طريقة المزامنة السحابية',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 12),
                      SegmentedButton<SyncProviderMode>(
                        segments: const [
                          ButtonSegment(
                            value: SyncProviderMode.googleDrive,
                            icon: Icon(Icons.cloud_done_outlined),
                            label: Text('حساب جوجل'),
                          ),
                          ButtonSegment(
                            value: SyncProviderMode.bloodServer,
                            icon: Icon(Icons.dns_outlined),
                            label: Text('سيرفر Blood'),
                          ),
                        ],
                        selected: {_syncMode},
                        onSelectionChanged: (selection) async {
                          final next = selection.first;
                          setState(() => _syncMode = next);
                          await ctrl.setSyncMode(next);
                        },
                      ),
                      const SizedBox(height: 14),
                      if (_syncMode == SyncProviderMode.googleDrive) ...[
                        if (account == null) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: KunnashColors.primarySoft.withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Text(
                              'سجّل الدخول بحساب Gmail لحفظ كل العملاء والموردين والمعاملات والصور تلقائياً على Google Drive (مجلد التطبيق الخاص) واستعادتها على أي جهاز.',
                              style: TextStyle(fontSize: 13, height: 1.45),
                            ),
                          ),
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            onPressed: _googleBusy ? null : _signInGoogle,
                            icon: _googleBusy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.login_rounded),
                            label: const Text('تسجيل الدخول بحساب جوجل (Gmail)'),
                          ),
                        ] else ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: KunnashColors.greenSoft,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                const CircleAvatar(
                                  backgroundColor: Colors.white,
                                  child: Icon(
                                    Icons.verified_user_rounded,
                                    color: KunnashColors.green,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        account.displayName,
                                        style: const TextStyle(fontWeight: FontWeight.w800),
                                      ),
                                      Text(
                                        account.email,
                                        textDirection: TextDirection.ltr,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: KunnashColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'تسجيل الخروج',
                                  icon: const Icon(Icons.logout_rounded),
                                  onPressed: () async {
                                    await ctrl.signOutGoogle();
                                    if (mounted) {
                                      setState(() {
                                        _googleMessage = null;
                                        _googleOk = null;
                                      });
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('مزامنة تلقائية بعد 3 دقائق من التسجيل'),
                            subtitle: const Text(
                              'تُرفع البيانات تلقائياً بعد 3 دقائق من إضافة أو تعديل أي معاملة',
                              style: TextStyle(fontSize: 12),
                            ),
                            value: _autoSync,
                            onChanged: (v) async {
                              setState(() => _autoSync = v);
                              await ctrl.setAutoSync(v);
                            },
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: () => _syncNow(),
                                  icon: const Icon(Icons.sync_rounded),
                                  label: const Text('مزامنة الآن'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _syncNow(restore: true),
                                  icon: const Icon(Icons.cloud_download_outlined),
                                  label: const Text('استعادة من جوجل درايف'),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (_googleMessage != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _googleMessage!,
                            style: TextStyle(
                              color: _googleOk == true
                                  ? KunnashColors.green
                                  : KunnashColors.red,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ] else if (ctrl.lastSyncError != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            ctrl.lastSyncError!,
                            style: const TextStyle(
                              color: KunnashColors.red,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text(
                            'بيانات إعداد Google OAuth (للمطور)',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                          ),
                          children: const [
                            Padding(
                              padding: EdgeInsets.only(bottom: 8),
                              child: Text(
                                'Package Name: com.kunnash.kunnash_blood\n'
                                'Scope: drive.appdata\n'
                                'فعّل Google Drive API في مشروع Google Cloud Console وأضف عميل OAuth لنظام Android ببصمة SHA-1 الخاصة بالتوقيع.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: KunnashColors.textSecondary,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ] else ...[
                        TextField(
                          controller: _urlCtrl,
                          textDirection: TextDirection.ltr,
                          decoration: const InputDecoration(
                            labelText: 'رابط سيرفر Blood',
                            hintText: 'https://kunnash.example.com',
                            prefixIcon: Icon(Icons.cloud_outlined),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('server_auth_token_field'),
                          controller: _tokenCtrl,
                          obscureText: true,
                          textDirection: TextDirection.ltr,
                          decoration: const InputDecoration(
                            labelText: 'رمز المصادقة (Bearer Token)',
                            prefixIcon: Icon(Icons.vpn_key_outlined),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          children: [
                            ActionChip(
                              label: const Text('محاكي أندرويد'),
                              onPressed: () =>
                                  setState(() => _urlCtrl.text = 'http://10.0.2.2:8080'),
                            ),
                            ActionChip(
                              label: const Text('محلي'),
                              onPressed: () =>
                                  setState(() => _urlCtrl.text = 'http://127.0.0.1:8080'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('مزامنة تلقائية بعد 3 دقائق من التسجيل'),
                          subtitle: const Text(
                            'تُرفع البيانات تلقائياً بعد 3 دقائق من إضافة أو تعديل أي معاملة',
                            style: TextStyle(fontSize: 12),
                          ),
                          value: _autoSync,
                          onChanged: (v) async {
                            setState(() => _autoSync = v);
                            await ctrl.setAutoSync(v);
                          },
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _testing ? null : _testConnection,
                                icon: _testing
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.wifi_find_rounded),
                                label: const Text('اختبار الاتصال'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: () => _syncNow(),
                                icon: const Icon(Icons.sync_rounded),
                                label: const Text('مزامنة الآن'),
                              ),
                            ),
                          ],
                        ),
                        if (_testMessage != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _testMessage!,
                            style: TextStyle(
                              color:
                                  _testOk == true ? KunnashColors.green : KunnashColors.red,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
                      const Divider(height: 24),
                      Text(
                        'آخر مزامنة: ${ctrl.lastSyncMs > 0 ? MoneyFormatter.formatDateTime(ctrl.lastSyncMs) : "لم تتم بعد"}',
                        style: const TextStyle(
                          color: KunnashColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'معرّف الجهاز: ${ctrl.deviceId}',
                        style: const TextStyle(
                          color: KunnashColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: LocalBackupSection(controller: ctrl),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'بيانات المتجر وكشف الحساب',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _businessCtrl,
                        decoration: const InputDecoration(
                          labelText: 'اسم المحل أو النشاط (يظهر في صورة واتساب)',
                          prefixIcon: Icon(Icons.storefront_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue:
                            _currencies.contains(_currency) ? _currency : _currencies.first,
                        decoration: const InputDecoration(
                          labelText: 'العملة',
                          prefixIcon: Icon(Icons.currency_exchange_rounded),
                        ),
                        items: _currencies
                            .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _currency = v);
                        },
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        onPressed: _saveSettings,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('حفظ الإعدادات'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: engine.isNativeLoaded
                        ? KunnashColors.greenSoft
                        : KunnashColors.primarySoft,
                    child: Icon(
                      Icons.memory_rounded,
                      color: engine.isNativeLoaded
                          ? KunnashColors.green
                          : KunnashColors.primaryDark,
                    ),
                  ),
                  title: Text(
                    engine.engineModeLabel,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text('إصدار ABI: ${engine.engineVersion}'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
