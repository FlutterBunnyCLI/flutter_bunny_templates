import 'dart:io';

import 'package:flutter_bunny_cli/analysis/analysis_generator.dart';
import 'package:flutter_bunny_cli/analysis/architecture_rules_source.dart';
import 'package:flutter_bunny_cli/flutter_release.dart';
import 'package:flutter_bunny_cli/testing/feature_scan.dart';
import 'package:flutter_bunny_cli/testing/test_generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('bunny_testing_'));
  tearDown(() => root.deleteSync(recursive: true));

  void write(String path, String content) {
    File(p.join(root.path, path))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  String read(String path) => File(p.join(root.path, path)).readAsStringSync();
  bool exists(String path) => File(p.join(root.path, path)).existsSync();

  group('option parsing', () {
    test('tests accepts labels, names and comma lists', () {
      expect(TestKind.parseAll(['Unit', 'Golden']),
          {TestKind.unit, TestKind.golden});
      expect(TestKind.parseAll('widget, e2e'), {TestKind.widget, TestKind.e2e});
      expect(TestKind.parseAll(null), isEmpty);
      expect(TestKind.parseAll(<String>[]), isEmpty);
    });

    test('e2e framework defaults to integration_test', () {
      expect(E2eFramework.parse('Patrol'), E2eFramework.patrol);
      expect(E2eFramework.parse(null), E2eFramework.integrationTest);
    });
  });

  group('architecture rules', () {
    // The rules ship as source text; run them in a real Dart program.
    late String output;

    setUpAll(() {
      final dir = Directory.systemTemp.createTempSync('bunny_rules_');
      File(p.join(dir.path, 'rules.dart')).writeAsStringSync(architectureRulesSource);
      File(p.join(dir.path, 'main.dart')).writeAsStringSync(r'''
import 'rules.dart';

void main() {
  const clean = ArchitectureRules(architecture: 'clean', package: 'app');
  const mvvm = ArchitectureRules(architecture: 'mvvm', package: 'app');
  const mvc = ArchitectureRules(architecture: 'mvc', package: 'app');
  final cases = {
    'domain->data': clean.check('features/a/domain/e.dart', '../data/m.dart'),
    'domain->flutter': clean.check('features/a/domain/e.dart', 'package:flutter/material.dart'),
    'domain->foundation': clean.check('features/a/domain/e.dart', 'package:flutter/foundation.dart'),
    'domain->bloc': clean.check('features/a/domain/e.dart', 'package:flutter_bloc/flutter_bloc.dart'),
    'domain->entity': clean.check('features/a/domain/usecases/u.dart', '../entities/e.dart'),
    'data->presentation': clean.check('features/a/data/r.dart', 'package:app/features/a/presentation/p.dart'),
    'data->domain': clean.check('features/a/data/r.dart', '../domain/e.dart'),
    'cross-feature': clean.check('features/a/presentation/p.dart', '../../b/domain/e.dart'),
    'dio-in-feature': clean.check('features/a/data/r.dart', 'package:dio/dio.dart'),
    'dio-in-network': clean.check('core/network/api_client.dart', 'package:dio/dio.dart'),
    'dio-in-di': clean.check('infrastructure/injector/injector.dart', 'package:dio/dio.dart'),
    'mvvm-vm->view': mvvm.check('features/a/viewmodels/vm.dart', '../views/v.dart'),
    'mvvm-model->ui': mvvm.check('features/a/models/m.dart', 'package:flutter/widgets.dart'),
    'mvc-controller->view': mvc.check('features/a/controllers/c.dart', '../views/v.dart'),
    'mvc-view->controller': mvc.check('features/a/views/v.dart', '../controllers/c.dart'),
  };
  for (final entry in cases.entries) {
    print('${entry.key}=${entry.value.map((v) => v.rule).join('+')}');
  }
}
''');
      final result = Process.runSync('dart', ['run', 'main.dart'],
          workingDirectory: dir.path);
      output = '${result.stdout}${result.stderr}';
      dir.deleteSync(recursive: true);
    });

    Map<String, String> results() => {
          for (final line in output.trim().split('\n'))
            if (line.contains('='))
              line.split('=').first: line.split('=').last,
        };

    test('flag layer violations', () {
      final r = results();
      expect(r['domain->data'], 'bunny_domain_layer', reason: output);
      expect(r['domain->flutter'], 'bunny_domain_layer');
      expect(r['domain->bloc'], 'bunny_domain_layer');
      expect(r['data->presentation'], 'bunny_data_layer');
      expect(r['cross-feature'], 'bunny_feature_isolation');
      expect(r['dio-in-feature'], 'bunny_network_boundary');
      expect(r['mvvm-vm->view'], 'bunny_view_dependency');
      expect(r['mvvm-model->ui'], 'bunny_model_layer');
      expect(r['mvc-controller->view'], 'bunny_view_dependency');
    });

    test('allow what Bunny generates', () {
      final r = results();
      for (final ok in [
        'domain->foundation',
        'domain->entity',
        'data->domain',
        'dio-in-network',
        'dio-in-di',
        'mvc-view->controller',
      ]) {
        expect(r[ok], '', reason: '$ok\n$output');
      }
    });
  });

  group('generateStaticAnalysis', () {
    test('Flutter 3.38+: lint preset, architecture test and plugin', () {
      inDirectory(root, () {
        generateStaticAnalysis(fakeContext(),
            projectName: 'app',
            architecture: 'Clean Architecture',
            release: FlutterRelease.find('3.50')!,
            flutterCommand: 'true');
      });
      final options = read('app/analysis_options.yaml');
      expect(options, contains('include: package:flutter_lints/flutter.yaml'));
      expect(options, contains('plugins:\n  bunny_lints:\n    path: packages/bunny_lints'));
      expect(read('app/test/architecture/architecture_test.dart'),
          contains("architecture: 'clean'"));
      expect(read('app/packages/bunny_lints/lib/main.dart'),
          contains("package: 'app'"));
      expect(read('app/packages/bunny_lints/lib/src/architecture_rules.dart'),
          architectureRulesSource);
      expect(read('app/test/architecture/architecture_rules.dart'),
          architectureRulesSource);
    });

    test('before 3.38: architecture test only, no plugins section', () {
      inDirectory(root, () {
        generateStaticAnalysis(fakeContext(),
            projectName: 'app',
            architecture: 'MVVM',
            release: FlutterRelease.find('3.35')!,
            flutterCommand: 'true');
      });
      expect(read('app/analysis_options.yaml'), isNot(contains('plugins:')));
      expect(exists('app/packages/bunny_lints/lib/main.dart'), isFalse);
      expect(read('app/test/architecture/architecture_test.dart'),
          contains("architecture: 'mvvm'"));
    });
  });

  group('feature scan', () {
    test('Clean Architecture layers, model fields and screens', () {
      const f = 'app/lib/features/settings';
      write('$f/domain/entities/settings_entity.dart',
          'class SettingsEntity {\n  final String id;\n  final int count;\n}');
      write('$f/data/models/settings_model.dart', '''
class SettingsModel extends SettingsEntity {
  factory SettingsModel.fromJson(Map<String, dynamic> json) {
    return SettingsModel(id: json['id'], count: json['count']);
  }
  factory SettingsModel.fromEntity(SettingsEntity entity) => throw '';
}''');
      write('$f/data/datasources/settings_data_source.dart',
          'abstract class SettingsDataSource {}');
      write('$f/domain/repositories/settings_repository.dart',
          'abstract class SettingsRepository {}');
      write('$f/data/repositories/settings_repository_impl.dart',
          'class SettingsRepositoryImpl implements SettingsRepository {}');
      write('$f/domain/usecases/settings_usecase.dart', '''
class GetSettingsUseCase {
  Future<List<SettingsEntity>> execute() {}
}
class GetSettingsByIdUseCase {
  Future<SettingsEntity> execute(String id) {}
}''');
      write('$f/presentation/pages/settings_page.dart', '''
class SettingsPage extends StatelessWidget {
  const SettingsPage({Key? key}) : super(key: key);
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text('Settings')));
}''');

      final feature = inDirectory(root, () => scanFeatures('app')).single;
      expect(feature.name, 'settings');
      final model = feature.models.single;
      expect(model.className, 'SettingsModel');
      expect(model.fields.map((f) => '${f.name}:${f.type}'),
          ['id:String', 'count:int']);
      expect(model.entity?.className, 'SettingsEntity');
      expect(feature.clean?.repositoryImplClass, 'SettingsRepositoryImpl');
      expect(feature.clean?.getAllUseCase, 'GetSettingsUseCase');
      expect(feature.clean?.getByIdUseCase, 'GetSettingsByIdUseCase');
      expect(feature.screens.single.title, 'Settings');
    });

    final holders = {
      'ChangeNotifier': ('class AuthViewModel extends ChangeNotifier {\n  Future<void> fetchData() async {}\n}', StateHolderKind.changeNotifier),
      'Riverpod': ('@riverpod\nclass AuthViewModel extends _\$AuthViewModel {\n  Future<void> fetchData() async {}\n}', StateHolderKind.riverpod),
      'GetX': ('class AuthViewModel extends GetxController {\n  Future<void> fetchData() async {}\n}', StateHolderKind.getx),
      'MobX': ('class AuthViewModel = _AuthViewModel with _\$AuthViewModel;\nabstract class _AuthViewModel with Store {\n  Future<void> fetchData() async {}\n}', StateHolderKind.mobx),
      'plain': ('class AuthViewModel {\n  bool isLoading = false;\n  Future<void> fetchData() async {}\n}', StateHolderKind.plain),
    };
    for (final entry in holders.entries) {
      test('detects ${entry.key} view models', () {
        write('app/lib/features/auth/viewmodels/auth_viewmodel.dart', entry.value.$1);
        final holder =
            inDirectory(root, () => scanFeatures('app')).single.stateHolders.single;
        expect(holder.kind, entry.value.$2);
        expect(holder.className, 'AuthViewModel');
        if (entry.value.$2 == StateHolderKind.riverpod) {
          expect(holder.providerName, 'authViewModelProvider');
        }
      });
    }

    test('names a Riverpod notifier provider like riverpod_generator', () {
      write('app/lib/features/auth/presentation/providers/auth_provider.dart',
          '@Riverpod(keepAlive: true)\nclass AuthNotifier extends _\$AuthNotifier {\n  Future<void> fetchData() async {}\n}');
      final holder =
          inDirectory(root, () => scanFeatures('app')).single.stateHolders.single;
      expect(holder.className, 'AuthNotifier');
      expect(holder.providerName, 'authProvider');
    });

    test('detects a Bloc that handles a fetch event', () {
      const dir = 'app/lib/features/auth/presentation/bloc';
      write('$dir/auth_bloc.dart',
          'class AuthBloc extends Bloc<AuthEvent, AuthState> {\n  AuthBloc() : super(AuthInitial()) {\n    on<AuthFetch>(_onFetch);\n  }\n}');
      write('$dir/auth_event.dart', 'abstract class AuthEvent {}');
      write('$dir/auth_state.dart', 'abstract class AuthState {}');
      final holder =
          inDirectory(root, () => scanFeatures('app')).single.stateHolders.single;
      expect(holder.kind, StateHolderKind.bloc);
      expect(holder.className, 'AuthBloc');
      expect(holder.importPath, 'features/auth/presentation/bloc/auth_bloc.dart');
    });

    test('detects a Redux slice', () {
      const f = 'app/lib/features/auth/controllers';
      write('$f/actions/auth_actions.dart', 'class AuthFetchAction {}');
      write('$f/state/auth_state.dart', 'class AuthState {}');
      write('$f/reducers/auth_reducer.dart',
          'AuthState authReducer(AuthState state, dynamic action) => state;');
      write('$f/middleware/auth_middleware.dart',
          'List<Middleware<AuthState>> createAuthMiddleware() => [];');
      final redux = inDirectory(root, () => scanFeatures('app'))
          .single
          .stateHolders
          .single
          .redux!;
      expect(redux.prefix, 'Auth');
      expect(redux.reducer, 'authReducer');
      expect(redux.state, 'AuthState');
      expect(redux.middlewareFactory, 'createAuthMiddleware');
    });
  });

  group('generateTests', () {
    void scaffoldApp() {
      write('app/pubspec.yaml', '''
name: app

dev_dependencies:
  flutter_test:
    sdk: flutter
''');
      write('app/.gitignore', 'build/\n');
      write('app/android/app/build.gradle.kts', '''
android {
    defaultConfig {
        applicationId = "com.example.app"
    }

    buildTypes {
    }
}
''');
      write('app/lib/features/auth/views/auth_view.dart', '''
class AuthView extends StatelessWidget {
  const AuthView({super.key});
}''');
    }

    void generate(List<String> tests, {String e2e = 'integration_test'}) {
      inDirectory(root, () {
        generateTests(
          fakeContext({'tests': tests, 'e2e_framework': e2e}),
          projectName: 'app',
          stateManagement: 'Provider',
          modules: const ['Theme Manager'],
          flavors: const [],
          applicationId: 'com.example.app',
          displayName: 'App',
        );
      });
    }

    test('defaults write unit and widget tests with mocktail', () {
      scaffoldApp();
      generate(['Unit', 'Widget']);
      expect(exists('app/test/features/auth/auth_view_test.dart'), isTrue);
      expect(exists('app/test/helpers/test_app.dart'), isTrue);
      expect(exists('app/test/core/design_system/theme_mode_test.dart'), isTrue);
      expect(exists('app/test/goldens'), isFalse);
      expect(read('app/pubspec.yaml'), contains('  mocktail: ^1.0.4'));
      expect(read('app/TESTING.md'), contains('## Widget tests'));
    });

    test('Bloc tests import the event and state files', () {
      scaffoldApp();
      const dir = 'app/lib/features/auth/viewmodels';
      write('$dir/auth_bloc.dart',
          'class AuthBloc extends Bloc<AuthEvent, AuthState> {\n  AuthBloc() : super(AuthInitial()) {\n    on<AuthFetch>(_onFetch);\n  }\n}');
      generate(['Unit']);
      final test = read('app/test/features/auth/auth_bloc_test.dart');
      expect(test,
          contains("import 'package:app/features/auth/viewmodels/auth_event.dart';"));
      expect(test,
          contains("import 'package:app/features/auth/viewmodels/auth_state.dart';"));
      expect(test, contains('isA<AuthInitial>()'));
      expect(test, contains('bloc.add(const AuthFetch());'));
    });

    test('golden tests use Alchemist CI goldens', () {
      scaffoldApp();
      generate(['Golden']);
      expect(read('app/test/goldens/auth_view_golden_test.dart'),
          contains('goldenTest('));
      expect(read('app/test/flutter_test_config.dart'),
          contains('PlatformGoldensConfig(enabled: false)'));
      expect(read('app/dart_test.yaml'), contains('golden:'));
      expect(read('app/pubspec.yaml'), contains('alchemist:'));
    });

    test('integration_test end-to-end', () {
      scaffoldApp();
      generate(['E2E']);
      expect(read('app/integration_test/app_test.dart'),
          contains('IntegrationTestWidgetsFlutterBinding.ensureInitialized()'));
      expect(read('app/pubspec.yaml'), contains('integration_test:\n    sdk: flutter'));
    });

    test('Patrol end-to-end sets up Android and the pubspec', () {
      scaffoldApp();
      generate(['E2E'], e2e: 'Patrol');
      final gradle = read('app/android/app/build.gradle.kts');
      expect(gradle, contains('pl.leancode.patrol.PatrolJUnitRunner'));
      expect(gradle, contains('execution = "ANDROIDX_TEST_ORCHESTRATOR"'));
      expect(gradle, contains('androidTestUtil("androidx.test:orchestrator:1.5.1")'));
      expect(
        read('app/android/app/src/androidTest/java/com/example/app/MainActivityTest.java'),
        contains('package com.example.app;'),
      );
      expect(read('app/ios/RunnerUITests/RunnerUITests.m'),
          contains('PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests)'));
      final pubspec = read('app/pubspec.yaml');
      expect(pubspec, contains('  patrol: ^4.10.0'));
      expect(pubspec, contains('patrol:\n  app_name: App\n  android:\n    package_name: com.example.app'));

      expect(read('app/patrol_test/app_test.dart'), contains('patrolTest('));
    });

    test('no tests chosen writes no test code', () {
      scaffoldApp();
      generate([]);
      expect(Directory(p.join(root.path, 'app/test')).existsSync(), isFalse);
      expect(read('app/pubspec.yaml'), isNot(contains('mocktail')));
    });
  });
}
