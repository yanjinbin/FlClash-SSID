import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/widgets/reset_proxy_groups.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

Group _group(
  String name, {
  GroupType type = GroupType.Selector,
  String now = 'Node-B',
  List<Proxy> all = const [
    Proxy(name: 'Node-A', type: 'ss'),
    Proxy(name: 'Node-B', type: 'ss'),
  ],
}) => Group(type: type, name: name, now: now, all: all);

void main() {
  late _MockCoreHandlerInterface core;

  setUpAll(() {
    registerFallbackValue(
      const ChangeProxyParams(groupName: 'Proxy', proxyName: ''),
    );
  });

  setUp(() {
    core = _MockCoreHandlerInterface();
  });

  Future<ProviderContainer> pumpCard(
    WidgetTester tester, {
    required CoreStatus status,
    List<Group> groups = const [],
    Profile? profile,
  }) async {
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        coreStatusProvider.overrideWithBuild((_, _) => status),
        profilesProvider.overrideWith(() => TestProfiles([?profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile?.id),
      ],
    );
    addTearDown(container.dispose);
    container.read(groupsProvider.notifier).value = groups;
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: Center(child: ResetProxyGroupsCard())),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('stays disabled when Core is not connected', (tester) async {
    await pumpCard(tester, status: CoreStatus.disconnected);

    expect(find.text('Reset Proxy Groups'), findsOneWidget);
    expect(find.text('Core is not running'), findsOneWidget);
    expect(
      find.text('Reset all proxy groups to their 1st node'),
      findsOneWidget,
    );

    await tester.tap(find.byType(ResetProxyGroupsCard));
    await tester.pump();

    verifyNever(() => core.changeProxy(any()));
  });

  testWidgets(
    'tapping resets selectable groups to default, clears selectedMap, and refreshes groups',
    (tester) async {
      const profile = Profile(
        id: 1,
        autoUpdateDuration: Duration.zero,
        selectedMap: {'Proxy': 'Node-B', 'Auto': 'Node-B', 'Stale': 'X'},
      );
      when(
        () => core.changeProxy(any()),
      ).thenAnswer((_) async => const ChangeProxyResult(changed: true));
      when(() => core.closeConnections()).thenAnswer((_) async {});
      when(() => core.getProxies()).thenAnswer(
        (_) async => const ProxiesData(
          all: ['Proxy', 'Auto', 'LB'],
          proxies: {
            'Proxy': {
              'name': 'Proxy',
              'type': 'Selector',
              'now': 'Node-A',
              'all': ['Node-A', 'Node-B'],
            },
            'Auto': {
              'name': 'Auto',
              'type': 'URLTest',
              'now': 'Node-A',
              'all': ['Node-A', 'Node-B'],
            },
            'LB': {
              'name': 'LB',
              'type': 'LoadBalance',
              'now': 'Node-A',
              'all': ['Node-A', 'Node-B'],
            },
            'Node-A': {'name': 'Node-A', 'type': 'ss'},
            'Node-B': {'name': 'Node-B', 'type': 'ss'},
          },
        ),
      );

      final container = await pumpCard(
        tester,
        status: CoreStatus.connected,
        profile: profile,
        groups: [
          _group('Proxy'),
          _group('Auto', type: GroupType.URLTest),
          _group('LB', type: GroupType.LoadBalance),
        ],
      );

      expect(find.text('🔄 Reset Now'), findsOneWidget);

      await tester.tap(find.byType(ResetProxyGroupsCard));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      verify(
        () => core.changeProxy(
          const ChangeProxyParams(groupName: 'Proxy', proxyName: ''),
        ),
      ).called(1);
      verify(
        () => core.changeProxy(
          const ChangeProxyParams(groupName: 'Auto', proxyName: ''),
        ),
      ).called(1);
      verifyNever(
        () => core.changeProxy(
          const ChangeProxyParams(groupName: 'LB', proxyName: ''),
        ),
      );
      verify(() => core.closeConnections()).called(1);
      expect(container.read(currentProfileProvider)?.selectedMap, isEmpty);
      expect(container.read(groupsProvider).getGroup('Proxy')?.now, 'Node-A');
    },
  );

  testWidgets('recovers cleanly when a group reset fails', (tester) async {
    final completer = Completer<ChangeProxyResult>();
    const profile = Profile(
      id: 1,
      autoUpdateDuration: Duration.zero,
      selectedMap: {'Proxy': 'Node-B', 'Fallback': 'Node-B'},
    );
    when(
      () => core.changeProxy(
        const ChangeProxyParams(groupName: 'Proxy', proxyName: ''),
      ),
    ).thenAnswer((_) => completer.future);
    when(
      () => core.changeProxy(
        const ChangeProxyParams(groupName: 'Fallback', proxyName: ''),
      ),
    ).thenAnswer((_) async => const ChangeProxyResult(changed: true));
    when(() => core.closeConnections()).thenAnswer((_) async {});
    when(() => core.getProxies()).thenAnswer(
      (_) async => const ProxiesData(
        all: ['Proxy'],
        proxies: {
          'Proxy': {
            'name': 'Proxy',
            'type': 'Selector',
            'now': 'Node-B',
            'all': ['Node-A', 'Node-B'],
          },
          'Node-A': {'name': 'Node-A', 'type': 'ss'},
          'Node-B': {'name': 'Node-B', 'type': 'ss'},
        },
      ),
    );

    final container = await pumpCard(
      tester,
      status: CoreStatus.connected,
      profile: profile,
      groups: [
        _group('Proxy'),
        _group('Fallback', type: GroupType.Fallback),
      ],
    );

    await tester.tap(find.byType(ResetProxyGroupsCard));
    await tester.pump();

    expect(find.text('Resetting...'), findsOneWidget);

    completer.complete(const ChangeProxyResult(message: 'group error'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();

    expect(find.text('🔄 Reset Now'), findsOneWidget);
    expect(container.read(currentProfileProvider)?.selectedMap, const {
      'Proxy': 'Node-B',
    });
  });
}
