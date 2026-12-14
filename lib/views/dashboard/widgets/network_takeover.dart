import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/shapes/shapes.dart';

import 'card.dart';

typedef _RowMetrics = ({
  EdgeInsets padding,
  double titleStart,
  double radius,
  double icon,
  bool subtitle,
});

const _RowMetrics _cardRowMetrics = (
  padding: EdgeInsets.fromLTRB(10, 10, 12, 10),
  titleStart: 14,
  radius: 20,
  icon: 38,
  subtitle: true,
);

/// A tile's icon and switch sit as far in from its ends as from its edges, so
/// a full pill keeps both concentric with its corners. Without the icon, the
/// title lines up with the content of the cards above and below.
_RowMetrics _tileMetricsOf(DashboardDensity density) => density.isCompact
    ? (
        padding: const EdgeInsets.fromLTRB(10, 0, 12, 0),
        titleStart: dashboardCardPadding(density).left,
        radius: dashboardCardRadius(density),
        icon: 36,
        subtitle: false,
      )
    : (
        padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
        titleStart: dashboardCardPadding(density).left,
        radius: dashboardCardRadius(density),
        icon: 40,
        subtitle: true,
      );

enum TakeoverSwitch { systemProxy, tun, allowLan }

class _TakeoverRow extends ConsumerWidget {
  const _TakeoverRow({
    required this.kind,
    required this.metrics,
    required this.showIcon,
    this.color,
  });

  final TakeoverSwitch kind;
  final _RowMetrics metrics;
  final bool showIcon;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final title = _titleOf(context, kind);
    final config = patchClashConfigProvider;
    final value = switch (kind) {
      TakeoverSwitch.systemProxy => ref.watch(
        networkSettingProvider.select((state) => state.systemProxy),
      ),
      TakeoverSwitch.tun => ref.watch(
        config.select((state) => state.tun.enable),
      ),
      TakeoverSwitch.allowLan => ref.watch(
        config.select((state) => state.allowLan),
      ),
    };
    final on = kind == TakeoverSwitch.tun
        ? appLocalizations.enabled
        : appLocalizations.portValue(
            ref.watch(config.select((state) => state.mixedPort)),
          );
    void change(bool value) => switch (kind) {
      TakeoverSwitch.systemProxy =>
        ref
            .read(networkSettingProvider.notifier)
            .update((state) => state.copyWith(systemProxy: value)),
      TakeoverSwitch.tun =>
        ref
            .read(config.notifier)
            .update((state) => state.copyWith.tun(enable: value)),
      TakeoverSwitch.allowLan =>
        ref
            .read(config.notifier)
            .update((state) => state.copyWith(allowLan: value)),
    };
    return DashboardSwitchRow(
      glyph: switch (kind) {
        TakeoverSwitch.systemProxy => AppGlyphs.shuffle,
        TakeoverSwitch.tun => AppGlyphs.vpn,
        TakeoverSwitch.allowLan => AppGlyphs.devices,
      },
      title: title,
      subtitle: metrics.subtitle
          ? value
                ? on
                : appLocalizations.disabled
          : null,
      value: value,
      iconSize: metrics.icon,
      padding: showIcon
          ? metrics.padding
          : metrics.padding.copyWith(left: metrics.titleStart),
      radius: metrics.radius,
      color: color,
      showIcon: showIcon,
      onTap: () => change(!value),
      onChanged: change,
    );
  }
}

String _titleOf(BuildContext context, TakeoverSwitch kind) => switch (kind) {
  TakeoverSwitch.systemProxy => context.appLocalizations.systemProxy,
  TakeoverSwitch.tun => context.appLocalizations.tun,
  TakeoverSwitch.allowLan => context.appLocalizations.allowLan,
};

/// One switch as a card of its own, in the narrow window's card list.
class _TakeoverCard extends StatelessWidget {
  const _TakeoverCard(this.kind);

  final TakeoverSwitch kind;

