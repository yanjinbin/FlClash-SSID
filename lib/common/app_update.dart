import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/macos_update.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:path/path.dart';
import 'package:url_launcher/url_launcher.dart';

sealed class UpdateDownload {
  const UpdateDownload(this.tag);

  final String tag;
}

final class UpdateAvailable extends UpdateDownload {
  const UpdateAvailable(super.tag, {this.summary, this.canSelfUpdate = true});

  final String? summary;
  final bool canSelfUpdate;
}

final class UpdateDownloading extends UpdateDownload {
  const UpdateDownloading(
    super.tag, {
    this.received = 0,
    this.total = 0,
    this.staging = false,
  });

  final int received;

  /// Zero until the server reports a length.
  final int total;

  final bool staging;
}

final class UpdateReady extends UpdateDownload {
  const UpdateReady(super.tag, this.path);

  final String path;
}

final class UpdateInstalling extends UpdateDownload {
  const UpdateInstalling(super.tag);
}

@visibleForTesting
SelfUpdateAsset? Function() resolveSelfUpdateAsset = () => selfUpdateAssetFor(
  Abi.current(),
  replaceable: system.isWindows
      ? isInstalledWindowsBuild
      : macosAppUpdate?.canReplace ?? false,
);

final MacosAppUpdate? macosAppUpdate = switch (system.isMacOS
    ? appBundleOf(Platform.resolvedExecutable)
    : null) {
  final bundle? => MacosAppUpdate(bundle),
  null => null,
};

Future<String> get macosInstallFailurePath async {
  return join(await appPath.updateDirPath, 'install-failed');
}

SelfUpdateAsset? get selfUpdateAsset => resolveSelfUpdateAsset();

@visibleForTesting
Future<bool> Function(Uri uri) launchReleasePage = launchUrl;

const appReleaseLine = ReleaseLine.dev;

const _builtReleaseTag = String.fromEnvironment('RELEASE_TAG');
const _builtBuildNumber = String.fromEnvironment('BUILD_NUMBER');

/// A split APK adds its ABI to the build number the package reports.
int? installedBuildNumber(
  String packageBuild, {
  String builtNumber = _builtBuildNumber,
}) => int.tryParse(builtNumber) ?? int.tryParse(packageBuild);

/// A prerelease build carries only `X.Y.Z` as its version name, so the tag
/// tool/package.dart writes into env.json is what tells it apart.
ReleaseVersion installedReleaseVersion(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) {
  final tag = isForkTag(builtTag) ? appVersionOfTag(builtTag) : builtTag;
  return ReleaseVersion.tryParse(tag) ??
      ReleaseVersion.tryParse(packageVersion) ??
      const ReleaseVersion(0, 0, 0);
}

/// About names a prerelease by its tag, which its version name leaves out.
String installedVersionLabel(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) {
  final label = isForkTag(builtTag) ? releaseLabelOfTag(builtTag) : builtTag;
  return ReleaseVersion.tryParse(label)?.toString() ?? 'v$packageVersion';
}

/// The installed version as the update card sets it beside a tag without its
/// leading `v`.
String installedVersionName(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) => installedVersionLabel(
  packageVersion,
  builtTag: builtTag,
).replaceFirst(RegExp('^v'), '');

String installedClientVersion(
  String packageVersion,
  String packageBuild, {
  String builtTag = _builtReleaseTag,
  String builtNumber = _builtBuildNumber,
}) {
  final label = installedVersionName(packageVersion, builtTag: builtTag);
  final build = installedBuildNumber(packageBuild, builtNumber: builtNumber);
  if (build == null || build <= 0) {
    return label;
  }
  final suffix = '$build';
  if (label.endsWith('-$suffix') || label.endsWith('+$suffix')) {
    return label;
  }
  return '$label-$suffix';
}

Future<bool> openReleasePage(String tag) {
  return launchReleasePage(
    Uri.https('github.com', '/$repository/releases/tag/$tag'),
  );
}

Uri releaseAssetUri(String tag, String name) {
  return Uri.https('github.com', '/$repository/releases/download/$tag/$name');
}

Future<String> fileSha256(String path) {
  return Isolate.run(() async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  });
}

// The installer that relaunched the app may still hold its file open.
Future<void> clearUpdateDownloads() async {
  try {
    await app?.clearDownloads();
    await safeDeletePath(await appPath.updateDirPath);
  } on PlatformException catch (error) {
    commonPrint.log(
      'Clearing system downloads failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  } on FileSystemException catch (error) {
    commonPrint.log(
      'Clearing update downloads failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  }
}

// Inno Setup writes unins000.exe beside the app; the portable zip has none.
bool get isInstalledWindowsBuild {
  return File(join(appPath.executableDirPath, 'unins000.exe')).existsSync();
}

// inno_setup.iss waits for `updatefrom` to exit, then relaunches the app.
String windowsUpdateArguments(int pid) {
  return '/SILENT /SUPPRESSMSGBOXES /NORESTART /SP- /updatefrom=$pid';
}
