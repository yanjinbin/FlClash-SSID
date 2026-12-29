import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:yaml/yaml.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _RecordingSetupAction extends SetupAction {
  final applySilenceCalls = <bool>[];

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applySilenceCalls.add(silence);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late _MockCoreHandlerInterface core;
  late ProviderContainer container;

  setUpAll(() async {
    loadAppLocalizations(const Locale('en'));
    home = Directory.systemTemp.createTempSync('flclash-profiles-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() {
    core = _MockCoreHandlerInterface();
    when(() => core.validateConfig(any())).thenAnswer((_) async => null);
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
  });

  void decodesTo(String link, List<Map<String, dynamic>> proxies) {
    when(
      () => core.decodeShareLinks([link]),
    ).thenAnswer((_) async => [proxies]);
  }

  Future<void> pumpHost(WidgetTester tester) async {
    const size = Size(1200, 1000);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: SizedBox()),
      ),
    );
  }

  Future<List<Map>> savedProxies(Profile profile) async {
    final config = loadYaml(await (await profile.file).readAsString()) as Map;
    return [for (final proxy in config['proxies'] as List) proxy as Map];
  }

  group('addProfileFromLink with a share link', () {
    test('saves a file profile named after the proxy it holds', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(profile.url, isEmpty);
      expect(profile.label, 'HK');
      expect(await savedProxies(profile), [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      verify(() => core.validateConfig(any())).called(1);
    });

    test('names an unnamed proxy after its server', () async {
      const link = 'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388';
      decodesTo(link, [
        {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link, label: 'Mine');

      final profile = container.read(profilesProvider).single;
      expect(profile.label, 'Mine');
      expect((await savedProxies(profile)).single['name'], 'ss.example.com');
    });

    test('moves a proxy off a name mihomo reserves', () async {
      const link = 'trojan://pass@t.example.com:443#DIRECT';
      decodesTo(link, [
        {'name': 'DIRECT', 'type': 'trojan', 'server': 't.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect((await savedProxies(profile)).single['name'], 'DIRECT-01');
    });

    testWidgets('reports a link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      const link = 'vmess://not-base64';
      decodesTo(link, const []);
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text(currentAppLocalizations.shareLinksInvalid), findsOne);
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('addProfilesFromLinks with share links', () {
    const links = [
      'vless://id@hk.example.com:443#HK',
      'trojan://pass@hk2.example.com:443#HK',
      'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388',
    ];

    test('makes one profile of all their proxies', () async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          [
            {'name': 'HK', 'type': 'trojan', 'server': 'hk2.example.com'},
          ],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(links);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(
        profile.label,
        currentAppLocalizations.proxiesProfileLabel('HK', 3),
      );
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['HK', 'HK-01', 'ss.example.com'],
      );
      verify(() => core.decodeShareLinks(links)).called(1);
    });

    testWidgets('names the link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          const [],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(links);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      final l10n = currentAppLocalizations;
      expect(
        find.text(
          l10n.failedItem(links.first, l10n.shareLinkUnreadable(links[1])),
        ),
        findsOne,
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('addProfileFromLink selection and URL reuse', () {
    late HttpServer server;
    late Map<
      String,
      ({int statusCode, String body, Map<String, String> headers})
    >
    responses;

    setUpAll(() async {
      globalState.packageInfo = PackageInfo(
        appName: 'FlClash',
        packageName: 'com.follow.clash',
        version: '1.0.0',
        buildNumber: '1',
      );
      responses = {};
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final reply = responses[req.uri.path];
        if (reply == null) {
          req.response.statusCode = HttpStatus.notFound;
        } else {
          req.response.statusCode = reply.statusCode;
          reply.headers.forEach(req.response.headers.set);
          req.response.write(reply.body);
        }
        await req.response.close();
      });
    });

    tearDownAll(() => server.close(force: true));

    setUp(() {
      responses = {};
      final bindingOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = bindingOverrides);
    });

    String urlFor(String path) =>
        'http://${server.address.address}:${server.port}$path';

    ProviderContainer makeContainer({
      required List<Profile> profiles,
      required int? currentProfileId,
      _RecordingSetupAction? setupAction,
    }) {
      final scoped = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles(profiles)),
          currentProfileIdProvider.overrideWithBuild(
            (_, _) => currentProfileId,
          ),
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          if (setupAction != null)
            setupActionProvider.overrideWith(() => setupAction),
        ],
      );
      addTearDown(scoped.dispose);
      globalState.container = scoped;
      scoped.listen(currentProfileIdProvider, (_, _) {});
      return scoped;
    }

    test('selects a newly added subscription over the previous one', () async {
      final oldProfile = Profile.normal(label: 'Old', url: urlFor('/old.yaml'));
      final newUrl = urlFor('/new.yaml');
      responses['/new.yaml'] = (
        statusCode: HttpStatus.ok,
        body: 'proxies: []\n',
        headers: const {'content-disposition': 'attachment; filename="Fresh"'},
      );
      final scoped = makeContainer(
        profiles: [oldProfile],
        currentProfileId: oldProfile.id,
      );

      await scoped
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(newUrl);

      final profiles = scoped.read(profilesProvider);
      expect(profiles, hasLength(2));
      final added = profiles.firstWhere((item) => item.url == newUrl);
      expect(added.label, 'Fresh');
      expect(scoped.read(currentProfileIdProvider), added.id);
    });

    test(
      'updates an existing profile with the same URL in place and selects it',
      () async {
        final oldProfile = Profile.normal(
          label: 'Old',
          url: urlFor('/old.yaml'),
        );
        final subUrl = urlFor('/sub.yaml');
        final existing = Profile.normal(
          label: 'Sub',
          url: subUrl,
        ).copyWith(selectedMap: const {'Proxy': 'JP'});
        responses['/sub.yaml'] = (
          statusCode: HttpStatus.ok,
          body: 'proxies:\n  - name: JP\n',
          headers: const {
            'subscription-userinfo': 'upload=1; download=2; total=100',
          },
        );
        final scoped = makeContainer(
          profiles: [oldProfile, existing],
          currentProfileId: oldProfile.id,
        );

        await scoped
            .read(profilesActionProvider.notifier)
            .addProfileFromLink(subUrl);

        final profiles = scoped.read(profilesProvider);
        expect(profiles, hasLength(2));
        final updated = profiles.getProfile(existing.id)!;
        expect(updated.label, 'Sub');
        expect(updated.selectedMap, {'Proxy': 'JP'});
        expect(updated.subscriptionInfo?.total, 100);
        expect(
          await (await updated.file).readAsString(),
          'proxies:\n  - name: JP\n',
        );
        expect(scoped.read(currentProfileIdProvider), existing.id);
      },
    );

    test(
      're-applies the profile when updating the already selected URL',
      () async {
        final subUrl = urlFor('/active.yaml');
        final active = Profile.normal(label: 'Active', url: subUrl);
        responses['/active.yaml'] = (
          statusCode: HttpStatus.ok,
          body: 'proxies:\n  - name: SG\n',
          headers: const {},
        );
        final setupAction = _RecordingSetupAction();
        final scoped = makeContainer(
          profiles: [active],
          currentProfileId: active.id,
          setupAction: setupAction,
        );

        await scoped
            .read(profilesActionProvider.notifier)
            .addProfileFromLink(subUrl);

        expect(scoped.read(profilesProvider), hasLength(1));
        expect(scoped.read(currentProfileIdProvider), active.id);
        expect(setupAction.applySilenceCalls, [true]);
        expect(
          await (await active.file).readAsString(),
          'proxies:\n  - name: SG\n',
        );
      },
    );

    test('selects a newly added share link over the previous one', () async {
      final oldProfile = Profile.normal(label: 'Old', url: urlFor('/old.yaml'));
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      final scoped = makeContainer(
        profiles: [oldProfile],
        currentProfileId: oldProfile.id,
      );

      await scoped
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profiles = scoped.read(profilesProvider);
      expect(profiles, hasLength(2));
      final added = profiles.firstWhere((item) => item.id != oldProfile.id);
      expect(scoped.read(currentProfileIdProvider), added.id);
    });

    testWidgets(
      'keeps the previous selection when downloading or validation fails',
      (tester) async {
        final oldProfile = Profile.normal(
          label: 'Old',
          url: urlFor('/old.yaml'),
        );
        final badUrl = urlFor('/bad.yaml');
        final existing = Profile.normal(label: 'Existing', url: badUrl);
        responses['/bad.yaml'] = (
          statusCode: HttpStatus.ok,
          body: 'not yaml',
          headers: const {},
        );
        when(
          () => core.validateConfig(any()),
        ).thenAnswer((_) async => 'invalid config');
        when(() => core.convertProxies(any())).thenAnswer((_) async => []);
        final scoped = makeContainer(
          profiles: [oldProfile, existing],
          currentProfileId: oldProfile.id,
        );
        const size = Size(1200, 1000);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        scoped.read(viewSizeProvider.notifier).value = size;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: scoped,
            child: const TestApp(child: SizedBox()),
          ),
        );

        await tester.runAsync(
          () => scoped
              .read(profilesActionProvider.notifier)
              .addProfileFromLink(badUrl),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        expect(scoped.read(currentProfileIdProvider), oldProfile.id);
        expect(scoped.read(profilesProvider), hasLength(2));
      },
    );

    test(
      'auto-updates daily by default and honors profile-update-interval',
      () async {
        final subUrl = urlFor('/daily.yaml');
        final due = Profile.normal(label: 'Daily', url: subUrl).copyWith(
          lastUpdateDate: DateTime.now().subtract(const Duration(hours: 25)),
        );
        responses['/daily.yaml'] = (
          statusCode: HttpStatus.ok,
          body: 'proxies:\n  - name: US\n',
          headers: const {'profile-update-interval': '12'},
        );
        final scoped = makeContainer(profiles: [due], currentProfileId: null);

        await scoped.read(profilesActionProvider.notifier).autoUpdateProfiles();

        final updated = scoped.read(profilesProvider).getProfile(due.id)!;
        expect(updated.autoUpdateDuration, const Duration(hours: 12));
        expect(
          await (await updated.file).readAsString(),
          'proxies:\n  - name: US\n',
        );
      },
    );

    test(
      'autoUpdateProfiles follows global updateCheckInterval for default profiles and preserves custom durations',
      () async {
        final defaultUrl = urlFor('/global-interval.yaml');
        final customUrl = urlFor('/custom-interval.yaml');
        responses['/global-interval.yaml'] = (
          statusCode: HttpStatus.ok,
          body: 'proxies:\n  - name: JP\n',
          headers: const {},
        );
        responses['/custom-interval.yaml'] = (
          statusCode: HttpStatus.ok,
          body: 'proxies:\n  - name: SG\n',
          headers: const {},
        );
        final defaultProfile =
            Profile.normal(label: 'DefaultInterval', url: defaultUrl).copyWith(
              lastUpdateDate: DateTime.now().subtract(const Duration(days: 2)),
            );
        final customProfile =
            Profile.normal(label: 'CustomInterval', url: customUrl).copyWith(
              autoUpdateDuration: const Duration(hours: 6),
              lastUpdateDate: DateTime.now().subtract(const Duration(hours: 7)),
            );
        final scoped = makeContainer(
          profiles: [defaultProfile, customProfile],
          currentProfileId: null,
        );
        scoped.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
        scoped
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(updateCheckInterval: 5));

        await scoped.read(profilesActionProvider.notifier).autoUpdateProfiles();

        final afterDefault = scoped
            .read(profilesProvider)
            .getProfile(defaultProfile.id)!;
        final afterCustom = scoped
            .read(profilesProvider)
            .getProfile(customProfile.id)!;
        expect(afterDefault.lastUpdateDate, defaultProfile.lastUpdateDate);
        expect(
          await (await afterCustom.file).readAsString(),
          'proxies:\n  - name: SG\n',
        );

        scoped
            .read(profilesProvider.notifier)
            .put(
              afterDefault.copyWith(
                lastUpdateDate: DateTime.now().subtract(
                  const Duration(days: 5),
                ),
              ),
            );
        await scoped.read(profilesActionProvider.notifier).autoUpdateProfiles();

        final refreshedDefault = scoped
            .read(profilesProvider)
            .getProfile(defaultProfile.id)!;
        expect(
          await (await refreshedDefault.file).readAsString(),
          'proxies:\n  - name: JP\n',
        );
      },
    );

    test(
      'throws SubscriptionExpiredException on 404 and keeps DioException on 500',
      () async {
        final missingUrl = urlFor('/missing.yaml');
        final serverErrorUrl = urlFor('/500.yaml');
        responses['/500.yaml'] = (
          statusCode: HttpStatus.internalServerError,
          body: 'boom',
          headers: const {},
        );
        final missing = Profile.normal(label: 'Missing', url: missingUrl);
        final failing = Profile.normal(label: 'Failing', url: serverErrorUrl);
        final scoped = makeContainer(
          profiles: [missing, failing],
          currentProfileId: null,
        );
        final action = scoped.read(profilesActionProvider.notifier);

        await expectLater(
          action.updateProfile(missing),
          throwsA(
            isA<SubscriptionExpiredException>().having(
              (e) => e.statusCode,
              'statusCode',
              404,
            ),
          ),
        );
        expect(
          userFacingErrorMessage(
            const SubscriptionExpiredException(404),
            currentAppLocalizations,
          ),
          currentAppLocalizations.subscriptionExpiredTip(404),
        );
        await expectLater(
          action.updateProfile(failing),
          throwsA(isA<DioException>()),
        );
      },
    );

    testWidgets(
      'autoUpdateProfiles alerts once when a subscription returns 404 and resets after recovery',
      (tester) async {
        final subUrl = urlFor('/gone.yaml');
        final serverErrorUrl = urlFor('/500-auto.yaml');
        responses['/500-auto.yaml'] = (
          statusCode: HttpStatus.internalServerError,
          body: 'boom',
          headers: const {},
        );
        final expired = Profile.normal(label: 'MySub', url: subUrl).copyWith(
          lastUpdateDate: DateTime.now().subtract(const Duration(hours: 25)),
        );
        final transient = Profile.normal(label: 'Temp', url: serverErrorUrl)
            .copyWith(
              lastUpdateDate: DateTime.now().subtract(
                const Duration(hours: 25),
              ),
            );
        final scoped = makeContainer(
          profiles: [expired, transient],
          currentProfileId: null,
        );
        const size = Size(1200, 1000);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        scoped.read(viewSizeProvider.notifier).value = size;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: scoped,
            child: const TestApp(child: SizedBox()),
          ),
        );

        final action = scoped.read(profilesActionProvider.notifier);
        await tester.runAsync(action.autoUpdateProfiles);
        await tester.pumpAndSettle();

        final l10n = currentAppLocalizations;
        final expectedText = l10n.failedItem(
          'MySub',
          l10n.subscriptionExpiredTip(404),
        );
        expect(find.text(expectedText), findsOne);
        expect(find.textContaining('Temp'), findsNothing);

        await tester.tap(find.text(l10n.confirm));
        await tester.pumpAndSettle();
        expect(find.text(expectedText), findsNothing);

        await tester.runAsync(action.autoUpdateProfiles);
        await tester.pumpAndSettle();
        expect(find.text(expectedText), findsNothing);

        responses['/gone.yaml'] = (
          statusCode: HttpStatus.ok,
          body: 'proxies: []\n',
          headers: const {},
        );
        await tester.runAsync(() => action.updateProfile(expired));
        responses.remove('/gone.yaml');
        scoped
            .read(profilesProvider.notifier)
            .put(
              scoped
                  .read(profilesProvider)
                  .getProfile(expired.id)!
                  .copyWith(
                    lastUpdateDate: DateTime.now().subtract(
                      const Duration(hours: 25),
                    ),
                  ),
            );

        await tester.runAsync(action.autoUpdateProfiles);
        await tester.pumpAndSettle();
        expect(find.text(expectedText), findsOne);
      },
    );
  });
}
