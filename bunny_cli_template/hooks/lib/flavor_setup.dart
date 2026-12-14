import 'dart:io';
import 'dart:math';

import 'package:mason/mason.dart';

import 'native_setup.dart';

/// One build flavor, e.g. `dev` with app ID suffix `.dev`.
class Flavor {
  const Flavor({
    required this.name,
    required this.displayName,
    required this.isProduction,
  });

  final String name;
  final String displayName;
  final bool isProduction;

  /// `.dev` for non-production flavors, empty for production.
  String get idSuffix => isProduction ? '' : '.$name';

  String get className => name[0].toUpperCase() + name.substring(1);
}

const _productionNames = {'prod', 'production', 'live'};
const _reservedNames = {
  'main', 'test', 'androidtest', 'debug', 'release', 'profile', 'runner',
};

/// Parses the `flavors` brick variable (`dev,staging,prod`, or a list).
/// Returns an empty list when flavors are off.
List<Flavor> parseFlavors(Object? value, String appDisplayName) {
  final names = (value is List ? value.map((e) => '$e') : '$value'.split(','))
      .map((name) => name.trim().toLowerCase())
      .where((name) => name.isNotEmpty && name != 'null' && name != 'none')
      .toSet()
      .toList();
  if (names.isEmpty) return const [];

  for (final name in names) {
    if (!RegExp(r'^[a-z][a-z0-9]*$').hasMatch(name) ||
        _reservedNames.contains(name)) {
      throw ArgumentError(
        'Invalid flavor name "$name": use lowercase letters and digits, '
        'starting with a letter, and not ${_reservedNames.join('/')}.',
      );
    }
  }

  // Production is a name like `prod`, otherwise the last flavor.
  final production = names.firstWhere(
    _productionNames.contains,
    orElse: () => names.last,
  );

  return [
    for (final name in names)
      Flavor(
        name: name,
        isProduction: name == production,
        displayName: name == production
            ? appDisplayName
            : '$appDisplayName ${name[0].toUpperCase()}${name.substring(1)}',
      ),
  ];
}

/// Adds the flavors to Android, iOS and the Dart app. The first flavor is the
/// default, so `flutter run` without `--flavor` keeps working.
void setupFlavors(
  HookContext context, {
  required String projectName,
  required String bundleIdentifier,
  required String appDisplayName,
  required List<Flavor> flavors,
  required bool usesCocoaPods,
}) {
  if (flavors.isEmpty) return;

  _android(context, projectName, flavors);
  _ios(context, projectName, bundleIdentifier, appDisplayName, flavors);
  if (usesCocoaPods) {
    writePodfile(projectName, flavors: [for (final f in flavors) f.name]);
  }
  _dart(projectName, flavors);
  _pubspec(projectName, flavors);
  _vscode(projectName, flavors);

  context.logger.success(
    'Added flavors: ${flavors.map((f) => f.name).join(', ')} '
    '(default: ${flavors.first.name})',
  );
}

// ---------------------------------------------------------------- Android --

void _android(HookContext context, String projectName, List<Flavor> flavors) {
  final gradle = File('$projectName/android/app/build.gradle.kts');
  if (!gradle.existsSync()) {
    context.logger.warn(
      'android/app/build.gradle.kts not found; add productFlavors by hand.',
    );
    return;
  }

  var content = gradle.readAsStringSync();
  if (!content.contains('productFlavors')) {
    final flavorBlocks = flavors.map((flavor) {
      final suffix = flavor.idSuffix.isEmpty
          ? ''
          : '            applicationIdSuffix = "${flavor.idSuffix}"\n';
      return '        create("${flavor.name}") {\n'
          '            dimension = "environment"\n'
          '$suffix'
          '            resValue("string", "app_name", "${_escape(flavor.displayName)}")\n'
          '        }';
    }).join('\n');

    final block = '    buildFeatures {\n'
        '        resValues = true\n'
        '    }\n\n'
        '    flavorDimensions += "environment"\n'
        '    productFlavors {\n'
        '$flavorBlocks\n'
        '    }\n\n';

    final anchor = RegExp(r'^    buildTypes\s*\{', multiLine: true);
    final match = anchor.firstMatch(content);
    if (match == null) {
      context.logger.warn('Could not find buildTypes in build.gradle.kts');
      return;
    }
    content = content.replaceRange(match.start, match.start, block);
    gradle.writeAsStringSync(content);
  }

  final manifest = File('$projectName/android/app/src/main/AndroidManifest.xml');
  if (manifest.existsSync()) {
    manifest.writeAsStringSync(
      manifest.readAsStringSync().replaceFirst(
            RegExp(r'android:label="[^"]*"'),
            'android:label="@string/app_name"',
          ),
    );
  }
}

