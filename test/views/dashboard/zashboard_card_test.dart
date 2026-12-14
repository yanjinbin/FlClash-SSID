import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/widgets/zashboard.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

void main() {
  Future<ProviderContainer> pumpCard(
    WidgetTester tester,
    PatchClashConfig config,
  ) async {
    final container = ProviderContainer(
      overrides: [patchClashConfigProvider.overrideWithBuild((_, _) => config)],
    );
    addTearDown(container.dispose);
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: Center(child: ZashboardCard())),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('tapping ZashboardCard launches the authenticated panel URL', (
    tester,
  ) async {
    Uri? launched;
    final previous = launchZashboardUrl;
    launchZashboardUrl = (uri) async {
      launched = uri;
      return true;
    };
    addTearDown(() => launchZashboardUrl = previous);

    await pumpCard(
      tester,
      const PatchClashConfig(
        externalController: ExternalControllerStatus.open,
        secret: 'panel-secret',
      ),
    );

    expect(find.text('Open Zashboard'), findsOneWidget);
    expect(find.text('Enabled'), findsOneWidget);
    expect(
      find.text(
        'Open the local web console in browser to manage nodes, connections, and logs',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('127.0.0.1'), findsNothing);

    await tester.tap(find.byType(ZashboardCard));
    await tester.pump();

    expect(
      launched,
      Uri.parse(
        'http://127.0.0.1:9090/ui/?host=127.0.0.1&hostname=127.0.0.1&port=9090&secret=panel-secret',
      ),
    );
  });

  testWidgets(
    'tapping a closed ZashboardCard enables the controller and opens it',
    (tester) async {
      Uri? launched;
      final previous = launchZashboardUrl;
      launchZashboardUrl = (uri) async {
        launched = uri;
        return true;
      };
      addTearDown(() => launchZashboardUrl = previous);

      final container = await pumpCard(
        tester,
        const PatchClashConfig(
          externalController: ExternalControllerStatus.close,
        ),
      );

      expect(find.text('Disabled'), findsOneWidget);
      await tester.tap(find.byType(ZashboardCard));
      await tester.pump();

      final config = container.read(patchClashConfigProvider);
      expect(config.externalController, ExternalControllerStatus.open);
      expect(config.secret, hasLength(32));
      expect(
        launched,
        Uri.parse(
          'http://127.0.0.1:9090/ui/?host=127.0.0.1&hostname=127.0.0.1&port=9090&secret=${config.secret}',
        ),
      );
    },
  );
}
