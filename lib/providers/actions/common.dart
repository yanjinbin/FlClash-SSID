part of '../action.dart';

@Riverpod(keepAlive: true)
class CommonAction extends _$CommonAction {
  CoreController get _core => ref.read(coreHandlerProvider);
  bool _isUpdatingTraffic = false;
  bool _isAutoCheckingUpdate = false;
  bool _isAutoCheckingZashboard = false;
  CancelToken? _updateCancelToken;

  @override
  void build() {}

  void toggleRunning() {
    final running = !ref.read(isStartProvider);
    if (running && ref.read(coreStatusProvider) == CoreStatus.disconnected) {
      ref.read(setupActionProvider.notifier).resumeOnRestart();
      unawaited(
        globalState.safeRun(ref.read(coreActionProvider.notifier).restartCore),
      );
      return;
    }
    unawaited(
      globalState.safeRun(
        () => ref
            .read(setupActionProvider.notifier)
            .setRunning(
              running,
              initialize: running && !ref.read(initProvider),
            ),
      ),
    );
  }

  void updateSpeedStatistics() {
    ref
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(showTrayTitle: !state.showTrayTitle));
  }

  void updateMonochromeTrayIcon() {
    ref
        .read(appSettingProvider.notifier)
        .update(
          (state) =>
              state.copyWith(monochromeTrayIcon: !state.monochromeTrayIcon),
        );
  }

  void updateMode() {
    ref.read(patchClashConfigProvider.notifier).update((state) {
      final index = Mode.values.indexWhere((item) => item == state.mode);
      if (index == -1) return state;
      final nextIndex = index + 1 > Mode.values.length - 1 ? 0 : index + 1;
      return state.copyWith(mode: Mode.values[nextIndex]);
    });
  }

  Future<void> updateTraffic() async {
    if (_isUpdatingTraffic) {
      return;
    }
    _isUpdatingTraffic = true;
    try {
      final onlyStatisticsProxy = ref.read(
        appSettingProvider.select((state) => state.onlyStatisticsProxy),
      );
      final [traffic, totalTraffic] = await Future.wait([
        _readTraffic(() => _core.getTraffic(onlyStatisticsProxy)),
        _readTraffic(() => _core.getTotalTraffic(onlyStatisticsProxy)),
      ]);
      if (traffic != null) {
        ref.read(trafficsProvider.notifier).addTraffic(traffic);
      }
      if (totalTraffic != null) {
        ref.read(totalTrafficProvider.notifier).value = totalTraffic;
      }
    } finally {
      _isUpdatingTraffic = false;
    }
  }

  Future<Traffic?> _readTraffic(Future<Traffic> Function() request) async {
    try {
      return await request();
    } catch (error) {
      commonPrint.log(
        'updateTraffic error: $error',
        logLevel: coreFailureLogLevel(error),
      );
      return null;
    }
  }

  Future<bool> autoCheckUpdate() async {
    final setting = ref.read(appSettingProvider);
    if (!setting.autoCheckUpdate || setting.disableUpdateCheck) return false;
    if (_isAutoCheckingUpdate ||
        !_isIntervalDue(setting.lastUpdateCheck, setting.updateCheckInterval)) {
      return false;
    }
    _isAutoCheckingUpdate = true;
    try {
      final Map<String, dynamic>? res;
      try {
        res = await request.checkForUpdate(setting.updateChannel);
      } catch (error) {
        commonPrint.log(
          'checkForUpdate failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
        return false;
      }
      ref
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(lastUpdateCheck: DateTime.now()));
      if (res != null) {
        final tag = res['tag_name'] as String;
        if (tag != setting.skippedUpdateVersion &&
            ref.read(updateDownloadStateProvider) == null) {
          ref
              .read(updateDownloadStateProvider.notifier)
              .value = UpdateAvailable(
            tag,
            summary: _updateSummary(res['body'] as String?),
            canSelfUpdate: selfUpdateAsset != null,
          );
        }
      }
      return res != null;
    } finally {
      _isAutoCheckingUpdate = false;
    }
  }

  Future<bool> autoCheckZashboardUpdate({bool force = false}) async {
    if (safeModeBuild) return false;
    final setting = ref.read(appSettingProvider);
    if (setting.disableUpdateCheck) return false;
    if (!force &&
        (!setting.autoCheckUpdate ||
            !_isIntervalDue(
              setting.lastZashboardUpdateCheck,
              setting.updateCheckInterval,
            ))) {
      return false;
    }
    if (_isAutoCheckingZashboard) return false;
    _isAutoCheckingZashboard = true;
    try {
      final remoteTag = await request.latestZashboardTag();
      final uiDir = await appPath.externalUiDirPath;
      final installedTag = await readInstalledZashboardVersion(uiDir);
      var updated = false;
      if (isNewerZashboardVersion(remoteTag, installedTag)) {
        final archive = await request.downloadZashboardArchive(remoteTag);
        await extractZashboardArchive(archive, uiDir, version: remoteTag);
        updated = true;
        commonPrint.log('zashboard updated to $remoteTag');
      }
      ref
          .read(appSettingProvider.notifier)
          .update(
            (state) => state.copyWith(lastZashboardUpdateCheck: DateTime.now()),
          );
      return updated;
    } catch (error) {
      commonPrint.log(
        'zashboard update check failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return false;
    } finally {
      _isAutoCheckingZashboard = false;
    }
  }

  bool _isIntervalDue(DateTime? last, int intervalDays) {
    if (last == null) return true;
    final elapsed = DateTime.now().difference(last);
    return elapsed.isNegative || elapsed >= Duration(days: intervalDays);
  }

  TextSpan _releaseSpan(BuildContext context, String tagName, String? body) {
    final version = parseReleaseChangelog(body);
    return TextSpan(
      text: '${releaseLabelOfTag(tagName)} \n',
      style: AppTextStyle.title2.of(context),
      children: version == null
          ? [
              TextSpan(text: '\n', style: AppTextStyle.subheadline.of(context)),
              for (final submit in parseReleaseBody(body))
                TextSpan(
                  text: '- $submit \n',
                  style: AppTextStyle.subheadline.of(context),
                ),
            ]
          : _changelogSpans(context, version),
    );
  }

  List<TextSpan> _changelogSpans(
    BuildContext context,
    ChangelogVersion version,
  ) {
    return [
      for (final group in version.visibleGroups) ...[
        TextSpan(
          text:
              '\n${changelogGroupTitle(currentAppLocalizations, group.type)}\n',
          style: AppTextStyle.subheadline
              .of(context, emphasized: true)
              .copyWith(
                color: group.type == ChangelogType.breaking
                    ? context.colorScheme.error
                    : context.colorScheme.primary,
              ),
        ),
        for (final entry in group.entries)
          TextSpan(
            text: '• ${entry.text}\n',
            style: AppTextStyle.subheadline.of(context),
          ),
      ],
    ];
  }

  String? _updateSummary(String? body) {
    final version = parseReleaseChangelog(body);
    if (version != null) {
      for (final group in version.visibleGroups) {
        if (group.entries.isNotEmpty) {
          return group.entries.first.text;
        }
      }
    }
    final bullets = parseReleaseBody(body);
    return bullets.isNotEmpty ? bullets.first : null;
  }

  Future<void> checkUpdateResultHandle({
    Map<String, dynamic>? data,
    bool isUser = false,
  }) async {
    if (data != null) {
      final tag = data['tag_name'] as String;
      if (!isUser && tag == ref.read(appSettingProvider).skippedUpdateVersion) {
        return;
      }
      final context = globalState.navigatorKey.currentContext!;
      final asset = selfUpdateAsset;
      final res = await dialogs.showMessage(
        title: currentAppLocalizations.discoverNewVersion,
        message: _releaseSpan(context, tag, data['body'] as String?),
        confirmText: asset == null
            ? currentAppLocalizations.goDownload
            : currentAppLocalizations.update,
        cancelText: currentAppLocalizations.skipThisVersion,
      );
      if (res == true) {
        if (asset == null) {
          _openReleasePage(tag);
        } else {
          unawaited(_downloadUpdate(tag, updateAssetName(tag, asset)));
        }
      } else if (res == false) {
        if (ref.read(updateDownloadStateProvider) is UpdateAvailable) {
          ref.read(updateDownloadStateProvider.notifier).value = null;
        }
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(skippedUpdateVersion: tag));
      } else if (ref.read(updateDownloadStateProvider) == null) {
        ref.read(updateDownloadStateProvider.notifier).value = UpdateAvailable(
          tag,
          summary: _updateSummary(data['body'] as String?),
          canSelfUpdate: asset != null,
        );
      }
    } else if (isUser) {
      unawaited(
        dialogs.showAlert(
          title: currentAppLocalizations.checkUpdate,
          message: TextSpan(text: currentAppLocalizations.checkUpdateError),
        ),
      );
    }
  }

  void startAvailableUpdate() {
    final current = ref.read(updateDownloadStateProvider);
    if (current is! UpdateAvailable) return;
    final asset = selfUpdateAsset;
    if (asset == null) {
      ref.read(updateDownloadStateProvider.notifier).value = null;
      _openReleasePage(current.tag);
      return;
    }
    unawaited(
      _downloadUpdate(current.tag, updateAssetName(current.tag, asset)),
    );
  }

  void skipAvailableUpdate() {
    final current = ref.read(updateDownloadStateProvider);
    if (current is! UpdateAvailable) return;
    ref.read(updateDownloadStateProvider.notifier).value = null;
    ref
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(skippedUpdateVersion: current.tag));
  }

  void _openReleasePage(String tag) {
    unawaited(openReleasePage(tag));
  }

  /// Downloads the latest release for this build even when it is not newer.
  Future<void> testUpdateDownload() async {
    final asset = selfUpdateAsset;
    if (asset == null || ref.read(updateDownloadStateProvider) != null) {
      return;
    }
    final channel = ref.read(appSettingProvider).updateChannel;
    final release = await globalState.loadingRun(
      () => request.newestRelease(channel),
      title: currentAppLocalizations.updateDownloadTest,
      tag: LoadingTag.checkUpdate,
    );
    if (release == null) return;
    final tag = release['tag_name'] as String;
    await _downloadUpdate(tag, updateAssetName(tag, asset));
  }

  Future<void> _downloadUpdate(String tag, String name) async {
    final download = ref.read(updateDownloadStateProvider.notifier);
    if (download.value != null && download.value is! UpdateAvailable) return;
    final cancelToken = CancelToken();
    _updateCancelToken = cancelToken;
    download.value = UpdateDownloading(tag);
    dialogs.showBanner(currentAppLocalizations.updateDownloadStarted);
    try {
      final directory = await appPath.updateDirPath;
      await clearUpdateDownloads();
      await Directory(directory).create(recursive: true);
      var shown = 0;
      var lastTotal = 0;
      final path = await request.downloadVerifiedRelease(
        tag: tag,
        name: name,
        directory: directory,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          // Every chunk would otherwise rebuild the status on its own frame.
          final step = total > 0 ? total / 100 : 1 << 20;
          if (received - shown < step && received != total) return;
          shown = received;
          lastTotal = total;
          download.value = UpdateDownloading(
            tag,
            received: received,
            total: total,
          );
        },
      );
      final String ready;
      if (macosAppUpdate case final macos?) {
        download.value = UpdateDownloading(
          tag,
          received: lastTotal,
          total: lastTotal,
          staging: true,
        );
        ready = await macos.stage(path, directory);
      } else {
        ready = path;
      }
      if (cancelToken.cancelError case final cancelled?) throw cancelled;
      download.value = UpdateReady(tag, ready);
      dialogs.showBanner(
        currentAppLocalizations.updateReadyTip,
        level: BannerLevel.success,
        onTap: () => unawaited(installUpdate()),
      );
    } catch (error) {
      download.value = null;
      await clearUpdateDownloads();
      if (error is DioException && CancelToken.isCancel(error)) {
        return;
      }
      if (error is ReleaseFileMissingException) {
        _openReleasePage(tag);
        dialogs.showBanner(currentAppLocalizations.updateFileMissing);
        return;
      }
      commonPrint.log(
        'Update download failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
        tag,
        userFacingErrorMessage(error, currentAppLocalizations),
      );
    } finally {
      if (identical(_updateCancelToken, cancelToken)) {
        _updateCancelToken = null;
      }
    }
  }

  void cancelUpdateDownload() {
    _updateCancelToken?.cancel();
  }

  Future<void> discardUpdate() async {
    if (ref.read(updateDownloadStateProvider) is! UpdateReady) return;
    ref.read(updateDownloadStateProvider.notifier).value = null;
    await clearUpdateDownloads();
  }

  Future<void> installUpdate() async {
    final download = ref.read(updateDownloadStateProvider);
    if (download is! UpdateReady) return;
    if (system.isAndroid) {
      ref.read(updateDownloadStateProvider.notifier).value = UpdateInstalling(
        download.tag,
      );
      final status = await app?.installPackage(download.path);
      ref.read(updateDownloadStateProvider.notifier).value = null;
      await clearUpdateDownloads();
      if (status != null && packageInstallFailed(status)) {
        await _showUpdateFailure(
          download.tag,
          currentAppLocalizations.updateInstallFailed,
        );
      }
      return;
    }
    if (macosAppUpdate case final macos?) {
      await _installMacosUpdate(macos, download);
      return;
    }
    ref.read(updateDownloadStateProvider.notifier).value = UpdateInstalling(
      download.tag,
    );
    final started = windows?.runas(download.path, windowsUpdateArguments(pid));
    if (started == true) {
      await ref.read(systemActionProvider.notifier).handleExit();
    } else if (started == false) {
      ref.read(updateDownloadStateProvider.notifier).value = download;
      await _showUpdateFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
      );
    } else {
      ref.read(updateDownloadStateProvider.notifier).value = download;
    }
  }

  Future<void> _installMacosUpdate(
    MacosAppUpdate macos,
    UpdateReady download,
  ) async {
    ref.read(updateDownloadStateProvider.notifier).value = UpdateInstalling(
      download.tag,
    );
    try {
      final started = await macos.install(
        staged: download.path,
        tag: download.tag,
        marker: await macosInstallFailurePath,
      );
      if (!started) {
        ref.read(updateDownloadStateProvider.notifier).value = download;
        return;
      }
    } catch (error) {
      ref.read(updateDownloadStateProvider.notifier).value = download;
      commonPrint.log(
        'Update install failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
      );
      return;
    }
    await ref.read(systemActionProvider.notifier).handleExit();
  }

  /// Clears what an earlier update left behind and reports a macOS install
  /// that could not finish after the app quit.
  Future<void> settleUpdateDownloads() async {
    final failure = system.isMacOS
        ? await takeMacosInstallFailure(await macosInstallFailurePath)
        : null;
    await clearUpdateDownloads();
    if (failure == null) return;
    commonPrint.log(
      'Update install failed: ${failure.reason}',
      logLevel: LogLevel.warning,
    );
    await _showUpdateFailure(
      failure.tag,
      currentAppLocalizations.updateInstallFailed,
    );
  }

  Future<void> _showUpdateFailure(String tag, String message) async {
    final res = await dialogs.showMessage(
      title: currentAppLocalizations.updateFailed,
      message: TextSpan(text: message),
      confirmText: currentAppLocalizations.goDownload,
    );
    if (res == true) {
      _openReleasePage(tag);
    }
  }
}
