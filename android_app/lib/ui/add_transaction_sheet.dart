import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/ledger_models.dart';
import 'theme.dart';

class AddTransactionResult {
  const AddTransactionResult({
    required this.direction,
    required this.amountPiasters,
    required this.note,
    required this.occurredAtMs,
    this.newImagePath,
    this.removeExistingImage = false,
  });

  final TxDirection direction;
  final int amountPiasters;
  final String note;
  final int occurredAtMs;
  final String? newImagePath;
  final bool removeExistingImage;
}

class AddTransactionSheet extends StatefulWidget {
  const AddTransactionSheet({
    super.key,
    required this.initialDirection,
    required this.currency,
    this.existing,
  });

  final TxDirection initialDirection;
  final String currency;
  final LedgerTransaction? existing;

  @override
  State<AddTransactionSheet> createState() => _AddTransactionSheetState();
}

class _AddTransactionSheetState extends State<AddTransactionSheet> {
  final ImagePicker _picker = ImagePicker();
  late TxDirection _direction;
  late TextEditingController _amountCtrl;
  late TextEditingController _noteCtrl;
  late DateTime _selectedDate;
  String? _newImagePath;
  bool _removeExistingImage = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    _direction = ex?.direction ?? widget.initialDirection;
    final initialAmount = ex != null
        ? (ex.amountPiasters % 100 == 0
            ? '${ex.amountPiasters ~/ 100}'
            : '${ex.amountPiasters ~/ 100}.${(ex.amountPiasters % 100).toString().padLeft(2, '0')}')
        : '';
    _amountCtrl = TextEditingController(text: initialAmount);
    _noteCtrl = TextEditingController(text: ex?.note ?? '');
    _selectedDate = ex != null
        ? DateTime.fromMillisecondsSinceEpoch(ex.occurredAtMs)
        : DateTime.now();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        imageQuality: 78,
        maxWidth: 1600,
      );
      if (file != null && mounted) {
        setState(() {
          _newImagePath = file.path;
          _removeExistingImage = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = 'تعذر اختيار الصورة: $e';
      });
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      locale: const Locale('ar'),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedDate = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _selectedDate.hour,
          _selectedDate.minute,
        );
      });
    }
  }

  void _save() {
    final piasters = MoneyFormatter.parseToPiasters(_amountCtrl.text);
    if (piasters == null || piasters <= 0) {
      setState(() => _errorText = 'من فضلك أدخل مبلغاً صحيحاً أكبر من صفر');
      return;
    }
    Navigator.of(context).pop(
      AddTransactionResult(
        direction: _direction,
        amountPiasters: piasters,
        note: _noteCtrl.text.trim(),
        occurredAtMs: _selectedDate.millisecondsSinceEpoch,
        newImagePath: _newImagePath,
        removeExistingImage: _removeExistingImage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isGave = _direction == TxDirection.gave;
    final activeColor = isGave ? KunnashColors.red : KunnashColors.green;
    final existingPath = widget.existing?.imagePath ?? '';
    final previewPath = _newImagePath ??
        (!_removeExistingImage && existingPath.isNotEmpty ? existingPath : null);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.existing == null ? 'تسجيل مبلغ جديد' : 'تعديل المعاملة',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _DirectionButton(
                      label: 'أعطيت',
                      selected: isGave,
                      color: KunnashColors.red,
                      onTap: () => setState(() => _direction = TxDirection.gave),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DirectionButton(
                      label: 'أخذت',
                      selected: !isGave,
                      color: KunnashColors.green,
                      onTap: () => setState(() => _direction = TxDirection.took),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('tx_amount_field'),
                controller: _amountCtrl,
                autofocus: widget.existing == null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: activeColor,
                ),
                decoration: InputDecoration(
                  labelText: 'المبلغ',
                  suffixText: widget.currency,
                  prefixIcon: Icon(Icons.payments_outlined, color: activeColor),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('tx_note_field'),
                controller: _noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'ملاحظة كتابية (اختياري)',
                  hintText: 'مثال: فاتورة رقم 12 أو دفعة من الحساب',
                  prefixIcon: Icon(Icons.notes_rounded),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickDate,
                      icon: const Icon(Icons.calendar_today_outlined, size: 18),
                      label: Text(
                        MoneyFormatter.formatDate(_selectedDate.millisecondsSinceEpoch),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickImage(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_outlined, size: 18),
                      label: const Text('صورة بالكاميرا'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined, size: 18),
                      label: const Text('من المعرض'),
                    ),
                  ),
                ],
              ),
              if (previewPath != null) ...[
                const SizedBox(height: 10),
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(previewPath),
                        height: 130,
                        width: double.infinity,
                        cacheHeight: 390,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: Colors.black54,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.close, color: Colors.white, size: 18),
                          onPressed: () => setState(() {
                            _newImagePath = null;
                            _removeExistingImage = true;
                          }),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorText!,
                  style: const TextStyle(color: KunnashColors.red, fontSize: 13),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton.icon(
                key: const Key('tx_save_btn'),
                style: ElevatedButton.styleFrom(backgroundColor: activeColor),
                onPressed: _save,
                icon: const Icon(Icons.check_rounded),
                label: Text(widget.existing == null ? 'حفظ المبلغ' : 'حفظ التعديل'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DirectionButton extends StatelessWidget {
  const _DirectionButton({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: selected ? color : color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color, width: selected ? 1.8 : 1),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : color,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}
