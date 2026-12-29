@TestOn('!windows')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _bundle = 'core/Clash.Meta/component/ca/ca-certificates.crt';
const _zashboardZip = 'core/assets/zashboard.zip';
const _zashboardVersion = 'core/assets/zashboard_version.txt';

void main() {
  late Directory repo;
  late Directory bin;

  ProcessResult run(
    String executable,
    List<String> arguments, {
    Map<String, String> environment = const {},
  }) {
    return Process.runSync(
      executable,
      arguments,
      workingDirectory: repo.path,
      environment: {
        'PATH': '${bin.path}:${Platform.environment['PATH']}',
        'GIT_AUTHOR_NAME': 'Release test',
        'GIT_AUTHOR_EMAIL': 'release-test@example.com',
        'GIT_COMMITTER_NAME': 'Release test',
        'GIT_COMMITTER_EMAIL': 'release-test@example.com',
        'GH_REPO': 'owner/repo',
        'CALLS': p.join(bin.path, 'calls'),
        'FLUTTER': '3.50.1',
        ...environment,
      },
    );
  }

  String head() => (run('git', ['rev-parse', 'HEAD']).stdout as String).trim();

  ProcessResult release({String? released, String flutter = '3.50.1'}) => run(
    'bash',
    ['tool/release_macos.sh', 'ssid-1.0.0-1'],
    environment: {'RELEASED': released ?? head(), 'FLUTTER': flutter},
  );

  List<String> calls() {
    final file = File(p.join(bin.path, 'calls'));
    return file.existsSync() ? file.readAsLinesSync() : [];
  }

  void script(String path, String body) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/bash\n$body\n');
    Process.runSync('chmod', ['+x', path]);
  }

  setUp(() {
    repo = Directory.systemTemp.createTempSync('flclash-macos-');
    bin = Directory.systemTemp.createTempSync('flclash-macos-bin-');
    void add(String path, String content) => File(p.join(repo.path, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    add('pubspec.yaml', 'name: app\nversion: 1.0.0+1\n');
    add(_bundle, '');
    add(_zashboardZip, 'old-zip');
    add(_zashboardVersion, 'v1.0.0\n');
    add(
      '.github/workflows/build.yaml',
      "env:\n  FLUTTER_VERSION: '3.50.1'\n  GO_VERSION: '1.27.1'\n",
    );
    add(
      'tool/release_macos.sh',
      File('tool/release_macos.sh').readAsStringSync(),
    );
    script(p.join(repo.path, 'tool/fetch_ca.sh'), 'echo roots > $_bundle');
    script(
      p.join(repo.path, 'tool/fetch_zashboard.sh'),
      'echo new-zip > $_zashboardZip\necho v4.36.1 > $_zashboardVersion',
    );
    script(
      p.join(repo.path, 'tool/attach_release.sh'),
      r'echo "attach $1" >> "$CALLS"',
    );
    script(
      p.join(bin.path, 'uname'),
      r'[[ "$1" == -s ]] && echo Darwin || echo arm64',
    );
    script(
      p.join(bin.path, 'flutter'),
      r'echo "{\"frameworkVersion\": \"$FLUTTER\"}"',
    );
    script(p.join(bin.path, 'gh'), r'[[ "$1" != api ]] || echo "$RELEASED"');
    script(p.join(bin.path, 'go'), r'echo "/sdk/$GOTOOLCHAIN"');
    script(
      p.join(bin.path, 'dart'),
      'echo "\${PATH%%:*} \$(cat $_bundle) \$(cat $_zashboardVersion) \${*:1:6}" >> "\$CALLS"\n'
      r'exit "${DART_EXIT:-0}"',
    );
    run('git', ['init', '--quiet', '--initial-branch=main']);
    run('git', ['add', '.']);
    run('git', ['commit', '--quiet', '--message', 'chore: start']);
  });

  tearDown(() {
    repo.deleteSync(recursive: true);
    bin.deleteSync(recursive: true);
  });

  test('builds with the pinned Go, CA bundle and Zashboard, then attaches', () {
    final result = release();

    expect(result.exitCode, 0, reason: '${result.stderr}');
    const build = 'tool/package.dart macos --tag v1.0.0-1 --env stable';
    expect(calls(), [
      '/sdk/go1.27.1/bin roots v4.36.1 $build',
      'attach ssid-1.0.0-1',
    ]);
    expect(run('git', ['status', '--porcelain']).stdout, isEmpty);
  });

  test('a failed build attaches nothing and restores the CA bundle', () {
    final result = run(
      'bash',
      ['tool/release_macos.sh', 'ssid-1.0.0-1'],
      environment: {'RELEASED': head(), 'DART_EXIT': '1'},
    );

    expect(result.exitCode, isNot(0));
    expect(calls(), hasLength(1));
    expect(run('git', ['status', '--porcelain']).stdout, isEmpty);
  });

  test('refuses another commit than the release', () {
    final result = release(released: 'c' * 40);

    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('check that commit out'));
    expect(calls(), isEmpty);
  });

  test('refuses another Flutter than CI pins', () {
    final result = release(flutter: '3.50.0');

    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('Flutter 3.50.1, found 3.50.0'));
    expect(calls(), isEmpty);
  });

  test('refuses and keeps uncommitted changes', () {
    File(p.join(repo.path, _bundle)).writeAsStringSync('mine');
    final result = release();

    expect(result.exitCode, isNot(0));
    expect(File(p.join(repo.path, _bundle)).readAsStringSync(), 'mine');
    expect(calls(), isEmpty);
  });
}
