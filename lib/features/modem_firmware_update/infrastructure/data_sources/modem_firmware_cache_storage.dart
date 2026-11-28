import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/modem_firmware_update_entity.dart';

class ModemFirmwareCacheStorage {
  final Future<Directory> Function()? baseDirProvider;

  ModemFirmwareCacheStorage({this.baseDirProvider});

  Future<Directory> getCacheDirectory() async {
    final baseDir = baseDirProvider != null
        ? await baseDirProvider!()
        : await getApplicationSupportDirectory();
    final dir = Directory('${baseDir.path}${Platform.pathSeparator}modem_firmware');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  String fileBaseName(ModemFirmwareUpdateEntity update) {
    final cleanSha = update.fileSha256.trim().toLowerCase();
    final shaPrefix = cleanSha.length >= 12
        ? cleanSha.substring(0, 12)
        : (cleanSha.isNotEmpty ? cleanSha : 'nohash');
    final cleanHost = update.sourceHost.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final hostPart = cleanHost.isNotEmpty ? '${cleanHost}_' : '';
    return 'fw_$hostPart${update.releaseId}_$shaPrefix';
  }

  Future<File> targetFileFor(ModemFirmwareUpdateEntity update) async {
    final dir = await getCacheDirectory();
    return File('${dir.path}${Platform.pathSeparator}${fileBaseName(update)}.bin');
  }

  Future<File> partFileFor(ModemFirmwareUpdateEntity update) async {
    final dir = await getCacheDirectory();
    return File('${dir.path}${Platform.pathSeparator}${fileBaseName(update)}.bin.part');
  }

  /// التحقق من وجود ملف التحديث مكتملاً وموثقاً مسبقاً لتفادي إعادة التنزيل نهائياً
  Future<File?> getVerifiedCachedFile(ModemFirmwareUpdateEntity update) async {
    final target = await targetFileFor(update);
    if (await verifyFile(
      target,
      expectedSize: update.fileSize,
      expectedSha256: update.fileSha256,
    )) {
      return target;
    }

    // إذا كان ملف .part قد اكتمل مسبقاً لكن لم تُستكمل إعادة تسميته
    final part = await partFileFor(update);
    if (update.fileSize > 0 &&
        await part.exists() &&
        await part.length() == update.fileSize &&
        await verifyFile(
          part,
          expectedSize: update.fileSize,
          expectedSha256: update.fileSha256,
        )) {
      if (await target.exists()) await target.delete();
      return await part.rename(target.path);
    }

    return null;
  }

  Future<void> cleanupStaleFiles(ModemFirmwareUpdateEntity currentUpdate) async {
    try {
      final dir = await getCacheDirectory();
      final keepPrefix = fileBaseName(currentUpdate);
      await for (final entity in dir.list()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last;
          if (!name.startsWith(keepPrefix)) {
            await entity.delete();
          }
        }
      }
    } catch (_) {}
  }

  static Future<bool> verifyFile(
    File file, {
    required int expectedSize,
    required String expectedSha256,
  }) async {
    if (!await file.exists()) return false;
    final actualSize = await file.length();
    if (actualSize <= 0) return false;
    if (expectedSize > 0 && actualSize != expectedSize) return false;

    final cleanSha = expectedSha256.trim().toLowerCase();
    if (cleanSha.isEmpty) return true;

    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase() == cleanSha;
  }
}
