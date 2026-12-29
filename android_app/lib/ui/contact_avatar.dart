import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/ledger_models.dart';
import 'theme.dart';

class ContactAvatarPreset {
  const ContactAvatarPreset({
    required this.id,
    required this.labelAr,
    required this.icon,
    required this.startColor,
    required this.endColor,
  });

  final String id;
  final String labelAr;
  final IconData icon;
  final Color startColor;
  final Color endColor;

  static const List<ContactAvatarPreset> all = [
    ContactAvatarPreset(
      id: 'preset_1',
      labelAr: 'عميل',
      icon: Icons.person_rounded,
      startColor: Color(0xFF2563EB),
      endColor: Color(0xFF1D4ED8),
    ),
    ContactAvatarPreset(
      id: 'preset_2',
      labelAr: 'عميلة',
      icon: Icons.face_3_rounded,
      startColor: Color(0xFFEC4899),
      endColor: Color(0xFFBE185D),
    ),
    ContactAvatarPreset(
      id: 'preset_3',
      labelAr: 'متجر',
      icon: Icons.storefront_rounded,
      startColor: Color(0xFF10B981),
      endColor: Color(0xFF047857),
    ),
    ContactAvatarPreset(
      id: 'preset_4',
      labelAr: 'مورد',
      icon: Icons.local_shipping_rounded,
      startColor: Color(0xFFF59E0B),
      endColor: Color(0xFFB45309),
    ),
    ContactAvatarPreset(
      id: 'preset_5',
      labelAr: 'مميز',
      icon: Icons.workspace_premium_rounded,
      startColor: Color(0xFF8B5CF6),
      endColor: Color(0xFF6D28D9),
    ),
  ];

  static ContactAvatarPreset? byId(String id) {
    if (id.isEmpty) return null;
    for (final preset in all) {
      if (preset.id == id) return preset;
    }
    return null;
  }
}

class ContactAvatar extends StatelessWidget {
  const ContactAvatar({
    super.key,
    this.contact,
    this.name,
    this.avatarPreset = '',
    this.avatarImagePath = '',
    this.radius = 23,
  });

  final Contact? contact;
  final String? name;
  final String avatarPreset;
  final String avatarImagePath;
  final double radius;

  Widget _buildFallback(String effectiveName, String effectivePreset) {
    final preset = ContactAvatarPreset.byId(effectivePreset);
    if (preset != null) {
      return Container(
        width: radius * 2,
        height: radius * 2,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [preset.startColor, preset.endColor],
          ),
        ),
        child: Icon(
          preset.icon,
          color: Colors.white,
          size: radius * 1.05,
        ),
      );
    }

    final initials = effectiveName.isNotEmpty ? effectiveName.characters.first : '؟';
    return CircleAvatar(
      radius: radius,
      backgroundColor: KunnashColors.primarySoft,
      child: Text(
        initials,
        style: TextStyle(
          fontSize: radius * 0.78,
          fontWeight: FontWeight.w800,
          color: KunnashColors.primaryDark,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveName = (contact?.name ?? name ?? '').trim();
    final effectivePreset = contact?.avatarPreset ?? avatarPreset;
    final effectivePath = contact?.avatarImagePath ?? avatarImagePath;

    if (effectivePath.isNotEmpty) {
      return ClipOval(
        child: Image.file(
          File(effectivePath),
          width: radius * 2,
          height: radius * 2,
          cacheWidth: (radius * 4).round(),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildFallback(effectiveName, effectivePreset),
        ),
      );
    }

    return _buildFallback(effectiveName, effectivePreset);
  }
}

class ContactAvatarPicker extends StatelessWidget {
  const ContactAvatarPicker({
    super.key,
    required this.name,
    required this.selectedPreset,
    required this.selectedImagePath,
    required this.onPresetSelected,
    required this.onImagePicked,
    required this.onClear,
  });

  final String name;
  final String selectedPreset;
  final String selectedImagePath;
  final ValueChanged<String> onPresetSelected;
  final ValueChanged<String> onImagePicked;
  final VoidCallback onClear;

  Future<void> _pickFromDevice(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'اختيار صورة من الجهاز',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: KunnashColors.primarySoft,
                child: Icon(Icons.photo_library_outlined, color: KunnashColors.primaryDark),
              ),
              title: const Text('من المعرض'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: KunnashColors.primarySoft,
                child: Icon(Icons.camera_alt_outlined, color: KunnashColors.primaryDark),
              ),
              title: const Text('التقاط بالكاميرا'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source == null) return;
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: source,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 80,
    );
    if (picked != null) {
      onImagePicked(picked.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasSelection = selectedImagePath.isNotEmpty || selectedPreset.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: KunnashColors.primary, width: 2),
                ),
                child: ContactAvatar(
                  name: name,
                  avatarPreset: selectedPreset,
                  avatarImagePath: selectedImagePath,
                  radius: 36,
                ),
              ),
              Positioned(
                bottom: -2,
                left: -2,
                child: InkWell(
                  onTap: () => _pickFromDevice(context),
                  borderRadius: BorderRadius.circular(99),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: KunnashColors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: const Icon(
                      Icons.add_a_photo_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'اختر صورة رمزية أو ارفع صورة من الجهاز',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: KunnashColors.textSecondary,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            for (int i = 0; i < ContactAvatarPreset.all.length; i++)
              _PresetTile(
                key: Key('avatar_preset_${i + 1}'),
                preset: ContactAvatarPreset.all[i],
                selected:
                    selectedImagePath.isEmpty && selectedPreset == ContactAvatarPreset.all[i].id,
                onTap: () => onPresetSelected(ContactAvatarPreset.all[i].id),
              ),
            InkWell(
              key: const Key('avatar_pick_device_btn'),
              onTap: () => _pickFromDevice(context),
              borderRadius: BorderRadius.circular(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selectedImagePath.isNotEmpty
                          ? KunnashColors.primarySoft
                          : const Color(0xFFF1F5F9),
                      border: Border.all(
                        color: selectedImagePath.isNotEmpty
                            ? KunnashColors.primary
                            : KunnashColors.border,
                        width: selectedImagePath.isNotEmpty ? 2.5 : 1.5,
                      ),
                    ),
                    child: Icon(
                      Icons.upload_rounded,
                      color: selectedImagePath.isNotEmpty
                          ? KunnashColors.primary
                          : KunnashColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'من الجهاز',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (hasSelection) ...[
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: onClear,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: KunnashColors.textSecondary,
            ),
            icon: const Icon(Icons.close_rounded, size: 16),
            label: const Text('إزالة الصورة'),
          ),
        ],
      ],
    );
  }
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    super.key,
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final ContactAvatarPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? KunnashColors.primary : Colors.transparent,
                    width: 2.5,
                  ),
                ),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [preset.startColor, preset.endColor],
                    ),
                  ),
                  child: Icon(preset.icon, color: Colors.white, size: 22),
                ),
              ),
              if (selected)
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: KunnashColors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: const Icon(Icons.check, size: 10, color: Colors.white),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            preset.labelAr,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? KunnashColors.primaryDark : KunnashColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
