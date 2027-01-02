import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import 'card.dart';

double dashboardUpdateBannerHeight(
  DashboardDensity density,
  double scale,
  UpdateDownload download,
) {
  final hasBar = download is! UpdateAvailable;
  final base = switch ((density.isCompact, hasBar)) {
    (true, false) => 64,
    (false, false) => 72,
    (true, true) => 80,
    (false, true) => 88,
  };
  return base * scale;
}

String _downloadProgressDetail(UpdateDownloading download) {
  final received = download.received.traffic.show;
  if (download.total <= 0) {
    return received;
  }
  final percent = (download.received * 100 ~/ download.total).clamp(0, 100);
  return '$percent% · $received / ${download.total.traffic.show}';
}

class DashboardUpdateBanner extends ConsumerWidget {
  const DashboardUpdateBanner({
    super.key,
    required this.download,
    required this.isDesktopPlatform,
  });

  final UpdateDownload download;
  final bool isDesktopPlatform;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = DashboardDensityScope.of(context);
    final l = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final action = ref.read(commonActionProvider.notifier);
    final versionLabel = releaseLabelOfTag(download.tag);
    const tabular = [FontFeature.tabularFigures()];

    final (
      Color accent,
      Glyph glyph,
      String title,
      String subtitle,
      bool showProgress,
      double? progress,
      Widget? actions,
    ) = switch (download) {
      UpdateAvailable(:final summary, :final canSelfUpdate) => (
        colorScheme.primary,
        AppGlyphs.autoCheckUpdate,
        '${l.discoverNewVersion} $versionLabel',
        summary ?? l.updateDownloadStarted,
        false,
        null,
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton(
              onPressed: action.skipAvailableUpdate,
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: action.startAvailableUpdate,
              child: Text(canSelfUpdate ? l.update : l.goDownload),
            ),
          ],
        ),
      ),
      UpdateDownloading(:final received, :final total, :final staging) => (
        colorScheme.primary,
        AppGlyphs.autoCheckUpdate,
        '${staging ? l.preparingUpdate : l.downloadingUpdate} $versionLabel',
        staging
            ? l.updateRestartTip
            : _downloadProgressDetail(download as UpdateDownloading),
        true,
        staging || total <= 0 ? null : (received / total).clamp(0.0, 1.0),
        TextButton(
          onPressed: staging ? null : action.cancelUpdateDownload,
          child: Text(l.cancel),
        ),
      ),
      UpdateReady() => (
        colorScheme.success,
        AppGlyphs.checkCircle,
        '${l.updateReady} $versionLabel',
        isDesktopPlatform ? l.updateRestartTip : l.updateReadyTip,
        true,
        1.0,
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton(
              onPressed: () => unawaited(action.discardUpdate()),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => unawaited(action.installUpdate()),
              child: Text(
                isDesktopPlatform ? l.updateAndRestart : l.installUpdate,
              ),
            ),
          ],
        ),
      ),
      UpdateInstalling() => (
        colorScheme.success,
        AppGlyphs.sync,
        '${l.installingUpdate} $versionLabel',
        l.updateRestartTip,
        true,
        null,
        null,
      ),
    };

    final info = Row(
      spacing: 12,
      children: [
        GlyphIcon(glyph, size: 22, color: accent),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.subheadline
                    .of(context, emphasized: true)
                    .copyWith(fontFeatures: tabular),
              ),
              Text(
                subtitle,
                maxLines: density.isDesktop ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontFeatures: tabular,
                    ),
              ),
            ],
          ),
        ),
      ],
    );

    final progressBar = showProgress
        ? LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: accent.withValues(alpha: 0.18),
          )
        : null;

    return DashboardCard(
      semanticLabel: title,
      padding: density.isDesktop
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
          : const EdgeInsets.all(14),
      side: BorderSide(color: accent.withValues(alpha: 0.45), width: 1),
      child: density.isDesktop
          ? Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    Expanded(child: info),
                    ?actions,
                  ],
                ),
                ?progressBar,
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                info,
                ?progressBar,
                if (actions != null)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: actions,
                  ),
              ],
            ),
    );
  }
}
