import 'dart:io';

import 'package:mason/mason.dart';

import '../flutter_release.dart';
import 'architecture_rules_source.dart';

/// Rule names reported by the architecture rules, for docs and the plugin.
const architectureRuleNames = {
  'bunny_feature_isolation': 'Features do not import other features.',
  'bunny_network_boundary': 'HTTP clients are only used in lib/core/network/.',
  'bunny_domain_layer': 'The domain layer is pure Dart: no data, '
      'presentation, UI or state management imports.',
  'bunny_data_layer': 'The data layer does not import presentation or UI.',
  'bunny_model_layer': 'Models do not import views, view models, '
      'controllers or UI.',
  'bunny_view_dependency': 'View models and controllers do not import views.',
};

/// Writes Bunny's static analysis into the app:
///
/// - `analysis_options.yaml`: the Bunny lint preset
/// - `test/architecture/`: the architecture rules as a test, on every
///   Flutter version
/// - `packages/bunny_lints/`: the same rules as an analyzer plugin, so they
///   show in the IDE and `flutter analyze` (Dart 3.10+, Flutter 3.38+)
void generateStaticAnalysis(
  HookContext context, {
  required String projectName,
  required String architecture,
  required FlutterRelease release,
  required String flutterCommand,
}) {
  final archKey = switch (architecture) {
    'Clean Architecture' => 'clean',
    'Feature-First' => 'feature_first',
    'MVVM' => 'mvvm',
    _ => 'mvc',
  };
  final withPlugin = release.supportsAnalyzerPlugins;

  _write(
    '$projectName/analysis_options.yaml',
    analysisOptions(withPlugin: withPlugin),
  );

  _write(
    '$projectName/test/architecture/architecture_rules.dart',
    architectureRulesSource,
  );
  _write(
    '$projectName/test/architecture/architecture_test.dart',
    _architectureTest(projectName, archKey),
  );

  if (withPlugin) {
    _write(
      '$projectName/packages/bunny_lints/lib/src/architecture_rules.dart',
      architectureRulesSource,
    );
    _write(
      '$projectName/packages/bunny_lints/lib/main.dart',
      _pluginMain(projectName, archKey),
    );
    _write(
      '$projectName/packages/bunny_lints/pubspec.yaml',
      _pluginPubspec,
    );
    _write(
      '$projectName/packages/bunny_lints/README.md',
      _pluginReadme(archKey),
    );
    // So the plugin's source resolves when `flutter analyze` (or the IDE)
    // opens it; the analysis server resolves its own copy to run it.
    final command = flutterCommand.trim().split(RegExp(r'\s+'));
    final result = Process.runSync(
      command.first,
      [...command.skip(1), 'pub', 'get'],
      workingDirectory: '$projectName/packages/bunny_lints',
      runInShell: true,
    );
    if (result.exitCode != 0) {
      context.logger.warn(
        'Could not fetch packages for packages/bunny_lints; run '
        '`flutter pub get` there before `flutter analyze`.',
      );
    }
  }

  context.logger.info(
    'Added Bunny lints and architecture rules'
    '${withPlugin ? ' (analyzer plugin + test)' : ' (as a test)'}',
  );
}

/// Files the analyzer and the architecture rules skip.
const generatedFileGlobs = [
  'build/**',
  'lib/**.g.dart',
  'lib/**.freezed.dart',
  'lib/**.chopper.dart',
  'lib/**.gr.dart',
  'lib/**.mocks.dart',
  'lib/**.config.dart',
  'lib/gen/**',
  'lib/core/localization/generated/**',
  'packages/**',
];

/// The Bunny lint preset: flutter_lints plus rules that catch real bugs
/// (unawaited futures, unclosed streams, unsafe casts) and keep code
/// consistent. Every style rule here can be fixed with `dart fix --apply`.
String analysisOptions({required bool withPlugin}) => '''
# Flutter Bunny lint preset. Builds on flutter_lints with rules that catch
# bugs and keep the codebase consistent. Architecture rules live in
# test/architecture/${withPlugin ? ' and packages/bunny_lints (analyzer plugin)' : ''}.
include: package:flutter_lints/flutter.yaml

analyzer:
  exclude:
${generatedFileGlobs.map((g) => '    - "$g"').join('\n')}
  language:
    strict-raw-types: true
  errors:
    # Treat these as errors: they are bugs, not style.
    missing_required_param: error
    missing_return: error
    must_be_immutable: error
    unawaited_futures: warning
    close_sinks: warning
    cancel_subscriptions: warning
    # Generated JSON code uses annotations on fields.
    invalid_annotation_target: ignore

linter:
  rules:
    # Bugs. (discarded_futures is left out on purpose: it flags Flutter's
    # usual fire-and-forget calls in callbacks and initState;
    # unawaited_futures catches futures dropped inside async code.)
    - avoid_slow_async_io
    - avoid_type_to_string
    - cancel_subscriptions
    - close_sinks
    - no_adjacent_strings_in_list
    - test_types_in_equals
    - throw_in_finally
    - unawaited_futures
    - unnecessary_statements
    # Style (all fixable with `dart fix --apply`)
    - always_declare_return_types
    - avoid_relative_lib_imports
    - directives_ordering
    - prefer_const_constructors
    - prefer_const_declarations
    - prefer_const_literals_to_create_immutables
    - prefer_final_in_for_each
    - prefer_final_locals
    - prefer_single_quotes
    - require_trailing_commas
    - sort_child_properties_last
    - unnecessary_lambdas
    - unnecessary_parenthesis
    - use_super_parameters
${withPlugin ? '''

