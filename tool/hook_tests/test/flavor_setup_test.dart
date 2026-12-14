import 'dart:convert';
import 'dart:io';

import 'package:flutter_bunny_cli/flavor_setup.dart';
import 'package:flutter_bunny_cli/flutter_release.dart';
import 'package:flutter_bunny_cli/native_setup.dart';
import 'package:flutter_bunny_cli/testing/patrol_ios.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

const _name = 'demo_app';
const _bundleId = 'com.example.demo_app';

void main() {
  group('parseFlavors', () {
    test('no flavors', () {
      for (final value in [null, '', 'none', ' , ', <String>[]]) {
        expect(parseFlavors(value, 'Demo'), isEmpty, reason: '$value');
      }
    });

    test('prod is production and keeps the app name', () {
      final flavors = parseFlavors('dev,staging,prod', 'Demo App');
      expect(flavors.map((f) => f.name), ['dev', 'staging', 'prod']);
      expect(flavors.map((f) => f.isProduction), [false, false, true]);
      expect(flavors.map((f) => f.displayName),
          ['Demo App Dev', 'Demo App Staging', 'Demo App']);
      expect(flavors.map((f) => f.idSuffix), ['.dev', '.staging', '']);
    });

    test('production is the last flavor when none is named prod', () {
      final flavors = parseFlavors('dev,qa,uat', 'Demo');
      expect(flavors.where((f) => f.isProduction).single.name, 'uat');
    });

    test('production and live are production names', () {
      expect(parseFlavors('production,dev', 'D').first.isProduction, isTrue);
      expect(parseFlavors('live,dev', 'D').first.isProduction, isTrue);
    });

    test('trims, lowercases and drops duplicates; accepts a list', () {
      expect(parseFlavors(' Dev , PROD,dev', 'D').map((f) => f.name),
          ['dev', 'prod']);
      expect(parseFlavors(['dev', 'prod'], 'D').map((f) => f.name),
          ['dev', 'prod']);
    });

    test('rejects reserved and invalid names', () {
      for (final bad in ['test', 'debug', 'release', 'main', 'runner',
          'androidTest', '1dev', 'my-env', 'my_env']) {
        expect(() => parseFlavors('dev,$bad', 'D'), throwsArgumentError,
            reason: bad);
      }
    });
  });

  group('setupFlavors on a flutter create project', () {
    late Directory fixture;
    late FlutterRelease release;
    late Directory root;
    late Directory project;

    setUpAll(() {
      fixture = Directory.systemTemp.createTempSync('bunny_fixture_');
      final command = flutterCommand.split(' ');
      final version = Process.runSync(
        command.first,
        [...command.skip(1), '--version', '--machine'],
        runInShell: true,
      ).stdout.toString();
      release = FlutterRelease.find(
        RegExp(r'"frameworkVersion"\s*:\s*"([^"]+)"').firstMatch(version)![1],
      )!;
      inDirectory(fixture, () {
        final context = fakeContext();
        createNativeProject(context,
            projectName: _name,
            bundleIdentifier: _bundleId,
            flutterCommand: flutterCommand,
            description: 'Demo');
        patchNativeProject(context,
            projectName: _name,
            bundleIdentifier: _bundleId,
            displayName: 'Demo App',
            release: release,
            modules: const ['Network Layer']);
        // What the brick and pubspec configurator write.
        File('$_name/lib/main.dart').writeAsStringSync('''
import 'package:flutter_dotenv/flutter_dotenv.dart';

Future<void> main() async {
  await dotenv.load(fileName: ".env");
}
''');
        File('$_name/pubspec.yaml').writeAsStringSync('''
name: $_name

flutter:
  uses-material-design: true
  assets:
    - .env
''');
      });
    });

    tearDownAll(() => fixture.deleteSync(recursive: true));

    setUp(() {
      root = Directory.systemTemp.createTempSync('bunny_flavors_');
      project = Directory(p.join(root.path, _name));
      copyDirectory(Directory(p.join(fixture.path, _name)), project);
    });

    tearDown(() => root.deleteSync(recursive: true));

    void apply(String flavors, {bool cocoaPods = false}) {
      inDirectory(root, () {
        setupFlavors(fakeContext(),
            projectName: _name,
            bundleIdentifier: _bundleId,
            appDisplayName: 'Demo App',
            flavors: parseFlavors(flavors, 'Demo App'),
            usesCocoaPods: cocoaPods);
      });
    }

    String read(String path) =>
        File(p.join(project.path, path)).readAsStringSync();

    test('no flavors leaves the project unchanged', () {
      final before = snapshot(project);
      apply('');
      expect(snapshot(project), equals(before));
    });

    test('Android: productFlavors before buildTypes, app name per flavor', () {
      apply('dev,staging,prod');
      final gradle = read('android/app/build.gradle.kts');
      expect(gradle, contains('flavorDimensions += "environment"'));
      expect(gradle, contains('resValues = true'));
      for (final name in ['dev', 'staging', 'prod']) {
        expect(gradle, contains('create("$name")'));
      }
      expect(gradle, contains('applicationIdSuffix = ".dev"'));
      expect(gradle, contains('applicationIdSuffix = ".staging"'));
      expect(RegExp('applicationIdSuffix').allMatches(gradle), hasLength(2));
      expect(gradle,
          contains('resValue("string", "app_name", "Demo App Staging")'));
      expect(gradle.indexOf('productFlavors'),
          lessThan(gradle.indexOf('buildTypes')));
      expect(read('android/app/src/main/AndroidManifest.xml'),
          contains('android:label="@string/app_name"'));
    });

    test('iOS: build configurations, bundle IDs and a scheme per flavor', () {
      final before = read('ios/Runner.xcodeproj/project.pbxproj');
      final baseConfigs =
          'isa = XCBuildConfiguration;'.allMatches(before).length;
      apply('dev,prod');
      final pbxproj = read('ios/Runner.xcodeproj/project.pbxproj');

      expect('isa = XCBuildConfiguration;'.allMatches(pbxproj),
          hasLength(baseConfigs * 3));
      for (final config in ['Debug', 'Release', 'Profile']) {
        for (final flavor in ['dev', 'prod']) {
          expect(pbxproj, contains('name = "$config-$flavor";'));
        }
      }
      expect(pbxproj, contains('PRODUCT_BUNDLE_IDENTIFIER = $_bundleId.dev;'));
      expect(pbxproj, contains('PRODUCT_BUNDLE_IDENTIFIER = $_bundleId;'));
      expect(pbxproj, contains('FLAVOR_APP_NAME = "Demo App Dev";'));

      // Every new configuration is listed in its configuration list.
      final ids = RegExp(r'\t\t([0-9A-F]{24}) /\* \w+-(dev|prod) \*/ = \{')
          .allMatches(pbxproj)
          .map((m) => m[1]!);
      expect(ids, isNotEmpty);
      for (final id in ids) {
        expect(RegExp(id).allMatches(pbxproj).length, 2, reason: id);
      }

      if (Platform.isMacOS) {
        final file = p.join(project.path, 'ios/Runner.xcodeproj/project.pbxproj');
        final lint = Process.runSync('plutil', ['-lint', file]);
        expect(lint.exitCode, 0, reason: '${lint.stdout}${lint.stderr}');
      }

      final schemes = 'ios/Runner.xcodeproj/xcshareddata/xcschemes';
      expect(read('$schemes/dev.xcscheme'),
          contains('buildConfiguration = "Debug-dev"'));
      expect(read('$schemes/prod.xcscheme'),
          contains('buildConfiguration = "Release-prod"'));
      expect(read('ios/Runner/Info.plist'), contains(r'$(FLAVOR_APP_NAME)'));
    });

    test('Dart: AppConfig, .env per flavor, main loads it', () {
      apply('dev,staging,prod');
      final config = read('lib/core/config/app_config.dart');
      expect(config, contains('enum Flavor'));
      expect(config, contains("appFlavor ?? 'dev'"));
      expect(config, contains("Flavor.staging => 'Demo App Staging'"));
      expect(config, contains('flavor == Flavor.prod'));

      expect(read('.env.dev'), contains('FLAVOR=dev'));
      expect(read('.env.prod'), contains('# API_BASE_URL=https://api.example.com'));

      final main = read('lib/main.dart');
      expect(main, contains('dotenv.load(fileName: AppConfig.current.envFile)'));
      expect(main, contains('package:$_name/core/config/app_config.dart'));
    });

    test('pubspec: default flavor, env assets, flutter_gen exclude', () {
      apply('dev,prod');
      final pubspec = read('pubspec.yaml');
      expect(pubspec, contains('flutter:\n  default-flavor: dev'));
      expect(pubspec, contains('    - .env\n    - .env.dev\n    - .env.prod'));
      expect(pubspec, contains('flutter_gen:\n  assets:\n    exclude:\n      - .env*'));
    });

    test('VS Code launch configuration per flavor', () {
      apply('dev,prod');
      final launch = jsonDecode(read('.vscode/launch.json')) as Map;
      expect((launch['configurations'] as List).map((c) => (c as Map)['args']),
          [['--flavor', 'dev'], ['--flavor', 'prod']]);
    });

    test('running twice changes nothing more', () {
      apply('dev,prod');
      final once = snapshot(project);
      apply('dev,prod');
      final twice = snapshot(project);
      expect(twice.keys, unorderedEquals(once.keys));
      for (final path in once.keys) {
        expect(twice[path], once[path], reason: '\$path changed');
      }
    });

    test('Patrol RunnerUITests target with a configuration per flavor', () {
      apply('dev,prod');
      final ok = inDirectory(root, () =>
          addPatrolUiTestTarget(_name, bundleIdentifier: _bundleId));
      expect(ok, isTrue);

      final pbxproj = read('ios/Runner.xcodeproj/project.pbxproj');
      expect(pbxproj, contains('productType = "com.apple.product-type.bundle.ui-testing";'));
      expect(pbxproj, contains('PRODUCT_BUNDLE_IDENTIFIER = $_bundleId.RunnerUITests;'));
      expect(pbxproj, contains('ENABLE_USER_SCRIPT_SANDBOXING = NO;'));
      expect(pbxproj, contains('xcode_backend.sh\\" embed_and_thin'));
      expect(pbxproj, contains('name = "Debug-dev";'));
      final uiConfigs = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = [^;]+\.RunnerUITests;')
          .allMatches(pbxproj)
          .length;
      expect(uiConfigs, 9); // Debug/Release/Profile x (base, dev, prod)

      if (Platform.isMacOS) {
        final path = p.join(project.path, 'ios/Runner.xcodeproj');
        final lint = Process.runSync('plutil', ['-lint', '$path/project.pbxproj']);
        expect(lint.exitCode, 0, reason: '${lint.stdout}');
      }

      for (final scheme in ['Runner', 'dev', 'prod']) {
        final xml = read('ios/Runner.xcodeproj/xcshareddata/xcschemes/$scheme.xcscheme');
        expect(xml, contains('BlueprintName = "RunnerUITests"'), reason: scheme);
        expect(xml, contains('parallelizable = "NO"'), reason: scheme);
      }

      // Running again changes nothing.
      final once = snapshot(project);
      inDirectory(root, () =>
          addPatrolUiTestTarget(_name, bundleIdentifier: _bundleId));
      expect(snapshot(project), once);
    });

    test('Patrol RunnerUITests inherits pods with CocoaPods', () {
      apply('dev,prod', cocoaPods: true);
      inDirectory(root, () =>
          addPatrolUiTestTarget(_name, bundleIdentifier: _bundleId));
      expect(read('ios/Podfile'),
          contains("  target 'RunnerUITests' do\n    inherit! :complete\n  end\n"));
    });

    test('Podfile maps flavor configurations only with CocoaPods', () {
      apply('dev,prod');
      expect(File(p.join(project.path, 'ios/Podfile')).existsSync(), isFalse);

      apply('dev,prod', cocoaPods: true);
      final podfile = read('ios/Podfile');
      expect(podfile, contains("platform :ios, '15.0'"));
      expect(podfile, contains("'Debug-dev' => :debug,"));
      expect(podfile, contains("'Release-prod' => :release,"));
    });
  },
      skip: flutterAvailable
          ? false
          : 'needs Flutter (set BUNNY_FLUTTER to choose one)',
      timeout: const Timeout(Duration(minutes: 3)));
}
