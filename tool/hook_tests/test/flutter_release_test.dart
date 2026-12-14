import 'dart:io';

import 'package:flutter_bunny_cli/flutter_release.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('FlutterRelease.find', () {
    test('matches a full version from the table', () {
      expect(FlutterRelease.find('3.38.10')?.dartVersion, '3.10.9');
    });

    test('matches a minor line', () {
      expect(FlutterRelease.find('3.44')?.version, '3.44.9');
    });

    test('keeps an unlisted patch on a supported line', () {
      final release = FlutterRelease.find('3.50.1');
      expect(release?.version, '3.50.1');
      expect(release?.dartVersion, '3.14.3');
    });

    test('returns null for unsupported or malformed versions', () {
      expect(FlutterRelease.find('3.29.3'), isNull);
      expect(FlutterRelease.find('3'), isNull);
      expect(FlutterRelease.find(''), isNull);
      expect(FlutterRelease.find(null), isNull);
    });
  });

  test('dartConstraint is a caret on the minor version', () {
    expect(FlutterRelease.find('3.32')!.dartConstraint, '^3.8.0');
    expect(FlutterRelease.latest.dartConstraint, '^3.14.0');
  });

  test('CocoaPods before 3.44, Swift Package Manager from 3.44', () {
    expect(FlutterRelease.find('3.41')!.usesCocoaPods, isTrue);
    expect(FlutterRelease.find('3.44')!.usesCocoaPods, isFalse);
    expect(FlutterRelease.find('3.50')!.usesCocoaPods, isFalse);
  });

  test('compileSdk 37 only from 3.47', () {
    expect(FlutterRelease.find('3.44')!.needsCompileSdk37, isFalse);
    expect(FlutterRelease.find('3.47')!.needsCompileSdk37, isTrue);
  });

  test('table is newest first', () {
    final versions = FlutterRelease.supported.map((r) => r.version).toList();
    int minor(String v) => int.parse(v.split('.')[1]);
    for (var i = 1; i < versions.length; i++) {
      expect(minor(versions[i - 1]), greaterThan(minor(versions[i])));
    }
  });

  // The CLI keeps a copy of the table; they must agree.
  final cliTable = File(p.join(
    '..', '..', '..', 'flutter_bunny_cli', 'lib', 'src', 'flutter',
    'flutter_releases.dart',
  ));
  test(
    'matches the CLI release table',
    () {
      final cli = RegExp(r"FlutterRelease\('([\d.]+)', '([\d.]+)'")
          .allMatches(cliTable.readAsStringSync())
          .map((m) => '${m[1]}/${m[2]}')
          .toList();
      final here =
          FlutterRelease.supported.map((r) => '${r.version}/${r.dartVersion}');
      expect(cli, here.toList());
    },
    skip: cliTable.existsSync()
        ? false
        : 'flutter_bunny_cli is not checked out next to this repo',
  );
}
