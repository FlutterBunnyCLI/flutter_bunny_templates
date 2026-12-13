import 'dart:io';

import 'package:mason/mason.dart';

import 'flutter_release.dart';

/// Creates `android/` and `ios/` with the chosen Flutter SDK's own
/// `flutter create`, so native files always match that version.
///
/// [flutterCommand] is how to run Flutter, for example `flutter` or
/// `fvm spawn 3.38.10`. Bunny's icons, splash screen and styles are written
/// over the result by the brick afterwards.
void createNativeProject(
  HookContext context, {
  required String projectName,
  required String bundleIdentifier,
  required String flutterCommand,
  required String description,
}) {
  final projectDir = Directory(projectName);
  if (Directory('$projectName/android').existsSync() &&
      Directory('$projectName/ios').existsSync()) {
    context.logger.info('Native folders already exist, skipping flutter create');
    return;
  }

  final command = flutterCommand.trim().split(RegExp(r'\s+'));
  final org = _orgFrom(bundleIdentifier);
  final progress = context.logger.progress(
    'Creating native project with `${command.join(' ')} create`',
  );

  final result = Process.runSync(
    command.first,
    [
      ...command.skip(1),
      'create',
      '--no-pub',
      '--org',
      org,
      '--project-name',
      projectName,
      '--description',
      description,
      '--platforms',
      'android,ios',
      projectDir.path,
    ],
    runInShell: true,
  );

  if (result.exitCode != 0) {
    progress.fail('flutter create failed');
    throw Exception(
      '`${command.join(' ')} create` failed (exit ${result.exitCode}):\n'
      '${result.stderr}\n${result.stdout}',
    );
  }
  progress.complete('Native project created');

  // Bunny writes its own entry point and tests.
  for (final path in ['lib/main.dart', 'test/widget_test.dart']) {
    final file = File('$projectName/$path');
    if (file.existsSync()) file.deleteSync();
  }
}

/// Applies Bunny's native changes on top of the `flutter create` output.
void patchNativeProject(
  HookContext context, {
  required String projectName,
  required String bundleIdentifier,
  required String displayName,
  required FlutterRelease release,
  required List<dynamic> modules,
}) {
  final hasPush = modules.contains('Push Notification');
  final usesNetwork =
      modules.contains('Network Layer') || hasPush;

  _patchAndroidManifest(
    projectName,
    displayName: displayName,
    permissions: [
      if (usesNetwork) 'android.permission.INTERNET',
      if (hasPush) ...[
        'android.permission.POST_NOTIFICATIONS',
        'android.permission.VIBRATE',
        'android.permission.WAKE_LOCK',
        'android.permission.RECEIVE_BOOT_COMPLETED',
      ],
    ],
  );

  _patchGradle(
    projectName,
    bundleIdentifier: bundleIdentifier,
    desugaring: hasPush,
    compileSdk37: hasPush && release.needsCompileSdk37,
  );
  _patchMainActivity(projectName, bundleIdentifier);

  _patchXcodeProject(
    projectName,
    bundleIdentifier: bundleIdentifier,
    // Firebase 5.x needs iOS 15.
    minIos: hasPush ? '15.0' : null,
  );
  _patchInfoPlist(projectName, displayName: displayName);

  context.logger.success('Applied Bunny native configuration');
}

/// Reads the Flutter version that [flutterCommand] runs, e.g. `3.38.10`.
String? detectFlutterVersion(String flutterCommand) {
  final command = flutterCommand.trim().split(RegExp(r'\s+'));
  try {
    final result = Process.runSync(
      command.first,
      [...command.skip(1), '--version', '--machine'],
      runInShell: true,
    );
    if (result.exitCode != 0) return null;
    final match = RegExp(r'"frameworkVersion"\s*:\s*"([^"]+)"')
        .firstMatch(result.stdout.toString());
    return match?.group(1);
  } on ProcessException {
    return null;
  }
}

String _orgFrom(String bundleIdentifier) {
  final parts = bundleIdentifier.split('.');
  return parts.length > 1
      ? parts.take(parts.length - 1).join('.')
      : 'com.example';
}

void _patchAndroidManifest(
  String projectName, {
  required String displayName,
  required List<String> permissions,
}) {
  final file = File('$projectName/android/app/src/main/AndroidManifest.xml');
  if (!file.existsSync()) return;
  var content = file.readAsStringSync();

  content = content.replaceFirst(
    RegExp(r'android:label="[^"]*"'),
    'android:label="${_xmlEscape(displayName)}"',
  );

  final missing = permissions
      .where((permission) => !content.contains('"$permission"'))
      .map((permission) => '    <uses-permission android:name="$permission"/>')
      .join('\n');
  if (missing.isNotEmpty) {
    content = content.replaceFirstMapped(
      RegExp(r'<manifest[^>]*>'),
      (match) => '${match[0]}\n$missing',
    );
  }
  file.writeAsStringSync(content);
}

