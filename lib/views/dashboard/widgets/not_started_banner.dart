import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import 'card.dart';

double dashboardNotStartedBannerHeight(DashboardDensity density, double scale) {
  return (density.isCompact ? 64 : 72) * scale;
}

class DashboardNotStartedBanner extends ConsumerWidget {
  const DashboardNotStartedBanner({super.key, required this.onIgnore});

  final VoidCallback onIgnore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = DashboardDensityScope.of(context);
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final accent = colorScheme.warning;

    final info = Row(
      spacing: 12,
      children: [
        GlyphIcon(AppGlyphs.warning, size: 22, color: accent),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                appLocalizations.dashboardNotStartedTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.subheadline.of(context, emphasized: true),
              ),
              Text(
                appLocalizations.dashboardNotStartedDesc,
                maxLines: density.isDesktop ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        TextButton(onPressed: onIgnore, child: Text(appLocalizations.ignore)),
        FilledButton(
          onPressed: () {
            ref.read(commonActionProvider.notifier).toggleRunning();
          },
          child: Text(appLocalizations.start),
        ),
      ],
    );

    return DashboardCard(
      semanticLabel: appLocalizations.dashboardNotStartedTitle,
      padding: density.isDesktop
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
          : const EdgeInsets.all(14),
      side: BorderSide(color: accent.withValues(alpha: 0.45), width: 1),
      child: density.isDesktop
          ? Row(
              spacing: 12,
              children: [
                Expanded(child: info),
                actions,
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                info,
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: actions,
                ),
              ],
            ),
    );
  }
}
