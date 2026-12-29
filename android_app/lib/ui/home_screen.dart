import 'package:flutter/material.dart';

import '../data/sync_service.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import 'contact_avatar.dart';
import 'contact_detail_screen.dart';
import 'local_backup_section.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'whatsapp_receipt_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.controller});
  final LedgerController controller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      if (!_tabCtrl.indexIsChanging) {
        widget.controller.setActiveLedger(
          _tabCtrl.index == 0 ? LedgerType.customer : LedgerType.supplier,
        );
      }
    });
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _showAddContactDialog() async {
    final active = widget.controller.activeLedger;
    final created = await showModalBottomSheet<Contact>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _AddContactSheet(
        controller: widget.controller,
        active: active,
      ),
    );

    if (created != null && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ContactDetailScreen(
            controller: widget.controller,
            contactId: created.id,
          ),
        ),
      );
    }
  }

  Future<void> _showCloudSyncSheet() async {
    final ctrl = widget.controller;
    String? sheetFeedback;
    bool sheetFeedbackOk = false;
    bool sheetBusy = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => ListenableBuilder(
          listenable: ctrl,
          builder: (ctx, _) {
            final isDrive = ctrl.syncMode == SyncProviderMode.googleDrive;
            final account = ctrl.googleAccount;
            final errorText = sheetFeedback ?? ctrl.lastSyncError;

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: KunnashColors.primarySoft,
                          child: Icon(
                            isDrive ? Icons.cloud_sync_rounded : Icons.dns_outlined,
                            color: KunnashColors.primaryDark,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'المزامنة السحابية',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              Text(
                                ctrl.syncMode.labelAr,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: KunnashColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (ctrl.hasUnsyncedData) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: KunnashColors.amberSoft,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: KunnashColors.amber.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.cloud_upload_outlined,
                              color: KunnashColors.amber,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'يوجد ${ctrl.unsyncedCount} بيانات لم تتم مزامنتها بعد',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: KunnashColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    ctrl.nextAutoSyncAtMs != null
                                        ? 'ستعمل المزامنة التلقائية بعد 3 دقائق (الساعة ${MoneyFormatter.formatTime(ctrl.nextAutoSyncAtMs!)})'
                                        : (isDrive && account == null)
                                            ? 'سجّل الدخول بحساب جوجل لحفظها على السحابة'
                                            : 'اضغط "مزامنة الآن" لرفعها فوراً',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: KunnashColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (isDrive && account == null) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: KunnashColors.primarySoft.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Text(
                          'اربط حساب جوجل (Gmail) لحفظ بياناتك تلقائياً على Google Drive واستعادتها في أي وقت.',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: KunnashColors.textPrimary,
                            height: 1.45,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        key: const Key('cloud_google_signin_btn'),
                        onPressed: sheetBusy
                            ? null
                            : () async {
                                setSheetState(() {
                                  sheetBusy = true;
                                  sheetFeedback = null;
                                });
                                try {
                                  final acc = await ctrl.signInWithGoogle();
                                  if (acc != null && ctx.mounted) {
                                    setSheetState(() {
                                      sheetFeedbackOk = true;
                                      sheetFeedback =
                                          'تم الربط بنجاح بحساب ${acc.email}';
                                    });
                                  }
                                } catch (e) {
                                  if (ctx.mounted) {
                                    setSheetState(() {
                                      sheetFeedbackOk = false;
                                      sheetFeedback = e
                                          .toString()
                                          .replaceFirst('Bad state: ', '');
                                    });
                                  }
                                } finally {
                                  if (ctx.mounted) {
                                    setSheetState(() => sheetBusy = false);
                                  }
                                }
                              },
                        icon: sheetBusy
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
                    ] else if (isDrive && account != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: KunnashColors.greenSoft,
                          borderRadius: BorderRadius.circular(14),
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
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'الحالة: ${ctrl.syncStatus.labelAr} • آخر مزامنة: '
                        '${ctrl.lastSyncMs > 0 ? MoneyFormatter.formatDateTime(ctrl.lastSyncMs) : "لم تتم بعد"}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: KunnashColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: ctrl.syncStatus == SyncStatus.syncing
                                  ? null
                                  : () async {
                                      setSheetState(() => sheetFeedback = null);
                                      final res = await ctrl.syncNow();
                                      if (!ctx.mounted || res == null) return;
                                      setSheetState(() {
                                        sheetFeedbackOk = res.ok;
                                        sheetFeedback = res.ok
                                            ? 'تمت المزامنة مع Google Drive بنجاح'
                                            : res.errorMessage;
                                      });
                                    },
                              icon: const Icon(Icons.sync_rounded),
                              label: const Text('مزامنة الآن'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: ctrl.syncStatus == SyncStatus.syncing
                                  ? null
                                  : () async {
                                      setSheetState(() {
                                        sheetFeedback = null;
                                        sheetFeedbackOk = false;
                                      });
                                      final res = await ctrl.restoreFromCloud();
                                      if (!ctx.mounted || res == null) return;
                                      setSheetState(() {
                                        sheetFeedbackOk = res.ok;
                                        sheetFeedback = res.ok
                                            ? 'تمت الاستعادة (${res.pulledContacts} حساب / ${res.pulledTransactions} معاملة)'
                                            : res.errorMessage;
                                      });
                                    },
                              icon: const Icon(Icons.cloud_download_outlined),
                              label: const Text('استعادة'),
                            ),
                          ),
                        ],
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () async {
                            await ctrl.signOutGoogle();
                            if (ctx.mounted) {
                              setSheetState(() => sheetFeedback = null);
                            }
                          },
                          icon: const Icon(Icons.logout_rounded, size: 16),
                          label: const Text('تسجيل الخروج'),
                        ),
                      ),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: KunnashColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ctrl.serverUrl.isNotEmpty
                                  ? ctrl.serverUrl
                                  : 'لم يتم ضبط رابط السيرفر',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'الحالة: ${ctrl.syncStatus.labelAr}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: KunnashColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: ctrl.syncStatus == SyncStatus.syncing
                            ? null
                            : () async {
                                setSheetState(() => sheetFeedback = null);
                                final res = await ctrl.syncNow();
                                if (!ctx.mounted || res == null) return;
                                setSheetState(() {
                                  sheetFeedbackOk = res.ok;
                                  sheetFeedback = res.ok
                                      ? 'تمت المزامنة بنجاح'
                                      : res.errorMessage;
                                });
                              },
                        icon: const Icon(Icons.sync_rounded),
                        label: const Text('مزامنة الآن'),
                      ),
                    ],
                    if (errorText != null && errorText.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Builder(
                        builder: (_) {
                          final isOk = sheetFeedback != null && sheetFeedbackOk;
                          return Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: isOk
                                  ? KunnashColors.greenSoft
                                  : KunnashColors.redSoft,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              errorText,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: isOk
                                    ? KunnashColors.green
                                    : KunnashColors.red,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                    const Divider(height: 24),
                    LocalBackupSection(controller: ctrl, compact: true),
                    const Divider(height: 20),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => SettingsScreen(controller: ctrl),
                          ),
                        );
                      },
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('فتح إعدادات المزامنة المتقدمة'),
                    ),
                  ],
                ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _quickWhatsApp(ContactSummary summary) async {
    final txs = await widget.controller.getTransactionsForContact(summary.contact.id);
    if (!mounted) return;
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
        transactions: txs,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;

    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final active = ctrl.activeLedger;
        final currency = ctrl.currency;
        final receivable = ctrl.totalReceivable(active);
        final payable = ctrl.totalPayable(active);
        final net = ctrl.netTotal(active);
        final items = ctrl.filteredSummaries;

        return Scaffold(
          appBar: AppBar(
            title: const Row(
              children: [
                Icon(Icons.menu_book_rounded, color: KunnashColors.accent),
                SizedBox(width: 8),
                Text('عمر كناش'),
              ],
            ),
            actions: [
              _SyncChip(
                status: ctrl.syncStatus,
                unsyncedCount: ctrl.unsyncedCount,
                onTap: _showCloudSyncSheet,
              ),
              IconButton(
                tooltip: 'الإعدادات والمزامنة',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SettingsScreen(controller: ctrl),
                    ),
                  );
                },
              ),
            ],
            bottom: TabBar(
              controller: _tabCtrl,
              indicatorColor: KunnashColors.accent,
              indicatorWeight: 3.5,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white70,
              labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              tabs: const [
                Tab(text: 'دفتر العملاء', icon: Icon(Icons.groups_rounded)),
                Tab(text: 'دفتر الموردين', icon: Icon(Icons.local_shipping_outlined)),
              ],
            ),
          ),
          body: Column(
            children: [
              Container(
                color: KunnashColors.primaryDark,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _LedgerStat(
                          label: 'إجمالي لك',
                          amount: MoneyFormatter.format(receivable, currency: currency),
                          color: KunnashColors.green,
                        ),
                      ),
                      Container(width: 1, height: 34, color: KunnashColors.border),
                      Expanded(
                        child: _LedgerStat(
                          label: 'إجمالي عليك',
                          amount: MoneyFormatter.format(payable, currency: currency),
                          color: KunnashColors.red,
                        ),
                      ),
                      Container(width: 1, height: 34, color: KunnashColors.border),
                      Expanded(
                        child: _LedgerStat(
                          label: 'الصافي',
                          amount: MoneyFormatter.format(net.abs(), currency: currency),
                          color: net > 0
                              ? KunnashColors.green
                              : (net < 0 ? KunnashColors.red : KunnashColors.primary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: ctrl.setSearchQuery,
                  decoration: InputDecoration(
                    hintText: 'ابحث بالاسم أو رقم الهاتف...',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: ctrl.searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchCtrl.clear();
                              ctrl.setSearchQuery('');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final f in BalanceFilter.values)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: ChoiceChip(
                          label: Text(f.labelAr),
                          selected: ctrl.filter == f,
                          selectedColor: KunnashColors.primarySoft,
                          onSelected: (_) => ctrl.setFilter(f),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                active == LedgerType.customer
                                    ? Icons.person_search_outlined
                                    : Icons.inventory_2_outlined,
                                size: 60,
                                color: Colors.grey.shade400,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'لا يوجد ${active == LedgerType.customer ? "عملاء" : "موردون"} في ${active.titleAr}',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: KunnashColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'اضغط زر "إضافة ${active.singularAr}" بالأسفل للبدء',
                                style: const TextStyle(color: KunnashColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: ctrl.syncNow,
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 92),
                          itemCount: items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final summary = items[index];
                            final c = summary.contact;
                            final isPos = summary.balanceStatus > 0;
                            final isNeg = summary.balanceStatus < 0;
                            final badgeColor = isPos
                                ? KunnashColors.green
                                : (isNeg ? KunnashColors.red : KunnashColors.textSecondary);
                            final badgeBg = isPos
                                ? KunnashColors.greenSoft
                                : (isNeg ? KunnashColors.redSoft : const Color(0xFFF1F5F9));

                            return Card(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => ContactDetailScreen(
                                        controller: ctrl,
                                        contactId: c.id,
                                      ),
                                    ),
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      ContactAvatar(contact: c, radius: 23),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    c.name,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 15,
                                                      fontWeight: FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                                if (summary.hasUnsyncedChanges) ...[
                                                  const SizedBox(width: 6),
                                                  Tooltip(
                                                    message: 'يوجد بيانات غير متزامنة',
                                                    child: Container(
                                                      key: Key(
                                                        'contact_unsynced_icon_${c.id}',
                                                      ),
                                                      padding: const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 2,
                                                      ),
                                                      decoration: BoxDecoration(
                                                        color: KunnashColors.amberSoft,
                                                        borderRadius:
                                                            BorderRadius.circular(99),
                                                      ),
                                                      child: const Row(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Icon(
                                                            Icons.cloud_upload_outlined,
                                                            size: 13,
                                                            color: KunnashColors.amber,
                                                          ),
                                                          SizedBox(width: 3),
                                                          Text(
                                                            'غير متزامن',
                                                            style: TextStyle(
                                                              fontSize: 10,
                                                              fontWeight: FontWeight.w800,
                                                              color: KunnashColors.amber,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              c.phone.isNotEmpty
                                                  ? c.phone
                                                  : '${summary.txCount} معاملة',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: KunnashColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            MoneyFormatter.format(
                                              summary.netBalance.abs(),
                                              currency: currency,
                                            ),
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w900,
                                              color: badgeColor,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: badgeBg,
                                              borderRadius: BorderRadius.circular(99),
                                            ),
                                            child: Text(
                                              summary.statusLabelAr,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                                color: badgeColor,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(width: 6),
                                      IconButton(
                                        tooltip: 'إرسال ملخص واتساب',
                                        icon: const Icon(
                                          Icons.chat_rounded,
                                          color: KunnashColors.whatsapp,
                                        ),
                                        onPressed: () => _quickWhatsApp(summary),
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
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('add_contact_fab'),
            backgroundColor: KunnashColors.primary,
            foregroundColor: Colors.white,
            onPressed: _showAddContactDialog,
            icon: const Icon(Icons.person_add_alt_1_rounded),
            label: Text('إضافة ${active.singularAr}'),
          ),
        );
      },
    );
  }
}

class _LedgerStat extends StatelessWidget {
  const _LedgerStat({
    required this.label,
    required this.amount,
    required this.color,
  });

  final String label;
  final String amount;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: KunnashColors.textSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              amount,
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

class _SyncChip extends StatelessWidget {
  const _SyncChip({
    required this.status,
    required this.unsyncedCount,
    required this.onTap,
  });
  final SyncStatus status;
  final int unsyncedCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (status == SyncStatus.syncing) {
      return IconButton(
        tooltip: status.labelAr,
        onPressed: onTap,
        icon: const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: KunnashColors.accent,
          ),
        ),
      );
    }

    if (unsyncedCount > 0) {
      final isErr = status == SyncStatus.offline || status == SyncStatus.error;
      final badgeColor = isErr ? KunnashColors.red : KunnashColors.accent;
      final iconData = isErr ? Icons.cloud_off_rounded : Icons.cloud_upload_rounded;
      final iconColor = isErr ? const Color(0xFFFCA5A5) : KunnashColors.accent;
      final label = unsyncedCount > 99 ? '99+' : '$unsyncedCount';

      return IconButton(
        tooltip: 'يوجد $unsyncedCount بيانات غير متزامنة',
        onPressed: onTap,
        icon: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(iconData, color: iconColor),
            Positioned(
              top: -5,
              right: -7,
              child: Container(
                key: const Key('unsynced_appbar_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                decoration: BoxDecoration(
                  color: badgeColor,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: KunnashColors.primaryDark, width: 1),
                ),
                alignment: Alignment.center,
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                    height: 1,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final IconData icon;
    final Color color;
    switch (status) {
      case SyncStatus.synced:
        icon = Icons.cloud_done_rounded;
        color = const Color(0xFF4ADE80);
      case SyncStatus.offline:
      case SyncStatus.error:
        icon = Icons.cloud_off_rounded;
        color = const Color(0xFFFCA5A5);
      case SyncStatus.idle:
      case SyncStatus.pending:
      case SyncStatus.syncing:
        icon = Icons.cloud_queue_rounded;
        color = Colors.white70;
    }

    return IconButton(
      tooltip: status.labelAr,
      onPressed: onTap,
      icon: Icon(icon, color: color),
    );
  }
}

class _AddContactSheet extends StatefulWidget {
  const _AddContactSheet({
    required this.controller,
    required this.active,
  });

  final LedgerController controller;
  final LedgerType active;

  @override
  State<_AddContactSheet> createState() => _AddContactSheetState();
}

class _AddContactSheetState extends State<_AddContactSheet> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _phoneCtrl = TextEditingController();
  String _selectedPreset = '';
  String _selectedImagePath = '';
  String? _err;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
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
                'إضافة ${active.singularAr} جديد',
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
                  });
                },
                onImagePicked: (path) {
                  setState(() {
                    _selectedImagePath = path;
                    _selectedPreset = '';
                  });
                },
                onClear: () {
                  setState(() {
                    _selectedPreset = '';
                    _selectedImagePath = '';
                  });
                },
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('contact_name_field'),
                controller: _nameCtrl,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'اسم ال${active.singularAr}',
                  prefixIcon: const Icon(Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('contact_phone_field'),
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'رقم الهاتف / واتساب',
                  hintText: '+2010xxxxxxxx',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              if (_err != null) ...[
                const SizedBox(height: 8),
                Text(_err!, style: const TextStyle(color: KunnashColors.red)),
              ],
              const SizedBox(height: 16),
              ElevatedButton.icon(
                key: const Key('save_contact_btn'),
                onPressed: () async {
                  if (_nameCtrl.text.trim().isEmpty) {
                    setState(() => _err = 'يرجى كتابة الاسم');
                    return;
                  }
                  final c = await widget.controller.addContact(
                    ledgerType: active,
                    name: _nameCtrl.text,
                    phone: _phoneCtrl.text,
                    avatarPreset: _selectedPreset,
                    sourceAvatarPath:
                        _selectedImagePath.isNotEmpty ? _selectedImagePath : null,
                  );
                  if (context.mounted) Navigator.of(context).pop(c);
                },
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: Text('حفظ ال${active.singularAr}'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
