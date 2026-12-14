import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';

class ResetProxyGroupsCard extends ConsumerStatefulWidget {
  const ResetProxyGroupsCard({super.key});

  @override
  ConsumerState<ResetProxyGroupsCard> createState() =>
      _ResetProxyGroupsCardState();
}

class _ResetProxyGroupsCardState extends ConsumerState<ResetProxyGroupsCard> {
  var _isResetting = false;

  Future<void> _handleReset() async {
    if (_isResetting) {
      return;
    }
    setState(() => _isResetting = true);
    final appLocalizations = context.appLocalizations;
    var succeeded = false;
    try {
      succeeded = await ref
          .read(proxiesActionProvider.notifier)
          .resetProxyGroups();
    } catch (error) {
      commonPrint.log(
        'resetProxyGroups error: $error',
        logLevel: coreFailureLogLevel(error),
      );
    } finally {
      if (mounted) {
        setState(() => _isResetting = false);
      }
    }
    if (!mounted) {
      return;
    }
    dialogs.showBanner(
      succeeded
          ? appLocalizations.resetProxyGroupsSuccessTip
          : appLocalizations.resetProxyGroupsFailedTip,
      level: succeeded ? BannerLevel.success : BannerLevel.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    final density = DashboardDensityScope.of(context);
    final scale = DashboardDensityScope.scaleOf(context);
    final mobile = !density.isDesktop;
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final connected = ref.watch(coreStatusProvider) == CoreStatus.connected;
    final figure = mobile
        ? (style: AppTextStyle.title1, top: 12.0)
        : density.isCompact
        ? (style: AppTextStyle.title2, top: 8.0)
        : (style: AppTextStyle.title2, top: 10.0);
    final style = DashboardText.figure(
      context,
      figure.style,
    ).copyWith(letterSpacing: 0);
    final ctaText = !connected
        ? appLocalizations.memoryCoreNotRunning
        : _isResetting
        ? appLocalizations.resettingProxyGroups
        : appLocalizations.resetProxyGroupsAction;
    final ctaColor = connected && !_isResetting
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;

    return DashboardCard(
      semanticLabel: appLocalizations.resetProxyGroups,
      onTap: connected && !_isResetting ? _handleReset : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: mobile ? MainAxisSize.min : MainAxisSize.max,
        children: [
          DashboardCardHeader(
            glyph: AppGlyphs.reset,
            title: appLocalizations.resetProxyGroups,
          ),
          SizedBox(height: figure.top),
          SizedBox(
            height: figure.style.leading * scale,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashboardFitText(
                ctaText,
                style: style.copyWith(color: ctaColor),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            appLocalizations.resetProxyGroupsDesc,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
