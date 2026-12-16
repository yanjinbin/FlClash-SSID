import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _secretLabel = 'External controller secret';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  Future<void> pumpGeneralView(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        patchClashConfigProvider.overrideWithBuild(
          (_, _) => const PatchClashConfig(
            externalController: ExternalControllerStatus.close,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(1000, 3000));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: GeneralView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapControllerSwitch(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListRow, 'External controller'),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('opening the controller does not create or show a secret', (
    tester,
  ) async {
    await pumpGeneralView(tester);
    expect(find.text(_secretLabel), findsNothing);

    await tapControllerSwitch(tester);

    final config = container.read(patchClashConfigProvider);
    expect(config.externalController, ExternalControllerStatus.open);
    expect(config.secret, isEmpty);
    expect(find.text(_secretLabel), findsNothing);
    expect(find.text('Zashboard'), findsOneWidget);
  });

  testWidgets('closing the controller hides Zashboard and keeps secret empty', (
    tester,
  ) async {
    await pumpGeneralView(tester);
    await tapControllerSwitch(tester);

    await tapControllerSwitch(tester);

    expect(
      container.read(patchClashConfigProvider).externalController,
      ExternalControllerStatus.close,
    );
    expect(container.read(patchClashConfigProvider).secret, isEmpty);
    expect(find.text(_secretLabel), findsNothing);
    expect(find.text('Zashboard'), findsNothing);
  });

  testWidgets('tapping Open Zashboard launches the passwordless panel URL', (
    tester,
  ) async {
    Uri? launched;
    final previous = launchZashboardUrl;
    launchZashboardUrl = (uri) async {
      launched = uri;
      return true;
    };
    addTearDown(() => launchZashboardUrl = previous);

    await pumpGeneralView(tester);
    await tapControllerSwitch(tester);

    expect(find.text('Zashboard'), findsOneWidget);
    await tester.tap(find.text('Zashboard'));
    await tester.pumpAndSettle();

    expect(
      launched,
      Uri.parse(
        'http://127.0.0.1:9090/ui/?host=127.0.0.1&hostname=127.0.0.1&port=9090',
      ),
    );
  });
}
