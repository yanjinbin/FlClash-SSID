import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/widgets/not_started_banner.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  test('userFacingErrorMessage translates config is not applied', () {
    const error = CoreMethodException(
      code: 'core_error',
      message: 'config is not applied',
    );

    final zh = lookupAppLocalizations(const Locale('zh'));
    final en = lookupAppLocalizations(const Locale('en'));

    expect(userFacingErrorMessage(error, zh), zh.configNotAppliedTip);
    expect(userFacingErrorMessage(error, zh), contains('尚未启动'));
    expect(userFacingErrorMessage(error, en), en.configNotAppliedTip);
  });

  Future<ProviderContainer> pumpDashboard(
    WidgetTester tester, {
    required List<Profile> profiles,
    int? runTime,
  }) async {
    const size = Size(412, 900);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        currentProfileIdProvider.overrideWithBuild(
          (_, _) => profiles.isEmpty ? null : profiles.first.id,
        ),
        runTimeProvider.overrideWithBuild((_, _) => runTime),
      ],
    );
    addTearDown(container.dispose);
    container.read(viewSizeProvider.notifier).value = size;
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          child: DashboardView(platform: SupportPlatform.Android),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets(
    'shows not-started banner when stopped with a profile and lets user ignore it',
    (tester) async {
      const profile = Profile(id: 1, autoUpdateDuration: Duration.zero);
      await pumpDashboard(tester, profiles: const [profile], runTime: null);

      expect(find.byType(DashboardNotStartedBanner), findsOneWidget);
      expect(find.text('Service not started'), findsOneWidget);
      expect(find.text('Ignore'), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);

      await tester.tap(find.text('Ignore'));
      await tester.pump();

      expect(find.byType(DashboardNotStartedBanner), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'hides not-started banner when already running or without profiles',
    (tester) async {
      const profile = Profile(id: 1, autoUpdateDuration: Duration.zero);
      await pumpDashboard(tester, profiles: const [profile], runTime: 1000);
      expect(find.byType(DashboardNotStartedBanner), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));

      await pumpDashboard(tester, profiles: const [], runTime: null);
      expect(find.byType(DashboardNotStartedBanner), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
  );
}
