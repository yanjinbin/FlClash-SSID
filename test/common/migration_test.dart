import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/migration.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  group('Migration', () {
    test('returns current config without rewriting storage', () async {
      final configMap = _createConfigMap(
        davProps: const DAVProps(
          uri: 'https://example.com/dav',
          user: 'user',
          password: 'secret',
        ),
      );
      final store = _FakeMigrationStore(
        configMap: configMap,
        version: Migration.currentVersion,
      );

      final config = await Migration(store: store).run();

      expect(config, Config.realFromJson(configMap));
      expect(config.davProps?.password, 'secret');
      expect(store.events, ['getConfigMap', 'getVersion']);
    });

    test(
      'obfuscates a compatible DAV password without a version migration',
      () async {
        final configMap = _createConfigMap(
          davProps: const DAVProps(
            uri: 'https://example.com/dav',
            user: 'user',
          ),
        );
        final davProps = configMap['davProps']! as Map<String, Object?>;
        davProps['password'] = 'secret';
        final store = _FakeMigrationStore(configMap: configMap, version: 1);

        final config = await Migration(store: store).run();

        expect(config.davProps?.user, 'user');
        expect(config.davProps?.password, 'secret');
        expect(store.savedConfig, config);
        expect(store.version, Migration.currentVersion);
        expect(store.events, ['getConfigMap', 'getVersion', 'saveConfig']);
        final savedConfigMap =
            jsonDecode(jsonEncode(store.savedConfig)) as Map<String, Object?>;
        final savedDavProps =
            savedConfigMap['davProps']! as Map<String, Object?>;
        expect(savedDavProps['password'], startsWith('v1.'));
        expect(savedDavProps['password'], isNot(contains('secret')));
      },
    );

    test(
      'commits v0 cleanup and version only after migrated data is saved',
      () async {
        final configMap = <String, Object?>{
          'proxiesStyle': <String, Object?>{},
          'dav': <String, Object?>{
            'uri': 'https://example.com/dav',
            'user': 'user',
            'password': 'secret',
          },
        };
        final store = _FakeMigrationStore(
          configMap: configMap,
          version: 0,
          clashConfigMap: <String, Object?>{'mixed-port': 7890},
        );
        final migration = Migration(
          store: store,
          migrateV0: (configMap) async {
            store.events.add('migrateV0');
            expect(configMap['patchClashConfig'], store.clashConfigMap);
            return MigrationData(
              configMap: _createConfigMap(
                davProps: const DAVProps(
                  uri: 'https://example.com/dav',
                  user: 'user',
                  password: 'secret',
                ),
              ),
            );
          },
        );

        await migration.run();

        expect(store.events, [
          'getConfigMap',
          'getVersion',
          'getClashConfigMap',
          'migrateV0',
          'restore',
          'saveConfig',
          'clearClashConfig',
          'setVersion',
        ]);
        expect(store.savedConfig?.davProps?.password, 'secret');
        expect(store.didClearClashConfig, isTrue);
        expect(store.version, Migration.currentVersion);
      },
    );

    test(
      'preserves legacy clash config when current-shaped data has version zero',
      () async {
        final configMap = _createConfigMap()..remove('patchClashConfig');
        final clashConfigMap = _createClashConfigMap(mixedPort: 1234);
        final store = _FakeMigrationStore(
          configMap: configMap,
          version: 0,
          clashConfigMap: clashConfigMap,
        );

        final config = await Migration(store: store).run();

        expect(config.patchClashConfig.mixedPort, 1234);
        expect(store.savedConfig?.patchClashConfig.mixedPort, 1234);
        expect(store.didClearClashConfig, isTrue);
        expect(store.events, [
          'getConfigMap',
          'getVersion',
          'getClashConfigMap',
          'restore',
          'saveConfig',
          'clearClashConfig',
          'setVersion',
        ]);
      },
    );

    test('does not clear legacy clash config when saving fails', () async {
      final configMap = _createConfigMap()..remove('patchClashConfig');
      final store = _FakeMigrationStore(
        configMap: configMap,
        version: 0,
        clashConfigMap: _createClashConfigMap(mixedPort: 1234),
        configSaveResult: false,
      );

      await expectLater(
        Migration(store: store).run(),
        throwsA(isA<StateError>()),
      );

      expect(store.didClearClashConfig, isFalse);
      expect(store.version, 0);
      expect(store.events, [
        'getConfigMap',
        'getVersion',
        'getClashConfigMap',
        'restore',
        'saveConfig',
        'isAvailable',
      ]);
    });

    test('starts with defaults when the store cannot be opened', () async {
      final store = _FakeMigrationStore(
        configMap: null,
        version: 0,
        configSaveResult: false,
        available: false,
      );

      final config = await Migration(store: store).run();

      expect(config, isNotNull);
      expect(store.didClearClashConfig, isFalse);
      expect(store.version, 0);
      expect(store.events, [
        'getConfigMap',
        'getVersion',
        'getClashConfigMap',
        'restore',
        'saveConfig',
        'isAvailable',
      ]);
    });

    group('upgrade', () {
      Map<String, Object?> customized() =>
          _createConfigMap()
            ..['themeProps'] = {
              'primaryColor': 0xFF123456,
              'primaryColors': [0xFF795548, 0xFF123456],
              'schemeVariant': 'tonalSpot',
              'themeMode': 'dark',
              'pureBlack': true,
              'liquidGlass': true,
              'systemFontFamily': 'Beta Serif',
            };

      test('starts theme colors over once and keeps the rest', () async {
        final store = _FakeMigrationStore(
          configMap: customized(),
          version: Migration.currentVersion,
          upgradeVersion: 0,
        );

        final config = await Migration(store: store).run();

        final theme = config.themeProps;
        expect(theme.primaryColor, defaultPrimaryColor);
        expect(theme.primaryColors, defaultPrimaryColors);
        expect(theme.colorStyle, ColorStyle.vivid);
        expect(theme.themeMode, ThemeMode.dark);
        expect(theme.pureBlack, isTrue);
        expect(theme.liquidGlass, LiquidGlassMode.ultra);
        expect(theme.fontFamily, 'Beta Serif');
        expect(store.savedConfig, config);
        expect(store.version, Migration.currentVersion);
        expect(store.upgradeVersion, Migration.upgradeVersion);
        expect(store.events, [
          'getConfigMap',
          'getVersion',
          'saveConfig',
          'setUpgradeVersion',
        ]);

        final later = _FakeMigrationStore(
          configMap: jsonDecode(
            jsonEncode(config.copyWith.themeProps(primaryColor: 0xFF123456)),
          ),
          version: store.version,
          upgradeVersion: store.upgradeVersion,
        );
        final kept = await Migration(store: later).run();

        expect(kept.themeProps.primaryColor, 0xFF123456);
        expect(later.events, ['getConfigMap', 'getVersion']);
      });

      test('keeps standard glass on the ultra tier it became, once', () async {
        Future<LiquidGlassMode> upgrade(String mode, int from) async {
          final configMap = _createConfigMap();
          (configMap['themeProps']! as Map<String, Object?>)['liquidGlass'] =
              mode;
          final store = _FakeMigrationStore(
            configMap: configMap,
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          return (await Migration(store: store).run()).themeProps.liquidGlass;
        }

        expect(await upgrade('standard', 1), LiquidGlassMode.ultra);
        expect(await upgrade('none', 1), LiquidGlassMode.none);
        expect(await upgrade('standard', 2), LiquidGlassMode.standard);
      });

      test('moves presets picked before to the current system colors, '
          'once', () async {
        Future<ThemeProps> upgrade(int from) async {
          final configMap = _createConfigMap();
          (configMap['themeProps']! as Map<String, Object?>)
            ..['primaryColor'] = 0xFFFF9500
            ..['primaryColors'] = [
              0xFF007AFF,
              0xFFAF52DE,
              0xFFCB30E0,
              0xFFFF9500,
              0xFF123456,
            ];
          final store = _FakeMigrationStore(
            configMap: configMap,
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          return (await Migration(store: store).run()).themeProps;
        }

        final moved = await upgrade(2);
        expect(moved.primaryColor, 0xFFFF8D28);
        expect(moved.primaryColors, [
          0xFF007AFF,
          0xFFCB30E0,
          0xFFFF8D28,
          0xFF123456,
        ]);
        expect((await upgrade(3)).primaryColor, 0xFFFF9500);
      });

      test('turns off the sidebar blur releases stored unseen, once', () async {
        Future<bool> upgrade(int from) async {
          final configMap = _createConfigMap();
          (configMap['themeProps']! as Map<String, Object?>)['sidebarBlur'] =
              true;
          final store = _FakeMigrationStore(
            configMap: configMap,
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          return (await Migration(store: store).run()).themeProps.sidebarBlur;
        }

        expect(await upgrade(3), isFalse);
        expect(await upgrade(4), isTrue);
      });

      test('shows every dashboard card again, once', () async {
        Future<List<DashboardWidget>> upgrade(int from) async {
          final configMap = _createConfigMap();
          configMap['appSettingProps'] = {
            'dashboardWidgets': ['currentOutbound', 'profiles'],
          };
          final store = _FakeMigrationStore(
            configMap: configMap,
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          return (await Migration(
            store: store,
          ).run()).appSettingProps.dashboardWidgets;
        }

        expect(await upgrade(4), defaultDashboardWidgets);
        expect(await upgrade(5), [
          DashboardWidget.currentOutbound,
          DashboardWidget.profiles,
          DashboardWidget.zashboard,
          DashboardWidget.resetProxyGroups,
        ]);
      });

      test('replaces the former default hosts it finds, once', () async {
        Future<Config> upgrade(int from) async {
          final configMap = _createConfigMap()
            ..['networkProps'] = {
              'bypassDomain': ['localhost', '172.19.*', '172.2*', '172.30.*'],
            }
            ..['patchClashConfig'] = {
              'dns': {
                'fake-ip-filter': [
                  'dns.msftnsci.com',
                  'www.msftnsci.com',
                  'www.msftconnecttest.com',
                  '+.lan',
                ],
              },
            };
          final store = _FakeMigrationStore(
            configMap: configMap,
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          return Migration(store: store).run();
        }

        final fixed = await upgrade(4);
        expect(fixed.networkProps.bypassDomain, [
          'localhost',
          '172.19.*',
          for (var i = 0; i < 10; i++) '172.2$i.*',
          '172.30.*',
        ]);
        expect(fixed.patchClashConfig.dns.fakeIpFilter, [
          'dns.msftncsi.com',
          'www.msftncsi.com',
          'www.msftconnecttest.com',
          '+.lan',
        ]);
        final kept = await upgrade(6);
        expect(kept.networkProps.bypassDomain, contains('172.2*'));
        expect(
          kept.patchClashConfig.dns.fakeIpFilter,
          contains('dns.msftnsci.com'),
        );
      });

      test('replaces each list\'s own former defaults only, keeping the rest '
          'of it as it was', () async {
        final configMap = _createConfigMap()
          ..['networkProps'] = {
            'bypassDomain': [
              'dns.msftnsci.com',
              'localhost',
              '172.2*',
              '172.25.*',
              'localhost',
            ],
          }
          ..['patchClashConfig'] = {
            'dns': {
              'fake-ip-filter': [
                '172.2*',
                'www.msftnsci.com',
                '+.lan',
                '+.lan',
              ],
            },
          };
        final store = _FakeMigrationStore(
          configMap: configMap,
          version: Migration.currentVersion,
          upgradeVersion: 4,
        );

        final config = await Migration(store: store).run();

        expect(config.networkProps.bypassDomain, [
          'dns.msftnsci.com',
          'localhost',
          for (var i = 0; i < 10; i++)
            if (i != 5) '172.2$i.*',
          '172.25.*',
          'localhost',
        ]);
        expect(config.patchClashConfig.dns.fakeIpFilter, [
          '172.2*',
          'www.msftncsi.com',
          '+.lan',
          '+.lan',
        ]);
      });

      test('hides the intranet card once', () async {
        Future<List<DashboardWidget>> upgrade(int from) async {
          final store = _FakeMigrationStore(
            configMap: _createConfigMap()
              ..['appSettingProps'] = {
                'dashboardWidgets': ['currentOutbound', 'intranetIp', 'tun'],
              },
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          final config = await Migration(store: store).run();
          return config.appSettingProps.dashboardWidgets;
        }

        expect(await upgrade(6), [
          DashboardWidget.currentOutbound,
          DashboardWidget.tun,
          DashboardWidget.zashboard,
          DashboardWidget.resetProxyGroups,
        ]);
        expect(await upgrade(7), contains(DashboardWidget.intranetIp));
      });

      test('stops sorting proxies by delay once', () async {
        Future<ProxiesSortType> upgrade(int from, String sortType) async {
          final store = _FakeMigrationStore(
            configMap: _createConfigMap()
              ..['proxiesStyleProps'] = {'sortType': sortType},
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          final config = await Migration(store: store).run();
          return config.proxiesStyleProps.sortType;
        }

        expect(await upgrade(7, 'delay'), ProxiesSortType.none);
        expect(await upgrade(7, 'name'), ProxiesSortType.name);
        expect(await upgrade(8, 'delay'), ProxiesSortType.delay);
      });

      test('enables local zashboard controller and card once', () async {
        Future<Config> upgrade(int from) async {
          final store = _FakeMigrationStore(
            configMap: _createConfigMap()
              ..['appSettingProps'] = {
                'dashboardWidgets': ['currentOutbound', 'profiles'],
              }
              ..['patchClashConfig'] = {'external-controller': ''},
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          return Migration(store: store).run();
        }

        final upgraded = await upgrade(9);
        expect(
          upgraded.patchClashConfig.externalController,
          ExternalControllerStatus.open,
        );
        expect(upgraded.patchClashConfig.secret, isEmpty);
        expect(
          upgraded.appSettingProps.dashboardWidgets,
          contains(DashboardWidget.zashboard),
        );

        final alreadyCurrent = await upgrade(10);
        expect(
          alreadyCurrent.patchClashConfig.externalController,
          ExternalControllerStatus.close,
        );
        expect(
          alreadyCurrent.appSettingProps.dashboardWidgets,
          isNot(contains(DashboardWidget.zashboard)),
        );
      });

      test('adds resetProxyGroups card once', () async {
        Future<Config> upgrade(int from) async {
          final store = _FakeMigrationStore(
            configMap: _createConfigMap()
              ..['appSettingProps'] = {
                'dashboardWidgets': ['currentOutbound', 'profiles'],
              },
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          return Migration(store: store).run();
        }

        final upgraded = await upgrade(10);
        expect(
          upgraded.appSettingProps.dashboardWidgets,
          contains(DashboardWidget.resetProxyGroups),
        );

        final alreadyCurrent = await upgrade(11);
        expect(
          alreadyCurrent.appSettingProps.dashboardWidgets,
          isNot(contains(DashboardWidget.resetProxyGroups)),
        );
      });

      test('hardens VPN leak-protection defaults once', () async {
        Future<VpnProps> upgrade(int from) async {
          final store = _FakeMigrationStore(
            configMap: _createConfigMap()
              ..['vpnProps'] = {
                'enable': true,
                'systemProxy': true,
                'ipv6': false,
                'allowBypass': true,
                'dnsHijacking': false,
              },
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          final config = await Migration(store: store).run();
          return config.vpnProps;
        }

        final hardened = await upgrade(8);
        expect(hardened.systemProxy, isFalse);
        expect(hardened.ipv6, isFalse);
        expect(hardened.allowBypass, isFalse);
        expect(hardened.dnsHijacking, isTrue);

        final untouched = await upgrade(9);
        expect(untouched.systemProxy, isFalse);
        expect(untouched.ipv6, isFalse);
        expect(untouched.allowBypass, isTrue);
        expect(untouched.dnsHijacking, isFalse);
      });

      test('disables VPN systemProxy and ipv6 defaults once', () async {
        Future<VpnProps> upgrade(int from) async {
          final store = _FakeMigrationStore(
            configMap: _createConfigMap()
              ..['vpnProps'] = {
                'enable': true,
                'systemProxy': true,
                'ipv6': true,
                'allowBypass': true,
                'dnsHijacking': false,
              },
            version: Migration.currentVersion,
            upgradeVersion: from,
          );
          final config = await Migration(store: store).run();
          return config.vpnProps;
        }

        final optimized = await upgrade(11);
        expect(optimized.systemProxy, isFalse);
        expect(optimized.ipv6, isFalse);
        expect(optimized.allowBypass, isTrue);
        expect(optimized.dnsHijacking, isFalse);

        final untouched = await upgrade(13);
        expect(untouched.systemProxy, isTrue);
        expect(untouched.ipv6, isTrue);
        expect(untouched.allowBypass, isTrue);
        expect(untouched.dnsHijacking, isFalse);
      });

      test(
        'disables and hides LAN and system proxy on dashboard once',
        () async {
          Future<Config> upgrade(int from) async {
            final configMap = _createConfigMap()
              ..['networkProps'] = {'systemProxy': true}
              ..['vpnProps'] = {'enable': true, 'systemProxy': true}
              ..['patchClashConfig'] = {'allow-lan': true}
              ..['appSettingProps'] = {
                'dashboardWidgets': [
                  DashboardWidget.currentOutbound.name,
                  DashboardWidget.systemProxy.name,
                  DashboardWidget.allowLan.name,
                  DashboardWidget.tun.name,
                ],
              };
            final store = _FakeMigrationStore(
              configMap: configMap,
              version: Migration.currentVersion,
              upgradeVersion: from,
            );
            return Migration(store: store).run();
          }

          final migrated = await upgrade(12);
          expect(migrated.networkProps.systemProxy, isFalse);
          expect(migrated.vpnProps.systemProxy, isFalse);
          expect(migrated.patchClashConfig.allowLan, isFalse);
          expect(
            migrated.appSettingProps.dashboardWidgets,
            isNot(contains(DashboardWidget.systemProxy)),
          );
          expect(
            migrated.appSettingProps.dashboardWidgets,
            isNot(contains(DashboardWidget.allowLan)),
          );
          expect(
            migrated.appSettingProps.dashboardWidgets,
            contains(DashboardWidget.tun),
          );

          final untouched = await upgrade(13);
          expect(untouched.networkProps.systemProxy, isTrue);
          expect(untouched.vpnProps.systemProxy, isTrue);
          expect(untouched.patchClashConfig.allowLan, isTrue);
        },
      );

      test('a new install only records it', () async {
        final store = _FakeMigrationStore(
          configMap: null,
          version: 0,
          upgradeVersion: 0,
        );

        final config = await Migration(store: store).run();

        expect(config.themeProps, defaultThemeProps);
        expect(store.upgradeVersion, Migration.upgradeVersion);
        expect(
          store.events.where((event) => event == 'saveConfig'),
          hasLength(1),
        );
      });

      test('waits for the next launch when saving fails', () async {
        final store = _FakeMigrationStore(
          configMap: customized(),
          version: Migration.currentVersion,
          upgradeVersion: 0,
          configSaveResult: false,
        );

        final config = await Migration(store: store).run();

        expect(config.themeProps.primaryColor, 0xFF123456);
        expect(store.upgradeVersion, 0);
      });
    });

    test('keeps what it can read of a damaged current config', () async {
      final configMap = _createConfigMap()
        ..['currentProfileId'] = 7
        ..['excludeSSIDs'] = 'home';
      final store = _FakeMigrationStore(
        configMap: configMap,
        version: Migration.currentVersion,
      );

      final config = await Migration(store: store).run();

      expect(config.currentProfileId, 7);
      expect(config.excludeSSIDs, isEmpty);
      expect(store.events, ['getConfigMap', 'getVersion']);
    });

    test('keeps the current version when password obfuscation fails', () async {
      final configMap = _createConfigMap(
        davProps: const DAVProps(uri: 'https://example.com/dav', user: 'user'),
      );
      final davProps = configMap['davProps']! as Map<String, Object?>;
      davProps['password'] = 'secret';
      final store = _FakeMigrationStore(
        configMap: configMap,
        version: Migration.currentVersion,
        configSaveResult: false,
      );

      await expectLater(
        Migration(store: store).run(),
        throwsA(isA<StateError>()),
      );

      expect(store.events, ['getConfigMap', 'getVersion', 'saveConfig']);
      expect(store.version, Migration.currentVersion);
    });
  });
}

Map<String, Object?> _createConfigMap({DAVProps? davProps}) {
  return jsonDecode(
        jsonEncode(Config(themeProps: defaultThemeProps, davProps: davProps)),
      )
      as Map<String, Object?>;
}

Map<String, Object?> _createClashConfigMap({required int mixedPort}) {
  return jsonDecode(jsonEncode(PatchClashConfig(mixedPort: mixedPort)))
      as Map<String, Object?>;
}

class _FakeMigrationStore implements MigrationStore {
  final Map<String, Object?>? configMap;
  final Map<String, Object?>? clashConfigMap;
  final bool configSaveResult;
  final bool available;
  final List<String> events = [];

  int version;
  int upgradeVersion;
  Config? savedConfig;
  MigrationData? restoredData;
  bool didClearClashConfig = false;

  _FakeMigrationStore({
    required this.configMap,
    required this.version,
    this.upgradeVersion = Migration.upgradeVersion,
    this.clashConfigMap,
    this.configSaveResult = true,
    this.available = true,
  });

  @override
  Future<bool> get isAvailable async {
    events.add('isAvailable');
    return available;
  }

  @override
  Future<void> clearClashConfig() async {
    events.add('clearClashConfig');
    didClearClashConfig = true;
  }

  @override
  Future<Map<String, Object?>?> getClashConfigMap() async {
    events.add('getClashConfigMap');
    return clashConfigMap;
  }

  @override
  Future<Map<String, Object?>?> getConfigMap() async {
    events.add('getConfigMap');
    return configMap;
  }

  @override
  Future<int> getVersion() async {
    events.add('getVersion');
    return version;
  }

  @override
  Future<void> restore(MigrationData data) async {
    events.add('restore');
    restoredData = data;
  }

  @override
  Future<bool> saveConfig(Config config) async {
    events.add('saveConfig');
    savedConfig = config;
    return configSaveResult;
  }

  @override
  Future<void> setVersion(int version) async {
    events.add('setVersion');
    this.version = version;
  }

  @override
  Future<int> getUpgradeVersion() async => upgradeVersion;

  @override
  Future<void> setUpgradeVersion(int version) async {
    events.add('setUpgradeVersion');
    upgradeVersion = version;
  }
}
