import 'dart:io';

import 'package:mason/mason.dart';

import 'flutter_release.dart';

/// Generated code uses the newest API names; this rewrites the few that
/// older supported Flutter releases don't have yet.
void adaptToFlutterVersion({
  required String projectName,
  required FlutterRelease release,
}) {
  if (release.hasActiveThumbColor) return;
  final lib = Directory('$projectName/lib');
  if (!lib.existsSync()) return;
  for (final file in lib.listSync(recursive: true).whereType<File>()) {
    if (!file.path.endsWith('.dart')) continue;
    final content = file.readAsStringSync();
    if (!content.contains('activeThumbColor:')) continue;
    file.writeAsStringSync(
      content.replaceAll('activeThumbColor:', 'activeColor:'),
    );
  }
}

/// Flutter 3.47 moved Material and Cupertino out of the framework into the
/// `material_ui` and `cupertino_ui` packages and deprecated
/// `package:flutter/material.dart`. Generated code is written against the
/// framework libraries; this pass, run last, moves the app over on 3.47+.
///
/// GetX apps stay on `package:flutter/material.dart`: GetMaterialApp (from
/// package:get) is built on the framework's MaterialApp, so material_ui
/// widgets below it would not see the app's theme or localizations.
void migrateToMaterialUi(
  HookContext context, {
  required String projectName,
  required FlutterRelease release,
  required String stateManagement,
}) {
  if (!release.usesMaterialUi) return;

  final files = [
    for (final dir in ['lib', 'test', 'integration_test', 'patrol_test'])
      if (Directory('$projectName/$dir').existsSync())
        ...Directory('$projectName/$dir')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) =>
                f.path.endsWith('.dart') &&
                !f.path.endsWith('.g.dart') &&
                !f.path.contains('/generated/')),
  ];

  if (stateManagement == 'GetX') {
    _keepFrameworkMaterial(files);
    context.logger.info(
      'Kept package:flutter/material.dart: GetMaterialApp does not support '
      'material_ui yet',
    );
    return;
  }

  var usesCupertino = false;
  for (final file in files) {
    final original = file.readAsStringSync();
    var content = original
        .replaceAll(
          "import 'package:flutter/material.dart';",
          "import 'package:material_ui/material_ui.dart';",
        )
        // The app's own delegates plus material_ui's (Material, Cupertino
        // and widgets). gen-l10n's list still names the framework classes.
        .replaceAll(
          'AppLocalizations.localizationsDelegates',
          'Localization.localizationDelegates',
        );
    if (content.contains("import 'package:flutter/cupertino.dart';")) {
      usesCupertino = true;
      content = content.replaceAll(
        "import 'package:flutter/cupertino.dart';",
        "import 'package:cupertino_ui/cupertino_ui.dart';",
      );
    }
    // material_ui exports the localization classes; the framework's
    // flutter_localizations copies would be ambiguous.
    if (content.contains('package:material_ui/material_ui.dart') &&
        !content.contains('GlobalWidgetsLocalizations')) {
      content = content.replaceAll(
        RegExp(r"import 'package:flutter_localizations/flutter_localizations\.dart';\n"),
        '',
      );
    }
    if (content.contains('Localization.localizationDelegates') &&
        !content.contains('class Localization') &&
        !content.contains('core/localization/localization.dart')) {
      content = content.replaceFirst(
        RegExp(r"^import 'package:material_ui/material_ui\.dart';\n", multiLine: true),
        "import 'package:material_ui/material_ui.dart';\n"
        "import 'package:$projectName/core/localization/localization.dart';\n",
      );
    }
    if (content != original) file.writeAsStringSync(content);
  }

  final pubspec = File('$projectName/pubspec.yaml');
  if (pubspec.existsSync()) {
    var content = pubspec.readAsStringSync();
    final deps = [
      if (!content.contains('  material_ui:')) '  material_ui: ^1.11.0',
      if (usesCupertino && !content.contains('  cupertino_ui:'))
        '  cupertino_ui: ^1.0.0',
    ];
    if (deps.isNotEmpty) {
      content = content.replaceFirstMapped(
        RegExp(r'^dependencies:\s*\n', multiLine: true),
        (m) => '${m[0]}${deps.join('\n')}\n',
      );
      pubspec.writeAsStringSync(content);
    }
  }
  context.logger.info('Using material_ui (Flutter ${release.minorLine})');
}

/// Marks the framework Material imports and localization delegates GetX
/// apps keep as intentional.
void _keepFrameworkMaterial(List<File> files) {
  for (final file in files) {
    final original = file.readAsStringSync();
    final content = original
        .replaceAll(
          "import 'package:flutter/material.dart';\n",
          '// GetMaterialApp is built on the framework Material library.\n'
              '// ignore: deprecated_member_use\n'
              "import 'package:flutter/material.dart';\n",
        )
        .replaceAllMapped(
          RegExp(r'^(\s*)(\.\.\.GlobalMaterialLocalizations\.delegates,)$',
              multiLine: true),
          (m) => '${m[1]}// ignore: deprecated_member_use\n${m[1]}${m[2]}',
        );
    if (content != original) file.writeAsStringSync(content);
  }
}
