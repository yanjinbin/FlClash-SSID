import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/app_paths.dart';

class _FuncAdapter implements HttpClientAdapter {
  _FuncAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

Uint8List _zipBytes(Map<String, String> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    final data = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, data.length, data));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('updateCheckIntervalOptions includes 1, 3, 5, 7, 14, 30 days', () {
    expect(updateCheckIntervalOptions, [1, 3, 5, 7, 14, 30]);
    expect(defaultUpdateCheckInterval, 1);
  });

  group('isNewerZashboardVersion', () {
    test('compares semver tags accurately', () {
      expect(isNewerZashboardVersion('v4.36.1', 'v4.36.0'), isTrue);
      expect(isNewerZashboardVersion('v4.36.1', 'v4.36.1'), isFalse);
      expect(isNewerZashboardVersion('v4.36.0', 'v4.36.1'), isFalse);
      expect(isNewerZashboardVersion('v4.36.1', null), isTrue);
      expect(isNewerZashboardVersion('v4.36.1', ''), isTrue);
      expect(isNewerZashboardVersion('not-a-version', 'v4.36.0'), isFalse);
    });
  });

  group('extractZashboardArchive', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('flclash-zashboard-');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('strips common root, writes files and version marker', () async {
      final uiDir = p.join(tempRoot.path, 'ui');
      final zip = _zipBytes({
        'dist/index.html':
            '<!doctype html><html><title>zashboard</title></html>',
        'dist/assets/app.js': 'console.log("v4.36.1");',
      });

      await extractZashboardArchive(zip, uiDir, version: 'v4.36.1');

      expect(
        File(p.join(uiDir, 'index.html')).readAsStringSync(),
        contains('zashboard'),
      );
      expect(
        File(p.join(uiDir, 'assets', 'app.js')).readAsStringSync(),
        'console.log("v4.36.1");',
      );
      expect(await readInstalledZashboardVersion(uiDir), 'v4.36.1');
    });

    test('replaces older directory atomically', () async {
      final uiDir = p.join(tempRoot.path, 'ui');
      Directory(uiDir).createSync(recursive: true);
      File(p.join(uiDir, 'index.html')).writeAsStringSync('<html>old</html>');
      File(p.join(uiDir, 'stale.js')).writeAsStringSync('stale');
      File(
        p.join(uiDir, zashboardVersionFileName),
      ).writeAsStringSync('v4.35.0\n');

      final zip = _zipBytes({'dist/index.html': '<html>new</html>'});
      await extractZashboardArchive(zip, uiDir, version: 'v4.36.1');

      expect(
        File(p.join(uiDir, 'index.html')).readAsStringSync(),
        '<html>new</html>',
      );
      expect(File(p.join(uiDir, 'stale.js')).existsSync(), isFalse);
      expect(await readInstalledZashboardVersion(uiDir), 'v4.36.1');
    });

    test('rejects invalid archive without disturbing existing UI', () async {
      final uiDir = p.join(tempRoot.path, 'ui');
      Directory(uiDir).createSync(recursive: true);
      File(p.join(uiDir, 'index.html')).writeAsStringSync('<html>keep</html>');
      File(
        p.join(uiDir, zashboardVersionFileName),
      ).writeAsStringSync('v4.36.0\n');

      final badZip = _zipBytes({'dist/other.txt': 'no index'});
      await expectLater(
        extractZashboardArchive(badZip, uiDir, version: 'v4.36.1'),
        throwsFormatException,
      );
      expect(
        File(p.join(uiDir, 'index.html')).readAsStringSync(),
        '<html>keep</html>',
      );
      expect(await readInstalledZashboardVersion(uiDir), 'v4.36.0');
    });

    test('rejects path traversal entries', () async {
      final uiDir = p.join(tempRoot.path, 'ui');
      final badZip = _zipBytes({
        '../escape.txt': 'evil',
        'index.html': '<html>ok</html>',
      });
      await expectLater(
        extractZashboardArchive(badZip, uiDir, version: 'v4.36.1'),
        throwsFormatException,
      );
      expect(File(p.join(tempRoot.path, 'escape.txt')).existsSync(), isFalse);
    });
  });

  group('autoCheckZashboardUpdate and Request zashboard endpoints', () {
    late Directory home;
    late HttpClientAdapter originalDioAdapter;
    late HttpClientAdapter originalReleaseAdapter;
    late ProviderContainer container;

    setUp(() async {
      home = Directory.systemTemp.createTempSync('flclash-zashboard-action-');
      await useAppPaths(home);
      originalDioAdapter = request.dio.httpClientAdapter;
      originalReleaseAdapter = request.releaseDio.httpClientAdapter;
      container = ProviderContainer();
      container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
    });

    tearDown(() async {
      request.dio.httpClientAdapter = originalDioAdapter;
      request.releaseDio.httpClientAdapter = originalReleaseAdapter;
      container.dispose();
      if (home.existsSync()) {
        home.deleteSync(recursive: true);
      }
    });

    test(
      'updates local ui when a newer zashboard release exists and falls back to mirror',
      () async {
        final uiDir = await appPath.externalUiDirPath;
        Directory(uiDir).createSync(recursive: true);
        File(p.join(uiDir, 'index.html')).writeAsStringSync('<html>old</html>');
        File(
          p.join(uiDir, zashboardVersionFileName),
        ).writeAsStringSync('v4.35.0\n');

        final archiveBytes = _zipBytes({
          'dist/index.html': '<!doctype html><html><body>v4.36.1</body></html>',
        });
        final downloadHosts = <String>[];

        request.dio.httpClientAdapter = _FuncAdapter((options) async {
          expect(
            options.uri.toString(),
            'https://api.github.com/repos/$zashboardRepository/releases/latest',
          );
          return ResponseBody.fromString(
            jsonEncode({'tag_name': 'v4.36.1'}),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });
        request.releaseDio.httpClientAdapter = _FuncAdapter((options) async {
          downloadHosts.add(options.uri.host);
          if (options.uri.host == 'github.com') {
            throw DioException.connectionTimeout(
              timeout: const Duration(seconds: 1),
              requestOptions: options,
            );
          }
          return ResponseBody.fromBytes(archiveBytes, 200);
        });

        final updated = await container
            .read(commonActionProvider.notifier)
            .autoCheckZashboardUpdate();

        expect(updated, isTrue);
        expect(downloadHosts, ['github.com', 'ghfast.top']);
        expect(await readInstalledZashboardVersion(uiDir), 'v4.36.1');
        expect(
          File(p.join(uiDir, 'index.html')).readAsStringSync(),
          contains('v4.36.1'),
        );
        expect(
          container.read(appSettingProvider).lastZashboardUpdateCheck,
          isNotNull,
        );
      },
    );

    test(
      'falls back to releases/latest redirect when GitHub API fails',
      () async {
        final uiDir = await appPath.externalUiDirPath;
        Directory(uiDir).createSync(recursive: true);
        File(
          p.join(uiDir, 'index.html'),
        ).writeAsStringSync('<html>current</html>');
        File(
          p.join(uiDir, zashboardVersionFileName),
        ).writeAsStringSync('v4.36.1\n');

        var downloadCalls = 0;
        request.dio.httpClientAdapter = _FuncAdapter((options) async {
          if (options.uri.host == 'api.github.com') {
            return ResponseBody.fromString('rate limited', 403);
          }
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              HttpHeaders.locationHeader: [
                'https://github.com/$zashboardRepository/releases/tag/v4.36.1',
              ],
            },
          );
        });
        request.releaseDio.httpClientAdapter = _FuncAdapter((options) async {
          downloadCalls++;
          throw StateError('should not download when already current');
        });

        final updated = await container
            .read(commonActionProvider.notifier)
            .autoCheckZashboardUpdate();

        expect(updated, isFalse);
        expect(downloadCalls, 0);
        expect(
          container.read(appSettingProvider).lastZashboardUpdateCheck,
          isNotNull,
        );
      },
    );

    test('respects updateCheckInterval and disableUpdateCheck', () async {
      var requests = 0;
      request.dio.httpClientAdapter = _FuncAdapter((options) async {
        requests++;
        return ResponseBody.fromString(
          jsonEncode({'tag_name': 'v4.36.1'}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });

      container
          .read(appSettingProvider.notifier)
          .update(
            (state) => state.copyWith(
              updateCheckInterval: 5,
              lastZashboardUpdateCheck: DateTime.now().subtract(
                const Duration(days: 3),
              ),
            ),
          );
      expect(
        await container
            .read(commonActionProvider.notifier)
            .autoCheckZashboardUpdate(),
        isFalse,
      );
      expect(requests, 0);

      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(disableUpdateCheck: true));
      expect(
        await container
            .read(commonActionProvider.notifier)
            .autoCheckZashboardUpdate(force: true),
        isFalse,
      );
      expect(requests, 0);
    });
  });
}
