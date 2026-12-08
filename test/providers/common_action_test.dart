import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

class MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

const runningVersion = '0.8.96';

class _CurrentReleaseAdapter implements HttpClientAdapter {
  _CurrentReleaseAdapter(this.onFetch);

  final bool Function() onFetch;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!onFetch()) {
      throw StateError('offline');
    }
    return ResponseBody.fromString(
      '[{"tag_name":"v$runningVersion","draft":false,"assets":[]}]',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockCoreHandlerInterface core;

  setUpAll(() {
    core = MockCoreHandlerInterface();
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: runningVersion,
      buildNumber: '1',
    );
  });

  setUp(() => reset(core));

  ProviderContainer buildContainer() {
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('CommonAction.updateMode', () {
    test('advances through every mode and wraps back to the first', () {
      final container = buildContainer();
      final action = container.read(commonActionProvider.notifier);
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.values.first));

      final seen = <Mode>[container.read(patchClashConfigProvider).mode];
      for (var i = 0; i < Mode.values.length; i++) {
        action.updateMode();
        seen.add(container.read(patchClashConfigProvider).mode);
      }

      expect(seen.sublist(0, Mode.values.length), Mode.values);
      expect(seen.last, Mode.values.first, reason: 'wraps after the last mode');
    });
  });

  group('CommonAction.updateSpeedStatistics', () {
    test('toggles the tray title flag both ways', () {
      final container = buildContainer();
      final action = container.read(commonActionProvider.notifier);
      final initial = container.read(appSettingProvider).showTrayTitle;

      action.updateSpeedStatistics();
      expect(container.read(appSettingProvider).showTrayTitle, !initial);

      action.updateSpeedStatistics();
      expect(container.read(appSettingProvider).showTrayTitle, initial);
    });
  });

  group('CommonAction.updateTraffic', () {
    test('records the sampled traffic and the running total', () async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(onlyStatisticsProxy: true));
      when(
        () => core.getTraffic(true),
      ).thenAnswer((_) async => const Traffic(up: 10, down: 20));
      when(
        () => core.getTotalTraffic(true),
      ).thenAnswer((_) async => const Traffic(up: 100, down: 200));

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(trafficsProvider).list.last.up, 10);
      expect(container.read(trafficsProvider).list.last.down, 20);
      expect(
        container.read(totalTrafficProvider),
        const Traffic(up: 100, down: 200),
      );
      verify(() => core.getTraffic(true)).called(1);
      verify(() => core.getTotalTraffic(true)).called(1);
    });

    test('swallows a core failure and leaves the total untouched', () async {
      final container = buildContainer();
      final before = container.read(totalTrafficProvider);
      when(() => core.getTraffic(any())).thenThrow(StateError('core down'));

      await expectLater(
        container.read(commonActionProvider.notifier).updateTraffic(),
        completes,
      );
      expect(container.read(totalTrafficProvider), before);
    });

    test('does not record a total when only the total call fails', () async {
      final container = buildContainer();
      final before = container.read(totalTrafficProvider);
      when(
        () => core.getTraffic(any()),
      ).thenAnswer((_) async => const Traffic(up: 1, down: 2));
      when(() => core.getTotalTraffic(any())).thenThrow(StateError('boom'));

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(trafficsProvider).list.last.up, 1);
      expect(container.read(totalTrafficProvider), before);
    });

    test(
      'drops concurrent in-flight updates while one is in progress',
      () async {
        final container = buildContainer();
        final completer = Completer<Traffic>();
        when(() => core.getTraffic(any())).thenAnswer((_) => completer.future);
        when(
          () => core.getTotalTraffic(any()),
        ).thenAnswer((_) => completer.future);

        final first = container
            .read(commonActionProvider.notifier)
            .updateTraffic();
        final second = container
            .read(commonActionProvider.notifier)
            .updateTraffic();

        await expectLater(second, completes);
        completer.complete(const Traffic(up: 5, down: 10));
        await first;

        verify(() => core.getTraffic(any())).called(1);
        verify(() => core.getTotalTraffic(any())).called(1);
      },
    );
  });

  group('CommonAction.autoCheckUpdate', () {
    test('returns without a network call when the setting is off', () async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoCheckUpdate: false));

      await expectLater(
        container.read(commonActionProvider.notifier).autoCheckUpdate(),
        completion(isFalse),
      );
    });

    test(
      'returns without a network call when update checks are disabled',
      () async {
        final container = buildContainer();
        container
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(disableUpdateCheck: true));

        await expectLater(
          container.read(commonActionProvider.notifier).autoCheckUpdate(),
          completion(isFalse),
        );
      },
    );

    group('with an interval', () {
      late int fetches;
      late bool online;

      setUp(() {
        fetches = 0;
        online = true;
        final adapter = request.dio.httpClientAdapter;
        addTearDown(() => request.dio.httpClientAdapter = adapter);
        request.dio.httpClientAdapter = _CurrentReleaseAdapter(() {
          fetches++;
          return online;
        });
      });

      Future<ProviderContainer> check({
        Duration? since,
        int interval = defaultUpdateCheckInterval,
      }) async {
        final container = buildContainer();
        container.listen(appSettingProvider, (_, _) {});
        container
            .read(appSettingProvider.notifier)
            .update(
              (state) => state.copyWith(
                updateCheckInterval: interval,
                lastUpdateCheck: since == null
                    ? null
                    : DateTime.now().subtract(since),
              ),
            );
        await container.read(commonActionProvider.notifier).autoCheckUpdate();
        return container;
      }

      test('asks once and then waits for a day by default', () async {
        final container = await check();
        expect(fetches, 1);
        expect(container.read(appSettingProvider).lastUpdateCheck, isNotNull);

        await container.read(commonActionProvider.notifier).autoCheckUpdate();
        expect(fetches, 1);
      });

      test('asks again only once the chosen days have passed', () async {
        await check(since: const Duration(hours: 23));
        await check(since: const Duration(days: 6), interval: 7);
        expect(fetches, 0);

        await check(since: const Duration(hours: 25));
        await check(since: const Duration(days: 8), interval: 7);
        expect(fetches, 2);
      });

      test('asks when the clock moved back past the last check', () async {
        await check(since: const Duration(days: -3));
        expect(fetches, 1);
      });

      test('a failed check does not count', () async {
        online = false;
        final container = await check();
        expect(fetches, greaterThan(0));
        expect(container.read(appSettingProvider).lastUpdateCheck, isNull);
      });

      test('a check under way is not started twice', () async {
        final container = buildContainer();
        container.listen(appSettingProvider, (_, _) {});
        final action = container.read(commonActionProvider.notifier);
        await Future.wait([action.autoCheckUpdate(), action.autoCheckUpdate()]);
        expect(fetches, 1);
      });
    });
  });
}
