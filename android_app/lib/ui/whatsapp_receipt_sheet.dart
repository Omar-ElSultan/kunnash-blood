import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/ledger_models.dart';
import 'contact_avatar.dart';
import 'theme.dart';

class WhatsAppReceiptSheet extends StatefulWidget {
  const WhatsAppReceiptSheet({
    super.key,
    required this.businessName,
    required this.currency,
    required this.summary,
    required this.transactions,
  });

  final String businessName;
  final String currency;
  final ContactSummary summary;
  final List<LedgerTransaction> transactions;

  @override
  State<WhatsAppReceiptSheet> createState() => _WhatsAppReceiptSheetState();
}

class _WhatsAppReceiptSheetState extends State<WhatsAppReceiptSheet> {
  static const MethodChannel _channel = MethodChannel('com.kunnash.blood/whatsapp');
  final GlobalKey _receiptKey = GlobalKey();
  bool _sending = false;
  String? _statusMsg;

  Future<void> _captureAndSend() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _statusMsg = null;
    });

    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary =
          _receiptKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('تعذر التقاط صورة كشف الحساب');
      }
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('تعذر تحويل الصورة إلى PNG');
      }

      final cacheDir = await getTemporaryDirectory();
      final receiptsDir = Directory(p.join(cacheDir.path, 'shared_receipts'));
      if (!await receiptsDir.exists()) {
        await receiptsDir.create(recursive: true);
      }
      final ts = DateTime.now().millisecondsSinceEpoch;
      final file = File(p.join(receiptsDir.path, 'kunnash_receipt_$ts.png'));
      await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);

      final s = widget.summary;
      final netStr = MoneyFormatter.format(s.netBalance.abs(), currency: widget.currency);
      final gaveStr = MoneyFormatter.format(s.totalGiven, currency: widget.currency);
      final tookStr = MoneyFormatter.format(s.totalReceived, currency: widget.currency);
      final stateText = s.balanceStatus > 0
          ? 'المطلوب سداده: $netStr'
          : (s.balanceStatus < 0 ? 'رصيد لكم لدينا: $netStr' : 'الحساب متصفي (0)');
      final message = 'كشف حساب من ${widget.businessName}\n'
          'الاسم: ${s.contact.name}\n'
          'أعطيناكم: $gaveStr\n'
          'استلمنا منكم: $tookStr\n'
          '$stateText';

      final mode = await _channel.invokeMethod<String>('shareImageToWhatsApp', {
        'imagePath': file.path,
        'phone': s.contact.phone,
        'message': message,
      });

      if (!mounted) return;
      Navigator.of(context).pop(mode ?? 'sent');
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMsg = 'تعذر فتح واتساب: ${e.message ?? e.code}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMsg = 'حدث خطأ: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final recent = widget.transactions.take(8).toList();
    final isReceivable = s.balanceStatus > 0;
    final isPayable = s.balanceStatus < 0;
    final statusColor = isReceivable
        ? KunnashColors.red
        : (isPayable ? KunnashColors.green : KunnashColors.primary);
    final statusTitle = isReceivable
        ? 'المطلوب سداده'
        : (isPayable ? 'رصيد لكم لدينا' : 'الحساب متصفي');

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'معاينة صورة ملخص الحساب',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              RepaintBoundary(
                key: _receiptKey,
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: KunnashColors.border, width: 1.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: KunnashColors.primaryDark,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.receipt_long_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.businessName,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const Text(
                                    'كشف حساب',
                                    style: TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              MoneyFormatter.formatDate(
                                DateTime.now().millisecondsSinceEpoch,
                              ),
                              style: const TextStyle(color: Colors.white70, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          ContactAvatar(contact: s.contact, radius: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.contact.name,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: KunnashColors.textPrimary,
                                  ),
                                ),
                                if (s.contact.phone.isNotEmpty)
                                  Text(
                                    s.contact.phone,
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: KunnashColors.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: KunnashColors.primarySoft,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              s.contact.ledgerType.singularAr,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: KunnashColors.primaryDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: _ReceiptBox(
                              title: 'أعطيت',
                              amount: MoneyFormatter.format(
                                s.totalGiven,
                                currency: widget.currency,
                              ),
                              bg: KunnashColors.redSoft,
                              fg: KunnashColors.red,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _ReceiptBox(
                              title: 'أخذت',
                              amount: MoneyFormatter.format(
                                s.totalReceived,
                                currency: widget.currency,
                              ),
                              bg: KunnashColors.greenSoft,
                              fg: KunnashColors.green,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: statusColor.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'الإجمالي ($statusTitle)',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: statusColor,
                              ),
                            ),
                            Text(
                              MoneyFormatter.format(
                                s.netBalance.abs(),
                                currency: widget.currency,
                              ),
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: statusColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (recent.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        const Text(
                          'آخر المعاملات',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: KunnashColors.textSecondary,
                          ),
                        ),
                        const Divider(height: 12),
                        for (final tx in recent)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Icon(
                                  tx.direction == TxDirection.gave
                                      ? Icons.arrow_upward_rounded
                                      : Icons.arrow_downward_rounded,
                                  size: 14,
                                  color: tx.direction == TxDirection.gave
                                      ? KunnashColors.red
                                      : KunnashColors.green,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    tx.note.isNotEmpty
                                        ? '${tx.direction.labelAr} - ${tx.note}'
                                        : tx.direction.labelAr,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  MoneyFormatter.format(
                                    tx.amountPiasters,
                                    currency: widget.currency,
                                  ),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: tx.direction == TxDirection.gave
                                        ? KunnashColors.red
                                        : KunnashColors.green,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      const SizedBox(height: 10),
                      const Center(
                        child: Text(
                          'تم الإنشاء بواسطة عمر كناش',
                          style: TextStyle(
                            fontSize: 10,
                            color: KunnashColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_statusMsg != null) ...[
                const SizedBox(height: 8),
                Text(
                  _statusMsg!,
                  style: const TextStyle(color: KunnashColors.red, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton.icon(
                key: const Key('confirm_send_whatsapp_btn'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: KunnashColors.whatsapp,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _sending ? null : _captureAndSend,
                icon: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.share_rounded),
                label: Text(_sending ? 'جاري التجهيز...' : 'إرسال إلى واتساب'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReceiptBox extends StatelessWidget {
  const _ReceiptBox({
    required this.title,
    required this.amount,
    required this.bg,
    required this.fg,
  });

  final String title;
  final String amount;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            amount,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
