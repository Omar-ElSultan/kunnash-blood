import 'dart:io';

import '../models/ledger_models.dart';
import 'local_db.dart';

class MediaSyncOutcome {
  const MediaSyncOutcome({
    required this.uploadedImages,
    required this.downloadedImages,
    required this.failedImageUploads,
    this.mediaError,
  });

  final int uploadedImages;
  final int downloadedImages;
  final int failedImageUploads;
  final String? mediaError;
}

/// Shared image upload/download orchestration used by both Blood Server and
/// Google Drive sync providers.
Future<MediaSyncOutcome> syncMediaAttachments({
  required LocalDatabase db,
  required Future<bool> Function(String imageId, String mime, List<int> bytes) upload,
  required Future<({String mime, String dataB64})?> Function(String imageId) download,
  bool forceDownloadMissing = false,
}) async {
  int uploadedImages = 0;
  int downloadedImages = 0;
  int failedImageUploads = 0;
  String? mediaError;

  // 1. Upload pending local attachments.
  final pendingUploads = await db.getPendingUploads();
  for (final row in pendingUploads) {
    final imageId = row['image_id'] as String? ?? '';
    final localPath = row['local_path'] as String? ?? '';
    final mime = row['mime'] as String? ?? 'image/jpeg';
    if (!isSafeAssetId(imageId)) {
      await db.deletePendingUpload(imageId);
      continue;
    }
    try {
      final file = File(localPath);
      if (localPath.isEmpty || !await file.exists()) {
        final stillReferenced = await db.isImageReferencedByActiveRecord(imageId);
        if (stillReferenced) {
          failedImageUploads += 1;
          mediaError ??= 'تعذر رفع بعض الصور المفقودة محلياً';
        } else {
          await db.deletePendingUpload(imageId);
        }
        continue;
      }
      final bytes = await file.readAsBytes();
      final ok = await upload(imageId, mime, bytes);
      if (ok) {
        await db.markImageUploaded(imageId);
        uploadedImages += 1;
      } else {
        failedImageUploads += 1;
        mediaError ??= 'فشل رفع بعض الصور المرفقة';
      }
    } catch (e) {
      failedImageUploads += 1;
      mediaError ??= 'فشل رفع صورة: $e';
    }
  }

  // 2. Download missing attachments for active contacts and transactions
  // whose parent contact is active.
  final activeContacts = await db.getAllContacts();
  final activeContactIds = activeContacts.map((c) => c.id).toSet();
  final neededIds = <String>{};

  for (final c in activeContacts) {
    if (c.avatarImageId.isEmpty) continue;
    final missing = c.avatarImagePath.isEmpty || !await File(c.avatarImagePath).exists();
    if (missing || (forceDownloadMissing && !await File(c.avatarImagePath).exists())) {
      neededIds.add(c.avatarImageId);
    }
  }

  final activeTxs = await db.getAllTransactions();
  for (final tx in activeTxs) {
    if (tx.imageId.isEmpty) continue;
    if (!activeContactIds.contains(tx.contactId)) continue;
    final missing = tx.imagePath.isEmpty || !await File(tx.imagePath).exists();
    if (missing || (forceDownloadMissing && !await File(tx.imagePath).exists())) {
      neededIds.add(tx.imageId);
    }
  }

  for (final imageId in neededIds) {
    if (!isSafeAssetId(imageId)) continue;
    try {
      final fetched = await download(imageId);
      if (fetched != null && fetched.dataB64.isNotEmpty) {
        await db.saveDownloadedImage(imageId, fetched.mime, fetched.dataB64);
        downloadedImages += 1;
      }
    } catch (e) {
      failedImageUploads += 1;
      mediaError ??= 'فشل تنزيل صورة: $e';
    }
  }

  return MediaSyncOutcome(
    uploadedImages: uploadedImages,
    downloadedImages: downloadedImages,
    failedImageUploads: failedImageUploads,
    mediaError: mediaError,
  );
}
