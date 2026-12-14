/// Flutter stable releases the template supports, newest first.
///
/// Keep in sync with `lib/src/flutter/flutter_releases.dart` in the CLI.
/// Dependency constraints in `pubsec_configurator.dart` are ranges chosen so
/// that `flutter pub get` resolves on every release listed here.
class FlutterRelease {
  const FlutterRelease(this.version, this.dartVersion);

  final String version;
  final String dartVersion;

  static const supported = [
    FlutterRelease('3.50.3', '3.14.3'),
    FlutterRelease('3.47.9', '3.13.7'),
    FlutterRelease('3.44.9', '3.12.2'),
    FlutterRelease('3.41.9', '3.11.5'),
    FlutterRelease('3.38.10', '3.10.9'),
    FlutterRelease('3.35.7', '3.9.2'),
    FlutterRelease('3.32.8', '3.8.1'),
  ];

  static FlutterRelease get latest => supported.first;

  /// Finds the release for [version]. Accepts a full version (`3.38.10`) or a
  /// minor line (`3.38`); a patch not in the table maps to its minor line.
  static FlutterRelease? find(String? version) {
    if (version == null || version.isEmpty) return null;
    final parts = version.split('.');
    if (parts.length < 2) return null;
    final minor = '${parts[0]}.${parts[1]}';
    for (final release in supported) {
      if (release.version == version) return release;
    }
    for (final release in supported) {
      if (release.minorLine == minor) {
        return parts.length > 2 ? FlutterRelease(version, release.dartVersion) : release;
      }
    }
    return null;
  }

  /// `3.38` for `3.38.10`.
  String get minorLine => version.split('.').take(2).join('.');

  /// Lower bound for `environment.sdk` in the generated pubspec.
  String get dartConstraint {
    final parts = dartVersion.split('.');
    return '^${parts[0]}.${parts[1]}.0';
  }

  /// Whether this release gets flutter_local_notifications 23, which pulls
  /// in androidx.core 1.19 and so needs compileSdk 37 and AGP 9.1 (3.47+).
  bool get needsCompileSdk37 => _atLeast(3, 47);

  /// Flutter enables Swift Package Manager by default from 3.44; before that
  /// iOS plugins are installed with CocoaPods.
  bool get usesCocoaPods => !_atLeast(3, 44);

  /// Dart 3.10 (Flutter 3.38) runs analyzer plugins listed under
  /// `plugins:` in analysis_options.yaml.
  bool get supportsAnalyzerPlugins => _atLeast(3, 38);

  /// Flutter 3.35 APIs: SwitchListTile.activeThumbColor (replacing the
  /// later-deprecated activeColor) and MediaQuery.heightOf, used by
  /// auto_route 10.2+.
  bool get hasActiveThumbColor => _atLeast(3, 35);

  /// Flutter 3.47 moved Material to the material_ui package and deprecated
  /// package:flutter/material.dart.
  bool get usesMaterialUi => _atLeast(3, 47);

  bool _atLeast(int major, int minor) {
    final parts = version.split('.').map(int.parse).toList();
    return parts[0] > major || (parts[0] == major && parts[1] >= minor);
  }
}
