import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:path/path.dart' as p;

Future<String?> readInstalledZashboardVersion(String uiDir) async {
  final file = File(p.join(uiDir, zashboardVersionFileName));
  if (!await file.exists()) {
    return null;
  }
  final raw = (await file.readAsString()).trim();
  return raw.isEmpty ? null : raw;
}

bool isNewerZashboardVersion(String remoteTag, String? installedTag) {
  final remote = ReleaseVersion.tryParse(remoteTag);
  if (remote == null) {
    return false;
  }
  if (installedTag == null || installedTag.trim().isEmpty) {
    return true;
  }
  final installed = ReleaseVersion.tryParse(installedTag);
  if (installed == null) {
    return remoteTag.trim() != installedTag.trim();
  }
  return remote > installed;
}

Future<void> extractZashboardArchive(
  Uint8List bytes,
  String destDir, {
  required String version,
}) {
  return Isolate.run(
    () => _extractZashboardArchiveSync(bytes, destDir, version),
  );
}

void _extractZashboardArchiveSync(
  Uint8List bytes,
  String destDir,
  String version,
) {
  if (bytes.isEmpty) {
    throw const FormatException('Zashboard archive is empty');
  }
  final archive = ZipDecoder().decodeBytes(bytes);
  final parentDir = Directory(p.dirname(destDir));
  parentDir.createSync(recursive: true);

  final stagingDir = parentDir.createTempSync('.zashboard-staging-');
  Directory? backupDir;
  try {
    final prefix = _commonZipRoot(archive.files);
    for (final entry in archive.files) {
      var rel = p.posix.normalize(entry.name.replaceAll(r'\', '/'));
      while (rel.startsWith('/')) {
        rel = rel.substring(1);
      }
      if (prefix.isNotEmpty && rel.startsWith(prefix)) {
        rel = rel.substring(prefix.length);
      }
      if (rel.isEmpty || rel == '.') {
        continue;
      }
      if (rel == '..' || rel.startsWith('../')) {
        throw FormatException(
          'Illegal path in Zashboard archive: ${entry.name}',
        );
      }
      final targetPath = p.normalize(
        p.joinAll([stagingDir.path, ...p.posix.split(rel)]),
      );
      if (!p.isWithin(stagingDir.path, targetPath)) {
        throw FormatException(
          'Archive entry escapes staging directory: ${entry.name}',
        );
      }
      if (entry.isDirectory) {
        Directory(targetPath).createSync(recursive: true);
        continue;
      }
      final outFile = File(targetPath);
      outFile.parent.createSync(recursive: true);
      outFile.writeAsBytesSync(entry.readBytes() ?? const <int>[]);
    }

    final indexFile = File(p.join(stagingDir.path, 'index.html'));
    if (!indexFile.existsSync() || indexFile.lengthSync() == 0) {
      throw const FormatException(
        'Zashboard archive does not contain index.html',
      );
    }
    final trimmedVersion = version.trim();
    if (trimmedVersion.isNotEmpty) {
      File(
        p.join(stagingDir.path, zashboardVersionFileName),
      ).writeAsStringSync('$trimmedVersion\n');
    }

    final dest = Directory(destDir);
    if (dest.existsSync()) {
      final backupPath = p.join(
        parentDir.path,
        '.zashboard-backup-${DateTime.now().microsecondsSinceEpoch}',
      );
      backupDir = dest.renameSync(backupPath);
    }
    try {
      stagingDir.renameSync(destDir);
    } catch (_) {
      if (backupDir != null && backupDir.existsSync() && !dest.existsSync()) {
        backupDir.renameSync(destDir);
      }
      rethrow;
    }
    if (backupDir != null && backupDir.existsSync()) {
      backupDir.deleteSync(recursive: true);
    }
  } finally {
    if (stagingDir.existsSync()) {
      stagingDir.deleteSync(recursive: true);
    }
  }
}

String _commonZipRoot(List<ArchiveFile> files) {
  String? root;
  for (final entry in files) {
    var clean = p.posix.normalize(entry.name.replaceAll(r'\', '/'));
    while (clean.startsWith('/')) {
      clean = clean.substring(1);
    }
    if (clean.isEmpty || clean == '.') {
      continue;
    }
    final slash = clean.indexOf('/');
    if (slash == -1 && !entry.isDirectory) {
      return '';
    }
    final first = slash == -1 ? clean : clean.substring(0, slash);
    if (root == null) {
      root = first;
    } else if (root != first) {
      return '';
    }
  }
  return root == null ? '' : '$root/';
}