  @override
  Widget build(BuildContext context) {
    const metrics = _cardRowMetrics;
    return DashboardCard(
      semanticLabel: _titleOf(context, kind),
      child: Center(
        child: LayoutBuilder(
          builder: (context, constraints) => _TakeoverRow(
            kind: kind,
            metrics: metrics,
            showIcon: DashboardSwitchRow.iconFits(
              context,
              width: constraints.maxWidth,
              iconSize: metrics.icon,
              padding: metrics.padding,
              titles: [
                for (final kind in TakeoverSwitch.values)
                  _titleOf(context, kind),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SystemProxyCard extends StatelessWidget {
  const SystemProxyCard({super.key});

  @override
  Widget build(BuildContext context) =>
      const _TakeoverCard(TakeoverSwitch.systemProxy);
}

class TunCard extends StatelessWidget {
  const TunCard({super.key});

  @override
  Widget build(BuildContext context) => const _TakeoverCard(TakeoverSwitch.tun);
}

class AllowLanCard extends StatelessWidget {
  const AllowLanCard({super.key});

  @override
  Widget build(BuildContext context) =>
      const _TakeoverCard(TakeoverSwitch.allowLan);
}

/// One switch as a card of its own, in the desktop's control row.
class NetworkTakeoverTile extends StatelessWidget {
  const NetworkTakeoverTile(this.kind, {super.key});

  final TakeoverSwitch kind;

  @override
  Widget build(BuildContext context) {
    final metrics = _tileMetricsOf(DashboardDensityScope.of(context));
    return DashboardCard(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, constraints) => _TakeoverRow(
          kind: kind,
          metrics: metrics,
          color: Colors.transparent,
          showIcon: DashboardSwitchRow.iconFits(
            context,
            width: constraints.maxWidth,
            iconSize: metrics.icon,
            padding: metrics.padding,
            titles: [
              for (final kind in TakeoverSwitch.values) _titleOf(context, kind),
            ],
          ),
        ),
      ),
    );
  }
}

void _setVpn(WidgetRef ref, bool value) => ref
    .read(vpnSettingProvider.notifier)
    .update((state) => state.copyWith(enable: value));

/// The VPN switch in the grid's control row, in place of the takeover tiles.
class VpnTile extends ConsumerWidget {
  const VpnTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final metrics = _tileMetricsOf(DashboardDensityScope.of(context));
    final enabled = ref.watch(
      vpnSettingProvider.select((state) => state.enable),
    );
    return DashboardCard(
      padding: EdgeInsets.zero,
      child: DashboardSwitchRow(
        glyph: AppGlyphs.vpn,
        title: 'VPN',
        subtitle: metrics.subtitle
            ? enabled
                  ? appLocalizations.enabled
                  : appLocalizations.disabled
            : null,
        value: enabled,
        iconSize: metrics.icon,
        padding: metrics.padding,
        radius: metrics.radius,
        color: Colors.transparent,
        onTap: () => _setVpn(ref, !enabled),
        onChanged: (value) => _setVpn(ref, value),
      ),
    );
  }
}

class VpnCard extends ConsumerWidget {
  const VpnCard({super.key});

  static const _iconSize = 48.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final colors = DashboardColors.of(context);
    final enabled = ref.watch(
      vpnSettingProvider.select((state) => state.enable),
    );
    void change(bool value) => _setVpn(ref, value);
    return DashboardCard(
      semanticLabel: 'VPN',
      padding: dashboardCardPadding(
        DashboardDensityScope.of(context),
      ).copyWith(top: 16, bottom: 16),
      onTap: () => change(!enabled),
      child: Row(
        spacing: 14,
        children: [
          ShapeBadge(
            shape: enabled
                ? MaterialShapes.cookie6Sided
                : MaterialShapes.circle,
            color: enabled ? colorScheme.primary : colors.tone,
            size: _iconSize,
            child: GlyphIcon(
              AppGlyphs.vpn,
              size: 22,
              color: enabled
                  ? colorScheme.onPrimary
                  : colorScheme.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'VPN',
                  style: AppTextStyle.callout.of(context, emphasized: true),
                ),
                Text(
                  enabled
                      ? appLocalizations.enabled
                      : appLocalizations.disabled,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          DashboardSwitch(
            value: enabled,
            semanticLabel: 'VPN',
            onChanged: change,
          ),
        ],
      ),
    );
  }
}