plugins:
  bunny_lints:
    path: packages/bunny_lints
''' : ''}''';

String _architectureTest(String projectName, String archKey) => '''
// Checks that every import in lib/ follows the architecture rules in
// architecture_rules.dart. Runs with `flutter test` on every Flutter version.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'architecture_rules.dart';

const _rules = ArchitectureRules(
  architecture: '$archKey',
  package: '$projectName',
);

final _directive = RegExp(
  r"""^\\s*(?:import|export)\\s+['"]([^'"]+)['"]""",
  multiLine: true,
);

bool _isGenerated(String path) =>
    path.endsWith('.g.dart') ||
    path.endsWith('.freezed.dart') ||
    path.endsWith('.chopper.dart') ||
    path.endsWith('.gr.dart') ||
    path.startsWith('gen/') ||
    path.contains('/generated/');

void main() {
  test('lib/ follows the ${switch (archKey) { 'clean' => 'Clean Architecture', 'feature_first' => 'Feature-First', _ => archKey.toUpperCase() }} rules', () {
    final violations = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));

    for (final file in files) {
      final path = file.path.replaceAll(r'\\', '/').substring('lib/'.length);
      if (_isGenerated(path)) continue;
      for (final match in _directive.allMatches(file.readAsStringSync())) {
        for (final violation in _rules.check(path, match.group(1)!)) {
          violations.add('lib/\$path: \$violation');
        }
      }
    }

    expect(violations, isEmpty, reason: violations.join('\\n'));
  });

  group('rules', () {
    test('resolve relative and package imports', () {
      expect(
        _rules.resolve('features/a/domain/x.dart', '../data/y.dart'),
        'features/a/data/y.dart',
      );
      expect(
        _rules.resolve('main.dart', 'package:$projectName/core/z.dart'),
        'core/z.dart',
      );
    });

    test('flag network clients outside core/network', () {
      expect(
        _rules.check('features/a/x.dart', 'package:dio/dio.dart'),
        isNotEmpty,
      );
      expect(
        _rules.check('core/network/api_client.dart', 'package:dio/dio.dart'),
        isEmpty,
      );
    });

    test('flag imports between features', () {
      expect(
        _rules.check('features/a/x.dart', '../b/y.dart').single.rule,
        'bunny_feature_isolation',
      );
    });
  });
}
''';

String _pluginMain(String projectName, String archKey) => '''
// Flutter Bunny architecture rules as an analyzer plugin. Enabled in
// analysis_options.yaml under `plugins:`; diagnostics show in the IDE and in
// `flutter analyze`. The rules are in src/architecture_rules.dart.
import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import 'src/architecture_rules.dart';

final plugin = BunnyLintsPlugin();

const _rules = ArchitectureRules(
  architecture: '$archKey',
  package: '$projectName',
);

class BunnyLintsPlugin extends Plugin {
  @override
  String get name => 'bunny_lints';

  @override
  void register(PluginRegistry registry) {
    for (final entry in _descriptions.entries) {
      registry.registerWarningRule(_ArchitectureRule(entry.key, entry.value));
    }
  }
}

const _descriptions = {
${architectureRuleNames.entries.map((e) => "  '${e.key}': '${e.value}',").join('\n')}
};

class _ArchitectureRule extends AnalysisRule {
  _ArchitectureRule(String name, String description)
      : code = LintCode(
          name,
          '{0}',
          severity: DiagnosticSeverity.WARNING,
        ),
        super(name: name, description: description);

  final LintCode code;

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final path = context.definingUnit.file.path.replaceAll(r'\\', '/');
    final lib = path.lastIndexOf('/lib/');
    if (lib < 0) return;
    final visitor = _Visitor(this, path.substring(lib + '/lib/'.length));
    registry
      ..addImportDirective(this, visitor)
      ..addExportDirective(this, visitor);
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule, this.path);

  final _ArchitectureRule rule;
  final String path;

  @override
  void visitImportDirective(ImportDirective node) => _check(node);

  @override
  void visitExportDirective(ExportDirective node) => _check(node);

  void _check(NamespaceDirective node) {
    final uri = node.uri.stringValue;
    if (uri == null) return;
    for (final violation in _rules.check(path, uri)) {
      if (violation.rule == rule.name) {
        rule.reportAtNode(node.uri, arguments: [violation.message]);
      }
    }
  }
}
''';

const _pluginPubspec = '''
name: bunny_lints
description: Flutter Bunny architecture rules as an analyzer plugin.
publish_to: none

environment:
  sdk: ^3.10.0

dependencies:
  analysis_server_plugin: '>=0.3.5 <0.4.0'
  analyzer: '>=10.0.0 <15.0.0'
''';

String _pluginReadme(String archKey) => '''
# bunny_lints

Flutter Bunny's architecture rules for this app ($archKey), as a Dart
analyzer plugin. They show as warnings in your IDE and in `flutter analyze`.
The same rules run in `test/architecture/architecture_test.dart`, so CI
checks them on any Flutter version.

| Rule | What it checks |
|------|----------------|
${architectureRuleNames.entries.map((e) => '| `${e.key}` | ${e.value} |').join('\n')}

Silence one occurrence with `// ignore: bunny_feature_isolation` above the
import. Change the rules in `lib/src/architecture_rules.dart` and copy the
file to `test/architecture/architecture_rules.dart`.

After editing the plugin, restart the analysis server (in VS Code:
"Dart: Restart Analysis Server").
''';

void _write(String path, String content) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}
