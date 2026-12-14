import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';
import 'intranet_ip.dart';

class ZashboardCard extends ConsumerWidget {
  const ZashboardCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = DashboardDensityScope.of(context);
    final scale = DashboardDensityScope.scaleOf(context);
    final mobile = !density.isDesktop;
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final controller = ref.watch(
      patchClashConfigProvider.select(
        (state) => (
          externalController: state.externalController,
          secret: state.secret,
        ),
      ),
    );
    final uri = buildZashboardUri(
      externalController: controller.externalController,
      secret: controller.secret,
    );
    final figure = mobile
        ? (style: AppTextStyle.title1, top: 12.0)
        : density.isCompact
        ? (style: AppTextStyle.title2, top: 8.0)
        : (style: AppTextStyle.title2, top: 10.0);
    final style = DashboardText.figure(
      context,
      figure.style,
    ).copyWith(letterSpacing: 0);
    void handleTap() {
      if (uri != null) {
        unawaited(launchZashboardUrl(uri));
        return;
      }
      ref
          .read(patchClashConfigProvider.notifier)
          .update(
            (state) => state
                .copyWith(externalController: ExternalControllerStatus.open)
                .ensureControllerSecret(),
          );
      final updated = ref.read(patchClashConfigProvider);
      final nextUri = buildZashboardUri(
        externalController: updated.externalController,
        secret: updated.secret,
      );
      if (nextUri != null) {
        unawaited(launchZashboardUrl(nextUri));
      }
    }

    return DashboardCard(
      semanticLabel: appLocalizations.openZashboard,
      onTap: handleTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: mobile ? MainAxisSize.min : MainAxisSize.max,
        children: [
          DashboardCardHeader(
            glyph: AppGlyphs.openExternal,
            title: appLocalizations.openZashboard,
            trailing: [
              Transform.translate(
                offset: const Offset(8, 0),
                child: DashboardIconButton(
                  glyph: AppGlyphs.copy,
                  tooltip: appLocalizations.copy,
                  onPressed: uri == null
                      ? null
                      : () => copyToClipboard(context, uri.toString()),
                ),
              ),
            ],
          ),
          SizedBox(height: figure.top),
          SizedBox(
            height: figure.style.leading * scale,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: uri == null
                  ? DashboardFitText(
                      appLocalizations.enableZashboardPanel,
                      style: style.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    )
                  : DashboardFitText(
                      appLocalizations.openZashboardPanel,
                      style: style.copyWith(color: colorScheme.primary),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            appLocalizations.zashboardDesc,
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
