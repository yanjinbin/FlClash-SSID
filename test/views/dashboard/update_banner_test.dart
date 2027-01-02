import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/widgets/update_banner.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  Future<ProviderContainer> pumpDashboard(
    WidgetTester tester, {
    Size size = const Size(1220, 900),
    SupportPlatform platform = SupportPlatform.MacOS,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles(const [])),
        runTimeProvider.overrideWithBuild((_, _) => 1000),
      ],
    );
    addTearDown(container.dispose);
    container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
    container.read(viewSizeProvider.notifier).value = size;
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(child: DashboardView(platform: platform)),
      ),
    );
    await tester.pump();
    return container;
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('renders available prompt and skips version on cancel', (
    tester,
  ) async {
    final container = await pumpDashboard(tester);
    container
        .read(updateDownloadStateProvider.notifier)
        .value = const UpdateAvailable(
      'ssid-0.9.5-2027010201',
      summary: 'Faster WireGuard & Hysteria 2 recovery',
    );
    await tester.pump();

    expect(find.byType(DashboardUpdateBanner), findsOneWidget);
    expect(find.textContaining('New version found'), findsOneWidget);
    expect(find.text('Faster WireGuard & Hysteria 2 recovery'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Update'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();

    expect(find.byType(DashboardUpdateBanner), findsNothing);
    expect(
      container.read(appSettingProvider).skippedUpdateVersion,
      'ssid-0.9.5-2027010201',
    );
    await teardown(tester);
  });

  testWidgets('renders download progress bar, ready restart, and installing', (
    tester,
  ) async {
    final container = await pumpDashboard(tester);
    final notifier = container.read(updateDownloadStateProvider.notifier);

    notifier.value = const UpdateDownloading(
      'v0.9.6',
      received: 25 * 1024 * 1024,
      total: 50 * 1024 * 1024,
    );
    await tester.pump();

    expect(find.byType(DashboardUpdateBanner), findsOneWidget);
    expect(find.textContaining('Downloading update v0.9.6'), findsOneWidget);
    expect(find.textContaining('50%'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.5, 0.001));
    expect(find.text('Cancel'), findsOneWidget);

    notifier.value = const UpdateDownloading(
      'v0.9.6',
      received: 50 * 1024 * 1024,
      total: 50 * 1024 * 1024,
      staging: true,
    );
    await tester.pump();
    expect(find.textContaining('Preparing update v0.9.6'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );

    notifier.value = const UpdateReady('v0.9.6', '/tmp/FlClash.app');
    await tester.pump();
    expect(find.textContaining('Update ready v0.9.6'), findsOneWidget);
    expect(find.text('Update & restart'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      1.0,
    );

    notifier.value = const UpdateInstalling('v0.9.6');
    await tester.pump();
    expect(
      find.textContaining('Updating and restarting... v0.9.6'),
      findsOneWidget,
    );
    expect(find.text('Update & restart'), findsNothing);
    expect(find.text('Cancel'), findsNothing);

    await teardown(tester);
  });

  testWidgets('Android ready banner shows Install update on mobile layout', (
    tester,
  ) async {
    final container = await pumpDashboard(
      tester,
      size: const Size(412, 900),
      platform: SupportPlatform.Android,
    );
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateReady('v0.9.6', '/tmp/app.apk');
    await tester.pump();

    expect(find.byType(DashboardUpdateBanner), findsOneWidget);
    expect(find.text('Install update'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await teardown(tester);
  });
}
