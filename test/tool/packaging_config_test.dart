import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('Linux packaging teardown', () {
    for (final format in ['deb', 'rpm']) {
      test('$format removes the Helper unit only on a real uninstall', () {
        final config =
            loadYaml(
                  File(
                    'linux/packaging/$format/make_config.yaml',
                  ).readAsStringSync(),
                )
                as YamlMap;
        final scripts = (config['postuninstall_scripts'] as YamlList)
            .cast<String>();

        expect(scripts.first, contains('exit 0'));
        expect(
          scripts,
          contains('rm -f /etc/systemd/system/flclash-helper.service'),
        );
        expect(
          scripts.any((script) => script.contains('systemctl daemon-reload')),
          isTrue,
        );
      });
    }
  });

  group('Linux packaging autostart', () {
    late Directory temp;
    late Directory home;
    late File entry;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('packaging_autostart');
      home = Directory('${temp.path}/home')..createSync();
      entry = File('${home.path}/.config/autostart/FlClash.desktop');
      final stubs = {
        'getent': 'echo "\$2:x:1000:1000::${home.path}:/bin/sh"',
        'id': 'echo ubuntu',
        'runuser':
            'echo "\$2" >> "${temp.path}/runuser.log"; shift 3; exec "\$@"',
        'update-desktop-database': 'exit 0',
      };
      for (final MapEntry(:key, :value) in stubs.entries) {
        final stub = File('${temp.path}/bin/$key');
        stub.createSync(recursive: true);
        stub.writeAsStringSync('#!/bin/sh\n$value\n');
        Process.runSync('chmod', ['+x', stub.path]);
      }
    });

    tearDown(() => temp.deleteSync(recursive: true));

    void install(String format, Map<String, String> user) {
      final config =
          loadYaml(
                File(
                  'linux/packaging/$format/make_config.yaml',
                ).readAsStringSync(),
              )
              as YamlMap;
      final scripts = (config['postinstall_scripts'] as YamlList)
          .cast<String>();
      final result = Process.runSync(
        '/bin/sh',
        ['-c', scripts.join('\n')],
        environment: {'PATH': '${temp.path}/bin:/usr/bin:/bin', ...user},
        includeParentEnvironment: false,
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    for (final (format, executable) in [
      ('deb', '/opt/FlClash/FlClash'),
      ('rpm', '/usr/bin/FlClash'),
    ]) {
      for (final user in [
        {'SUDO_USER': 'ubuntu'},
        {'PKEXEC_UID': '1000'},
      ]) {
        test('$format starts the app at login for ${user.keys.single}', () {
          install(format, user);

          expect(
            entry.readAsStringSync(),
            '[Desktop Entry]\nType=Application\nName=FlClash\n'
            'Comment=FlClash startup script\nExec=$executable\n'
            'StartupNotify=false\nTerminal=false\n',
          );
          expect(File('${temp.path}/runuser.log').readAsLinesSync().toSet(), {
            'ubuntu',
          }, reason: 'a directory root creates keeps the app from removing it');
        });
      }

      test('$format leaves the choice of an existing user alone', () {
        File(
          '${home.path}/.local/share/com.follow.clash/shared_preferences.json',
        ).createSync(recursive: true);

        install(format, {'SUDO_USER': 'ubuntu'});

        expect(entry.existsSync(), isFalse);
      });

      test('$format writes nothing without a desktop user', () {
        install(format, {});
        install(format, {'SUDO_USER': 'root'});

        expect(entry.existsSync(), isFalse);
      });
    }
  }, skip: Platform.isWindows);

  test('rpm keeps the Core bytes the Helper was built against', () {
    final config =
        loadYaml(
              File('linux/packaging/rpm/make_config.yaml').readAsStringSync(),
            )
            as YamlMap;
    final macros = (config['spec_macros'] as YamlList).cast<String>();

    expect(macros, contains('%global debug_package %{nil}'));
    expect(macros, contains('%global __os_install_post %{nil}'));
  });
}