void _patchGradle(
  String projectName, {
  required String bundleIdentifier,
  required bool desugaring,
  required bool compileSdk37,
}) {
  final kts = File('$projectName/android/app/build.gradle.kts');
  final groovy = File('$projectName/android/app/build.gradle');
  final isKotlin = kts.existsSync();
  final file = isKotlin ? kts : groovy;
  if (!file.existsSync()) return;

  var content = file.readAsStringSync();

  content = content
      .replaceFirst(
        RegExp(r'namespace\s*=?\s*"[^"]*"'),
        'namespace = "$bundleIdentifier"',
      )
      .replaceFirst(
        RegExp(r'applicationId\s*=?\s*"[^"]*"'),
        'applicationId = "$bundleIdentifier"',
      );

  if (compileSdk37) {
    content = content.replaceFirst(
      RegExp(r'compileSdk\s*=\s*flutter\.compileSdkVersion'),
      isKotlin
          ? '// androidx.core 1.19+ (flutter_local_notifications 23) needs SDK 37.\n'
              '    compileSdk = maxOf(flutter.compileSdkVersion, 37)'
          : 'compileSdk = Math.max(flutter.compileSdkVersion, 37)',
    );
  }

  if (desugaring && !content.contains('CoreLibraryDesugaring')) {
    content = content.replaceFirst(
      RegExp(r'compileOptions\s*\{'),
      isKotlin
          ? 'compileOptions {\n'
              '        // Required by flutter_local_notifications.\n'
              '        isCoreLibraryDesugaringEnabled = true'
          : 'compileOptions {\n        coreLibraryDesugaringEnabled true',
    );
    content += isKotlin
        ? '\ndependencies {\n'
            '    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n'
            '}\n'
        : '\ndependencies {\n'
            "    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n"
            '}\n';
  }

  file.writeAsStringSync(content);
}

/// `flutter create` puts MainActivity in `<org>.<project_name>`; move its
/// package to the bundle identifier so it matches the Gradle namespace.
void _patchMainActivity(String projectName, String bundleIdentifier) {
  final kotlinDir = Directory('$projectName/android/app/src/main/kotlin');
  if (!kotlinDir.existsSync()) return;

  for (final entity in kotlinDir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('MainActivity.kt')) continue;
    final content = entity.readAsStringSync().replaceFirst(
          RegExp(r'^package\s+\S+', multiLine: true),
          'package $bundleIdentifier',
        );

    final target = File(
      '${kotlinDir.path}/${bundleIdentifier.replaceAll('.', '/')}/MainActivity.kt',
    );
    target.parent.createSync(recursive: true);
    target.writeAsStringSync(content);
    if (target.absolute.path != entity.absolute.path) {
      entity.deleteSync();
      _deleteEmptyParents(entity.parent, stopAt: kotlinDir);
    }
    return;
  }
}

void _deleteEmptyParents(Directory dir, {required Directory stopAt}) {
  var current = dir;
  while (current.absolute.path != stopAt.absolute.path &&
      current.existsSync() &&
      current.listSync().isEmpty) {
    current.deleteSync();
    current = current.parent;
  }
}

void _patchXcodeProject(
  String projectName, {
  required String bundleIdentifier,
  String? minIos,
}) {
  final file = File('$projectName/ios/Runner.xcodeproj/project.pbxproj');
  if (!file.existsSync()) return;
  var content = file.readAsStringSync();

  content = content.replaceAllMapped(
    RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);'),
    (match) => match[1]!.trim().endsWith('.RunnerTests')
        ? 'PRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier.RunnerTests;'
        : 'PRODUCT_BUNDLE_IDENTIFIER = $bundleIdentifier;',
  );

  if (minIos != null) {
    content = content.replaceAllMapped(
      RegExp(r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);'),
      (match) => _compareVersions(match[1]!, minIos) < 0
          ? 'IPHONEOS_DEPLOYMENT_TARGET = $minIos;'
          : match[0]!,
    );
  }
  file.writeAsStringSync(content);
}

void _patchInfoPlist(String projectName, {required String displayName}) {
  final file = File('$projectName/ios/Runner/Info.plist');
  if (!file.existsSync()) return;
  final content = file.readAsStringSync().replaceFirstMapped(
        RegExp(r'(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)'),
        (match) => '${match[1]}${_xmlEscape(displayName)}${match[2]}',
      );
  file.writeAsStringSync(content);
}

int _compareVersions(String a, String b) {
  final left = a.split('.').map(int.parse).toList();
  final right = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l.compareTo(r);
  }
  return 0;
}

String _xmlEscape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