// -------------------------------------------------------------------- iOS --

void _ios(
  HookContext context,
  String projectName,
  String bundleIdentifier,
  String appDisplayName,
  List<Flavor> flavors,
) {
  final pbxproj = File('$projectName/ios/Runner.xcodeproj/project.pbxproj');
  if (!pbxproj.existsSync()) return;

  var content = pbxproj.readAsStringSync();
  if (!content.contains('-${flavors.first.name} */')) {
    content = _addBuildConfigurations(
      content,
      bundleIdentifier: bundleIdentifier,
      appDisplayName: appDisplayName,
      flavors: flavors,
    );
    pbxproj.writeAsStringSync(content);
  }

  // Flutter looks for a scheme named after the flavor.
  final schemes = Directory('$projectName/ios/Runner.xcodeproj/xcshareddata/xcschemes');
  final runner = File('${schemes.path}/Runner.xcscheme');
  if (runner.existsSync()) {
    final template = runner.readAsStringSync();
    for (final flavor in flavors) {
      final scheme = template.replaceAllMapped(
        RegExp(r'buildConfiguration = "(Debug|Release|Profile)"'),
        (m) => 'buildConfiguration = "${m[1]}-${flavor.name}"',
      );
      File('${schemes.path}/${flavor.name}.xcscheme').writeAsStringSync(scheme);
    }
  }

  final plist = File('$projectName/ios/Runner/Info.plist');
  if (plist.existsSync()) {
    plist.writeAsStringSync(
      plist.readAsStringSync().replaceFirstMapped(
            RegExp(r'(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)'),
            (m) => '${m[1]}\$(FLAVOR_APP_NAME)${m[2]}',
          ),
    );
  }
}

/// Duplicates every Debug/Release/Profile build configuration as
/// `<Config>-<flavor>`, with the flavor's bundle ID and display name, and adds
/// them to their configuration lists.
String _addBuildConfigurations(
  String content, {
  required String bundleIdentifier,
  required String appDisplayName,
  required List<Flavor> flavors,
}) {
  final random = Random(content.length);
  final usedIds = RegExp(r'\b[0-9A-F]{24}\b')
      .allMatches(content)
      .map((m) => m[0]!)
      .toSet();
  String newId() {
    while (true) {
      final id = List.generate(24, (_) => '0123456789ABCDEF'[random.nextInt(16)])
          .join();
      if (usedIds.add(id)) return id;
    }
  }

  final blockPattern = RegExp(
    r'\t\t([0-9A-F]{24}) /\* (Debug|Release|Profile) \*/ = \{\n'
    r'\t\t\tisa = XCBuildConfiguration;\n.*?\n\t\t\};\n',
    dotAll: true,
  );

  final newListEntries = <String, List<String>>{}; // original id -> lines

  content = content.replaceAllMapped(blockPattern, (match) {
    final original = match[0]!;
    final id = match[1]!;
    final config = match[2]!;
    final isApp = original.contains('PRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier;');

    // The base configurations show the app's normal name.
    var result = isApp
        ? _addSetting(original, 'FLAVOR_APP_NAME', appDisplayName)
        : original;

    for (final flavor in flavors) {
      final flavorId = newId();
      final name = '$config-${flavor.name}';
      var block = original
          .replaceFirst('$id /* $config */', '$flavorId /* $name */')
          .replaceFirst('name = $config;', 'name = "$name";')
          .replaceAll(
            'PRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier;',
            'PRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier${flavor.idSuffix};',
          )
          .replaceAll(
            'PRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier.RunnerTests;',
            'PRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier${flavor.idSuffix}.RunnerTests;',
          );
      if (isApp) {
        block = _addSetting(block, 'FLAVOR_APP_NAME', flavor.displayName);
      }
      result += block;
      newListEntries
          .putIfAbsent(id, () => [])
          .add('\t\t\t\t$flavorId /* $name */,\n');
    }
    return result;
  });

  for (final entry in newListEntries.entries) {
    content = content.replaceFirstMapped(
      RegExp('(\\t\\t\\t\\t${entry.key} /\\* \\w+ \\*/,\\n)'),
      (m) => '${m[1]}${entry.value.join()}',
    );
  }
  return content;
}

String _addSetting(String block, String key, String value) => block.replaceFirst(
      '\t\t\tbuildSettings = {\n',
      '\t\t\tbuildSettings = {\n\t\t\t\t$key = "${_escape(value)}";\n',
    );

// ------------------------------------------------------------------- Dart --

void _dart(String projectName, List<Flavor> flavors) {
  final defaultFlavor = flavors.first;
  final enumValues = flavors.map((f) => '  ${f.name}').join(',\n');
  final cases = flavors
      .map((f) => "      Flavor.${f.name} => '${_dartEscape(f.displayName)}',")
      .join('\n');

  _write('$projectName/lib/core/config/app_config.dart', '''
import 'package:flutter/services.dart';

/// Build flavors. Run one with `flutter run --flavor <name>`; without
/// `--flavor`, Flutter uses the `default-flavor` from pubspec.yaml
/// (${defaultFlavor.name}).
enum Flavor {
$enumValues;

  /// The flavor this build was made with.
  static Flavor get current {
    final name = appFlavor ?? '${defaultFlavor.name}';
    return Flavor.values.firstWhere(
      (flavor) => flavor.name == name,
      orElse: () => Flavor.${defaultFlavor.name},
    );
  }
}

/// Per-flavor settings. Values that differ between environments, such as
/// API URLs and keys, live in `.env.<flavor>`.
class AppConfig {
  const AppConfig._(this.flavor);

  static final AppConfig current = AppConfig._(Flavor.current);

  final Flavor flavor;

  String get appName => switch (flavor) {
$cases
      };

  bool get isProduction => flavor == Flavor.${flavors.firstWhere((f) => f.isProduction).name};

  /// The dotenv file for this flavor, loaded in `main()`.
  String get envFile => '.env.\${flavor.name}';
}
''');

  // One .env per flavor, seeded from the base .env.
  for (final flavor in flavors) {
    final file = File('$projectName/.env.${flavor.name}');
    if (file.existsSync()) continue;
    file.writeAsStringSync(
      'APP_NAME=${flavor.displayName}\n'
      'FLAVOR=${flavor.name}\n'
      '# Base URL for the network layer (overrides the default in api_constants.dart)\n'
      '# API_BASE_URL=https://${flavor.isProduction ? '' : '${flavor.name}.'}api.example.com\n',
    );
  }

  // main() loads the flavor's .env instead of the shared one.
  final main = File('$projectName/lib/main.dart');
  if (main.existsSync()) {
    var content = main.readAsStringSync();
    final load = RegExp(r'''dotenv\.load\(fileName:\s*["']\.env["']\)''');
    if (load.hasMatch(content)) {
      content = content.replaceFirst(
        load,
        'dotenv.load(fileName: AppConfig.current.envFile)',
      );
      content = "import 'package:$projectName/core/config/app_config.dart';\n$content";
      main.writeAsStringSync(content);
    }
  }
}

void _pubspec(String projectName, List<Flavor> flavors) {
  final file = File('$projectName/pubspec.yaml');
  if (!file.existsSync()) return;
  var content = file.readAsStringSync();

  // Bundle each flavor's .env.
  final envAssets = flavors
      .map((f) => '    - .env.${f.name}')
      .where((line) => !RegExp('^${RegExp.escape(line)}\$', multiLine: true)
          .hasMatch(content))
      .join('\n');
  if (envAssets.isNotEmpty &&
      RegExp(r'^    - \.env$', multiLine: true).hasMatch(content)) {
    content = content.replaceFirst(
      RegExp(r'^    - \.env$', multiLine: true),
      '    - .env\n$envAssets',
    );
  }

  // `flutter run` without --flavor uses the first flavor.
  if (!content.contains('default-flavor:')) {
    content = content.replaceFirst(
      RegExp(r'^flutter:\s*$', multiLine: true),
      'flutter:\n  default-flavor: ${flavors.first.name}',
    );
  }
  // Per-flavor .env files would all map to the same flutter_gen name.
  if (!RegExp(r'^flutter_gen:', multiLine: true).hasMatch(content)) {
    content = '${content.trimRight()}\n\n'
        'flutter_gen:\n'
        '  assets:\n'
        '    exclude:\n'
        '      - .env*\n';
  }
  file.writeAsStringSync(content);
}

void _vscode(String projectName, List<Flavor> flavors) {
  final file = File('$projectName/.vscode/launch.json');
  if (file.existsSync()) return;
  final configurations = flavors.map((flavor) => '''
    {
      "name": "${flavor.name}",
      "request": "launch",
      "type": "dart",
      "program": "lib/main.dart",
      "args": ["--flavor", "${flavor.name}"]
    }''').join(',\n');
  _write(file.path, '{\n  "version": "0.2.0",\n  "configurations": [\n$configurations\n  ]\n}\n');
}

void _write(String path, String content) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

String _escape(String value) =>
    value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');

String _dartEscape(String value) =>
    value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
