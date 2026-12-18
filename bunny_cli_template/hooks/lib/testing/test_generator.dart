import 'dart:io';

import 'package:mason/mason.dart';

import '../flavor_setup.dart';
import 'feature_scan.dart';
import 'patrol_ios.dart';

/// Kinds of tests `create` can add to the app.
enum TestKind {
  unit('Unit'),
  widget('Widget'),
  golden('Golden'),
  e2e('E2E');

  const TestKind(this.label);

  final String label;

  /// Parses the `tests` brick variable (labels or lowercase names).
  static Set<TestKind> parseAll(Object? value) {
    final items = value is List
        ? value.map((e) => '$e')
        : '${value ?? ''}'.split(',');
    final wanted = items.map((e) => e.trim().toLowerCase()).toSet();
    return {
      for (final kind in values)
        if (wanted.contains(kind.name) || wanted.contains(kind.label.toLowerCase()))
          kind,
    };
  }
}

/// End-to-end frameworks.
enum E2eFramework {
  integrationTest('integration_test'),
  patrol('Patrol');

  const E2eFramework(this.label);

  final String label;

  static E2eFramework parse(Object? value) {
    final text = '${value ?? ''}'.toLowerCase();
    return text == 'patrol' ? E2eFramework.patrol : E2eFramework.integrationTest;
  }
}

/// Writes the tests the user picked, plus their dev dependencies and docs.
///
/// Runs after the app, features and native project exist: it reads the
/// generated feature code so the tests match it.
void generateTests(
  HookContext context, {
  required String projectName,
  required String stateManagement,
  required List<dynamic> modules,
  required List<Flavor> flavors,
  required String applicationId,
  required String displayName,
}) {
  final kinds = TestKind.parseAll(context.vars['tests']);
  final framework = E2eFramework.parse(context.vars['e2e_framework']);
  final features = scanFeatures(projectName);
  final hasTheme = modules.contains('Theme Manager');
  final hasLocalization = modules.contains('Localization');
  final isRiverpod = stateManagement == 'Riverpod';

  final files = <String, String>{};

  if (kinds.contains(TestKind.unit)) {
    for (final feature in features) {
      files.addAll(_unitTests(projectName, feature));
    }
    if (flavors.isNotEmpty) {
      files['test/core/config/app_config_test.dart'] =
          _appConfigTest(projectName, flavors);
    }
    if (hasTheme) {
      files['test/core/design_system/theme_mode_test.dart'] =
          _themeModeTest(projectName);
    }
  }

  final routing = '${context.vars['routing'] ?? ''}';
  final routedScreens = [
    for (final feature in features)
      if (feature.screens.isNotEmpty) feature.screens.first,
  ];
  if (kinds.contains(TestKind.widget) && routing.isNotEmpty) {
    files['test/core/routes/app_router_test.dart'] =
        _routerTest(projectName, routing, routedScreens);
  }

  if (kinds.contains(TestKind.widget) || kinds.contains(TestKind.golden)) {
    files['test/helpers/test_app.dart'] = _testApp(
      projectName,
      hasTheme: hasTheme,
      hasLocalization: hasLocalization,
      isRiverpod: isRiverpod,
    );
  }

  if (kinds.contains(TestKind.widget)) {
    for (final feature in features) {
      for (final screen in feature.screens) {
        files['test/features/${feature.name}/${screen.fileStem}_test.dart'] =
            _widgetTest(projectName, feature, screen);
      }
    }
  }

  if (kinds.contains(TestKind.golden)) {
    files['test/flutter_test_config.dart'] = _flutterTestConfig;
    files['dart_test.yaml'] = _dartTestYaml;
    for (final feature in features) {
      for (final screen in feature.screens) {
        files['test/goldens/${screen.fileStem}_golden_test.dart'] =
            _goldenTest(projectName, feature, screen, hasTheme: hasTheme);
      }
    }
  }

  if (kinds.contains(TestKind.e2e)) {
    switch (framework) {
      case E2eFramework.integrationTest:
        files['integration_test/app_test.dart'] =
            _integrationTest(projectName);
      case E2eFramework.patrol:
        files['patrol_test/app_test.dart'] = _patrolTest(projectName);
        _setUpPatrolNative(
          context,
          projectName: projectName,
          applicationId: applicationId,
        );
    }
  }

  for (final entry in files.entries) {
    final file = File('$projectName/${entry.key}');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(entry.value);
  }

  _addDevDependencies(
    projectName,
    kinds: kinds,
    framework: framework,
  );
  if (kinds.contains(TestKind.e2e) && framework == E2eFramework.patrol) {
    _addPatrolConfig(
      projectName,
      displayName: displayName,
      applicationId: applicationId,
      flavors: flavors,
    );
  }
  _writeTestingDoc(
    projectName,
    kinds: kinds,
    framework: framework,
    flavors: flavors,
  );

  context.logger.info(
    'Generated tests: '
    '${kinds.isEmpty ? 'architecture only' : kinds.map((k) => k.label).join(', ')}'
    '${kinds.contains(TestKind.e2e) ? ' (${framework.label})' : ''}',
  );
}

// ------------------------------------------------------------- Unit tests --

Map<String, String> _unitTests(String projectName, FeatureInfo feature) {
  final files = <String, String>{};
  final dir = 'test/features/${feature.name}';

  for (final model in feature.models) {
    files['$dir/${model.fileStem}_test.dart'] =
        _modelTest(projectName, feature, model);
  }
  if (feature.clean != null) {
    files['$dir/${feature.name}_repository_test.dart'] =
        _cleanRepositoryTest(projectName, feature, feature.clean!);
  }
  for (final holder in feature.stateHolders) {
    files['$dir/${holder.fileStem}_test.dart'] =
        _stateHolderTest(projectName, feature, holder);
  }
  return files;
}

String _modelTest(String projectName, FeatureInfo feature, ModelInfo model) {
  final json = model.fields
      .map((f) => "'${f.jsonKey}': ${f.sampleValue}")
      .join(', ');
  final entityTest = model.entity == null
      ? ''
      : '''

  test('fromEntity copies every field', () {
    final entity = ${model.entity!.className}(${model.fields.map((f) => '${f.name}: ${f.sampleValue}').join(', ')});
    final model = ${model.className}.fromEntity(entity);
${model.fields.map((f) => '    expect(model.${f.name}, entity.${f.name});').join('\n')}
  });''';
  final entityImport = model.entity == null
      ? ''
      : "import 'package:$projectName/${model.entity!.importPath}';\n";

  return '''
import 'package:flutter_test/flutter_test.dart';
${entityImport}import 'package:$projectName/${model.importPath}';

void main() {
  group('${model.className}', () {
    const json = <String, dynamic>{$json};

    test('fromJson reads every field', () {
      final model = ${model.className}.fromJson(json);
${model.fields.map((f) => "      expect(model.${f.name}, json['${f.jsonKey}']);").join('\n')}
    });

    test('toJson round-trips fromJson', () {
      expect(${model.className}.fromJson(json).toJson(), json);
    });$entityTest
  });
}
''';
}

String _cleanRepositoryTest(
  String projectName,
  FeatureInfo feature,
  CleanLayers clean,
) {
  final model = clean.model;
  final sample = model.fields.map((f) => '${f.name}: ${f.sampleValue}').join(', ');
  final useCaseImports = clean.useCasesImportPath == null
      ? ''
      : "import 'package:$projectName/${clean.useCasesImportPath}';\n";
  final useCaseTests = StringBuffer();
  if (clean.getAllUseCase != null) {
    useCaseTests.write('''

  test('${clean.getAllUseCase} returns the repository items', () async {
    when(() => repository.getAll()).thenAnswer((_) async => [item]);

    final result = await ${clean.getAllUseCase}(repository).execute();

    expect(result, [item]);
    verify(() => repository.getAll()).called(1);
  });''');
  }
  if (clean.getByIdUseCase != null) {
    useCaseTests.write('''

  test('${clean.getByIdUseCase} looks up by id', () async {
    when(() => repository.getById('1')).thenAnswer((_) async => item);

    final result = await ${clean.getByIdUseCase}(repository).execute('1');

    expect(result, item);
    verify(() => repository.getById('1')).called(1);
  });''');
  }

  return '''
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:$projectName/${clean.dataSourceImportPath}';
import 'package:$projectName/${model.importPath}';
import 'package:$projectName/${clean.repositoryImplImportPath}';
import 'package:$projectName/${clean.repositoryImportPath}';
${useCaseImports}import 'package:$projectName/${model.entity!.importPath}';

class _MockDataSource extends Mock implements ${clean.dataSourceClass} {}

class _MockRepository extends Mock implements ${clean.repositoryClass} {}

void main() {
  final item = ${model.className}($sample);

  setUpAll(() {
    registerFallbackValue(${model.className}($sample));
  });

  group('${clean.repositoryImplClass}', () {
    late _MockDataSource dataSource;
    late ${clean.repositoryImplClass} repository;

    setUp(() {
      dataSource = _MockDataSource();
      repository = ${clean.repositoryImplClass}(dataSource: dataSource);
    });

    test('getAll returns the data source items', () async {
      when(() => dataSource.getAll()).thenAnswer((_) async => [item]);

      expect(await repository.getAll(), [item]);
    });

    test('getById returns the data source item', () async {
      when(() => dataSource.getById('1')).thenAnswer((_) async => item);

      expect(await repository.getById('1'), item);
    });

    test('create sends the entity to the data source as a model', () async {
      when(() => dataSource.create(any())).thenAnswer((_) async {});

      await repository.create(${model.entity!.className}($sample));

      final sent = verify(() => dataSource.create(captureAny()))
          .captured
          .single as ${model.className};
${model.fields.map((f) => '      expect(sent.${f.name}, item.${f.name});').join('\n')}
    });

    test('delete forwards the id', () async {
      when(() => dataSource.delete(any())).thenAnswer((_) async {});

      await repository.delete('1');

      verify(() => dataSource.delete('1')).called(1);
    });
  });

  group('use cases', () {
    late _MockRepository repository;

    setUp(() => repository = _MockRepository());$useCaseTests
  });
}
''';
}

String _stateHolderTest(
  String projectName,
  FeatureInfo feature,
  StateHolderInfo holder,
) {
  final import = "import 'package:$projectName/${holder.importPath}';";
  switch (holder.kind) {
    case StateHolderKind.bloc:
      final prefix = holder.className.replaceFirst(RegExp(r'Bloc$'), '');
      final base = holder.importPath.replaceFirst(RegExp(r'_bloc\.dart$'), '');
      return '''
import 'package:flutter_test/flutter_test.dart';
$import
import 'package:$projectName/${base}_event.dart';
import 'package:$projectName/${base}_state.dart';

void main() {
  group('${holder.className}', () {
    late ${holder.className} bloc;

    setUp(() => bloc = ${holder.className}());
    tearDown(() => bloc.close());

    test('starts in the initial state', () {
      expect(bloc.state, isA<${prefix}Initial>());
    });

    test('fetching emits loading, then loaded', () async {
      final states = expectLater(
        bloc.stream,
        emitsInOrder([isA<${prefix}Loading>(), isA<${prefix}Loaded>()]),
      );

      bloc.add(const ${prefix}Fetch());

      await states;
    });
  });
}
''';
    case StateHolderKind.changeNotifier:
      return '''
import 'package:flutter_test/flutter_test.dart';
$import

void main() {
  group('${holder.className}', () {
    late ${holder.className} holder;

    setUp(() => holder = ${holder.className}());
    tearDown(() => holder.dispose());

    test('starts idle', () {
      expect(holder.isLoading, isFalse);
      expect(holder.errorMessage, isNull);
      expect(holder.items, isEmpty);
    });

    test('fetchData finishes loading and notifies listeners', () async {
      final loadingStates = <bool>[];
      holder.addListener(() => loadingStates.add(holder.isLoading));

      await holder.fetchData();

      expect(loadingStates, [true, false]);
      expect(holder.errorMessage, isNull);
    });
  });
}
''';
    case StateHolderKind.riverpod:
      return '''
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
$import

void main() {
  group('${holder.providerName}', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer();
      // Keep the (auto-dispose) provider alive for the whole test.
      container.listen(${holder.providerName}, (_, __) {});
    });
    tearDown(() => container.dispose());

    test('starts idle', () {
      final state = container.read(${holder.providerName});

      expect(state.isLoading, isFalse);
      expect(state.errorMessage, isNull);
      expect(state.items, isEmpty);
    });

    test('fetchData finishes loading', () async {
      await container.read(${holder.providerName}.notifier).fetchData();

      final state = container.read(${holder.providerName});
      expect(state.isLoading, isFalse);
      expect(state.errorMessage, isNull);
    });
  });
}
''';
    case StateHolderKind.getx:
      return '''
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
$import

void main() {
  group('${holder.className}', () {
    setUp(() => Get.testMode = true);
    tearDown(Get.reset);

    test('starts idle', () {
      final controller = ${holder.className}();

      expect(controller.isLoading.value, isFalse);
      expect(controller.errorMessage.value, isNull);
      expect(controller.items, isEmpty);
    });

    test('fetchData finishes loading', () async {
      final controller = Get.put(${holder.className}());

      await controller.fetchData();

      expect(controller.isLoading.value, isFalse);
      expect(controller.errorMessage.value, isNull);
    });
  });
}
''';
    case StateHolderKind.mobx:
    case StateHolderKind.plain:
      return '''
import 'package:flutter_test/flutter_test.dart';
$import

void main() {
  group('${holder.className}', () {
    test('fetchData finishes loading without errors', () async {
      final holder = ${holder.className}();

      await holder.fetchData();

      expect(holder.isLoading, isFalse);
      expect(holder.errorMessage, isNull);
      expect(holder.items, isEmpty);
    });
  });
}
''';
    case StateHolderKind.redux:
      final redux = holder.redux!;
      return '''
import 'package:flutter_test/flutter_test.dart';
import 'package:redux/redux.dart';
import 'package:$projectName/${redux.actionsImportPath}';
import 'package:$projectName/${redux.middlewareImportPath}';
import 'package:$projectName/${redux.reducerImportPath}';
import 'package:$projectName/${redux.stateImportPath}';

void main() {
  group('${redux.reducer}', () {
    final initial = ${redux.state}.initial();

    test('starts idle', () {
      expect(initial.isLoading, isFalse);
      expect(initial.errorMessage, isNull);
      expect(initial.items, isEmpty);
    });

    test('${redux.prefix}FetchAction starts loading', () {
      final state = ${redux.reducer}(initial, const ${redux.prefix}FetchAction());

      expect(state.isLoading, isTrue);
    });

    test('${redux.prefix}FetchSuccessAction stores the items', () {
      final loading = initial.copyWith(isLoading: true);

      final state = ${redux.reducer}(
        loading,
        const ${redux.prefix}FetchSuccessAction(['item']),
      );

      expect(state.isLoading, isFalse);
      expect(state.items, ['item']);
    });

    test('${redux.prefix}FetchFailureAction stores the error', () {
      final state = ${redux.reducer}(
        initial.copyWith(isLoading: true),
        const ${redux.prefix}FetchFailureAction('offline'),
      );

      expect(state.isLoading, isFalse);
      expect(state.errorMessage, 'offline');
    });
  });

  test('middleware completes a fetch', () async {
    final store = Store<${redux.state}>(
      ${redux.reducer},
      initialState: ${redux.state}.initial(),
      middleware: ${redux.middlewareFactory}(),
    );

    store.dispatch(const ${redux.prefix}FetchAction());
    await Future<void>.delayed(Duration.zero);

    expect(store.state.isLoading, isFalse);
    expect(store.state.errorMessage, isNull);
  });
}
''';
  }
}

String _appConfigTest(String projectName, List<Flavor> flavors) => '''
import 'package:flutter_test/flutter_test.dart';
import 'package:$projectName/core/config/app_config.dart';

void main() {
  test('without --flavor the app runs as ${flavors.first.name}', () {
    expect(Flavor.current, Flavor.${flavors.first.name});
  });

  test('each flavor loads its own .env file', () {
    expect(AppConfig.current.envFile, '.env.${flavors.first.name}');
  });

  test('only ${flavors.firstWhere((f) => f.isProduction).name} is production', () {
    expect(
      AppConfig.current.isProduction,
      ${flavors.first.isProduction},
    );
  });
}
''';

String _themeModeTest(String projectName) => '''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$projectName/core/design_system/theme_extension/theme_manager.dart';

void main() {
  test('ThemeModeEnum maps to Flutter ThemeMode', () {
    expect(ThemeModeEnum.light.toThemeMode(), ThemeMode.light);
    expect(ThemeModeEnum.dark.toThemeMode(), ThemeMode.dark);
    expect(ThemeModeEnum.system.toThemeMode(), ThemeMode.system);
  });
}
''';

// ---------------------------------------------------------- Routing tests --

String _routerTest(
  String projectName,
  String routing,
  List<ScreenInfo> screens,
) {
  final imports = screens
      .map((s) => "import 'package:$projectName/${s.importPath}';")
      .join('\n');
  final cases = screens
      .map((s) => "    (RouteConstants.${_routeName(s)}, ${s.className}),")
      .join('\n');
  final header = '''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$projectName/core/routes/app_router.dart';
import 'package:$projectName/core/routes/route_constants.dart';
$imports
''';
  const intro = '''
  // Every feature screen has a route that opens it.
''';
  final body = switch (routing) {
    'go_router' => '''
import 'package:go_router/go_router.dart';

void main() {
$intro  for (final (path, screen) in _routes) {
    testWidgets('\$path opens \$screen', (tester) async {
      final router = GoRouter(
        initialLocation: path,
        routes: appRouter.configuration.routes,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(find.byType(screen), findsOneWidget);
    });
  }
}
''',
    'auto_route' => '''
import 'package:auto_route/auto_route.dart';

/// The app's feature routes without the home screen (which needs the
/// app's providers), so each test renders only the screen it opens.
class _FeatureRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => AppRouter()
      .routes
      .where((route) => route.path != RouteConstants.home)
      .toList();
}

void main() {
$intro  for (final (path, screen) in _routes) {
    testWidgets('\$path opens \$screen', (tester) async {
      final router = _FeatureRouter();
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router.config(
            deepLinkBuilder: (_) => DeepLink.path(path),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(screen), findsOneWidget);
    });
  }
}
''',
    'GetX' => '''
void main() {
$intro  for (final (path, screen) in _routes) {
    test('\$path opens \$screen', () {
      final page = AppPages.pages.singleWhere((page) => page.name == path);

      expect(page.page().runtimeType, screen);
    });
  }
}
''',
    _ => '''
void main() {
$intro  for (final (path, screen) in _routes) {
    testWidgets('\$path opens \$screen', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final context = tester.element(find.byType(SizedBox));
      final route = AppRouter.onGenerateRoute(RouteSettings(name: path))
          as MaterialPageRoute<void>;

      expect(route.builder(context).runtimeType, screen);
    });
  }

  testWidgets('unknown paths show NotFoundPage', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    final context = tester.element(find.byType(SizedBox));
    final route = AppRouter.onGenerateRoute(
      const RouteSettings(name: '/does-not-exist'),
    ) as MaterialPageRoute<void>;

    expect(route.builder(context), isA<NotFoundPage>());
  });
}
''',
  };
  return '''
${routing == 'GetX' ? header.replaceFirst("import 'package:flutter/material.dart';\n", '') : header}$body
const _routes = <(String, Type)>[
$cases
];
''';
}

/// RouteConstants name for a feature screen: `settings`, `userProfile`.
String _routeName(ScreenInfo screen) {
  final feature = screen.importPath.split('/')[1];
  final parts = feature.split('_');
  return parts.first +
      parts.skip(1).map((p) => p[0].toUpperCase() + p.substring(1)).join();
}

// ----------------------------------------------------------- Widget tests --

String _testApp(
  String projectName, {
  required bool hasTheme,
  required bool hasLocalization,
  required bool isRiverpod,
}) {
  final imports = [
    "import 'package:flutter/material.dart';",
    if (isRiverpod) "import 'package:flutter_riverpod/flutter_riverpod.dart';",
    "import 'package:flutter_test/flutter_test.dart';",
    if (hasTheme)
      "import 'package:$projectName/core/design_system/theme_extension/app_theme_extension.dart';",
    if (hasLocalization)
      "import 'package:$projectName/core/localization/localization.dart';",
  ];
  final app = '''MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme ?? ${hasTheme ? 'AppTheme.light' : 'ThemeData.light(useMaterial3: true)'},${hasLocalization ? '''
    localizationsDelegates: Localization.localizationDelegates,
    supportedLocales: Localization.supportedLocales,''' : ''}
    home: child,
  )''';
  return '''
${imports.join('\n')}

/// Light and dark themes the app uses, for golden tests.
final testThemes = <String, ThemeData>{
  'light': ${hasTheme ? 'AppTheme.light' : 'ThemeData.light(useMaterial3: true)'},
  'dark': ${hasTheme ? 'AppTheme.dark' : 'ThemeData.dark(useMaterial3: true)'},
};

/// Wraps [child] the way the app does: theme${hasLocalization ? ', localization' : ''}${isRiverpod ? ' and a ProviderScope' : ''}.
Widget testApp(Widget child, {ThemeData? theme}) {
  return ${isRiverpod ? 'ProviderScope(\n    child: $app,\n  )' : app};
}

extension PumpApp on WidgetTester {
  /// Pumps [widget] inside [testApp] and waits for it to settle.
  Future<void> pumpApp(Widget widget, {ThemeData? theme}) async {
    await pumpWidget(testApp(widget, theme: theme));
    await pumpAndSettle();
  }
}
''';
}

String _widgetTest(String projectName, FeatureInfo feature, ScreenInfo screen) {
  final titleCheck = screen.title == null
      ? ''
      : '''

  testWidgets('shows its title', (tester) async {
    await tester.pumpApp(const ${screen.className}());

    expect(find.text('${screen.title}'), findsWidgets);
  });''';
  return '''
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:$projectName/${screen.importPath}';

import '../../helpers/test_app.dart';

void main() {
  testWidgets('${screen.className} renders', (tester) async {
    await tester.pumpApp(const ${screen.className}());

    expect(find.byType(${screen.className}), findsOneWidget);
    expect(tester.takeException(), isNull);
  });$titleCheck

  testWidgets('${screen.className} renders in dark mode', (tester) async {
    await tester.pumpApp(
      const ${screen.className}(),
      theme: ThemeData.dark(useMaterial3: true),
    );

    expect(find.byType(${screen.className}), findsOneWidget);
  });
}
''';
}

// ----------------------------------------------------------- Golden tests --

const _flutterTestConfig = '''
import 'dart:async';

import 'package:alchemist/alchemist.dart';

/// Golden tests use Alchemist's CI goldens: text renders as blocks, so the
/// images are the same on macOS, Linux and Windows. Update them with
/// `flutter test --update-goldens --tags golden`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await AlchemistConfig.runWithConfig(
    config: const AlchemistConfig(
      ciGoldensConfig: CiGoldensConfig(filePathResolver: _goldenPath),
      platformGoldensConfig: PlatformGoldensConfig(enabled: false),
    ),
    run: testMain,
  );
}

/// Images go to test/goldens/ci/ (next to the golden tests).
String _goldenPath(String fileName, String environmentName) =>
    'ci/\$fileName.png';
''';

const _dartTestYaml = '''
tags:
  golden:
    description: Alchemist golden tests (update with --update-goldens).
''';

String _goldenTest(
  String projectName,
  FeatureInfo feature,
  ScreenInfo screen, {
  required bool hasTheme,
}) =>
    '''
import 'package:alchemist/alchemist.dart';
import 'package:flutter/material.dart';
import 'package:$projectName/${screen.importPath}';

import '../helpers/test_app.dart';

Future<void> main() => goldenTest(
    '${screen.className} looks right in light and dark mode',
    fileName: '${screen.fileStem}',
    builder: () => GoldenTestGroup(
      scenarioConstraints: const BoxConstraints.tightFor(width: 360, height: 640),
      children: [
        for (final entry in testThemes.entries)
          GoldenTestScenario(
            name: entry.key,
            child: testApp(const ${screen.className}(), theme: entry.value),
          ),
      ],
    ),
  );
''';

// -------------------------------------------------------------- E2E tests --

String _integrationTest(String projectName) => '''
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:integration_test/integration_test.dart';
import 'package:$projectName/app/app_flutter_bunny.dart';
import 'package:$projectName/app/feature_menu.dart';
import 'package:$projectName/main.dart' as app;

/// Runs the real app on a device or simulator:
///   flutter test integration_test
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app starts on the home screen', (tester) async {
    app.main();

    // main() is async (it loads config before runApp), so pump until the
    // first screen is up.
    for (var i = 0; i < 100 && find.byType(FlutterBunnyScreen).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(FlutterBunnyScreen), findsOneWidget);

    // Open the first feature from the home screen's feature menu.
    final firstFeature = find.descendant(
      of: find.byType(FeatureMenu),
      matching: find.byType(ListTile),
    ).first;
    await tester.tap(firstFeature);
    await tester.pumpAndSettle();

    expect(find.byType(FeatureMenu), findsNothing);
  });
}
''';

String _patrolTest(String projectName) => '''
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:patrol/patrol.dart';
import 'package:$projectName/app/app_flutter_bunny.dart';
import 'package:$projectName/app/feature_menu.dart';
import 'package:$projectName/main.dart' as app;

/// Runs the real app on a device or simulator with Patrol:
///   patrol test -t patrol_test/app_test.dart
void main() {
  patrolTest('app starts on the home screen', (\$) async {
    app.main();

    await \$(FlutterBunnyScreen).waitUntilVisible();

    expect(\$(FlutterBunnyScreen), findsOneWidget);

    // Open the first feature from the home screen's feature menu.
    await \$(FeatureMenu).\$(ListTile).first.tap();

    expect(\$(FeatureMenu), findsNothing);
  });
}
''';

/// Android: Patrol's test runner, orchestrator and MainActivityTest. iOS
/// needs a RunnerUITests target, added in Xcode (see TESTING.md); its
/// source file is written here.
void _setUpPatrolNative(
  HookContext context, {
  required String projectName,
  required String applicationId,
}) {
  final gradle = File('$projectName/android/app/build.gradle.kts');
  if (gradle.existsSync()) {
    var content = gradle.readAsStringSync();
    if (!content.contains('PatrolJUnitRunner')) {
      content = content.replaceFirstMapped(
        RegExp(r'(defaultConfig\s*\{\n)'),
        (m) => '${m[1]}'
            '        testInstrumentationRunner = "pl.leancode.patrol.PatrolJUnitRunner"\n'
            '        testInstrumentationRunnerArguments["clearPackageData"] = "true"\n',
      );
      content = content.replaceFirstMapped(
        RegExp(r'^    buildTypes\s*\{', multiLine: true),
        (m) => '    testOptions {\n'
            '        execution = "ANDROIDX_TEST_ORCHESTRATOR"\n'
            '    }\n\n'
            '${m[0]}',
      );
      const orchestrator =
          '    androidTestUtil("androidx.test:orchestrator:1.5.1")\n';
      if (RegExp(r'^dependencies\s*\{', multiLine: true).hasMatch(content)) {
        content = content.replaceFirstMapped(
          RegExp(r'^dependencies\s*\{\n', multiLine: true),
          (m) => '${m[0]}$orchestrator',
        );
      } else {
        content = '${content.trimRight()}\n\ndependencies {\n$orchestrator}\n';
      }
      gradle.writeAsStringSync(content);
    }
  } else {
    context.logger.warn(
      'android/app/build.gradle.kts not found; set up Patrol for Android by hand.',
    );
  }

  final package = applicationId;
  final test = File(
    '$projectName/android/app/src/androidTest/java/${package.replaceAll('.', '/')}/MainActivityTest.java',
  );
  test.parent.createSync(recursive: true);
  test.writeAsStringSync('''
package $package;

import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.Parameterized;
import org.junit.runners.Parameterized.Parameters;
import pl.leancode.patrol.PatrolJUnitRunner;

@RunWith(Parameterized.class)
public class MainActivityTest {
    @Parameters(name = "{0}")
    public static Object[] testCases() {
        PatrolJUnitRunner instrumentation = (PatrolJUnitRunner) InstrumentationRegistry.getInstrumentation();
        instrumentation.setUp(MainActivity.class);
        instrumentation.waitForPatrolAppService();
        return instrumentation.listDartTests();
    }

    public MainActivityTest(String dartTestName) {
        this.dartTestName = dartTestName;
    }

    private final String dartTestName;

    @Test
    public void runDartTest() {
        PatrolJUnitRunner instrumentation = (PatrolJUnitRunner) InstrumentationRegistry.getInstrumentation();
        instrumentation.runDartTest(dartTestName);
    }
}
''');

  final uiTests = File('$projectName/ios/RunnerUITests/RunnerUITests.m');
  uiTests.parent.createSync(recursive: true);
  uiTests.writeAsStringSync('''
@import XCTest;
@import patrol;
@import ObjectiveC.runtime;

#if !defined(PATROL_INTEGRATION_TEST_IOS_RUNNER)
#import "PatrolIntegrationTestIosRunner.h"
#endif

PATROL_INTEGRATION_TEST_IOS_RUNNER(RunnerUITests)
''');
  // .gitignore entries for Patrol are in the brick's .gitignore.

  if (!addPatrolUiTestTarget(projectName, bundleIdentifier: applicationId)) {
    context.logger.warn(
      'Could not add the RunnerUITests target to ios/Runner.xcodeproj; '
      'follow the iOS steps in TESTING.md.',
    );
  }
}

// ------------------------------------------------------------ pubspec/docs --

void _addDevDependencies(
  String projectName, {
  required Set<TestKind> kinds,
  required E2eFramework framework,
}) {
  final file = File('$projectName/pubspec.yaml');
  if (!file.existsSync()) return;
  final content = file.readAsStringSync();

  final lines = <String>[
    if (kinds.contains(TestKind.unit) && !content.contains('  mocktail:'))
      "  mocktail: ^1.0.4",
    if (kinds.contains(TestKind.golden) && !content.contains('  alchemist:'))
      "  alchemist: '>=0.13.0 <0.16.0'",
    if (kinds.contains(TestKind.e2e) &&
        framework == E2eFramework.integrationTest &&
        !content.contains('  integration_test:'))
      '  integration_test:\n    sdk: flutter',
    if (kinds.contains(TestKind.e2e) &&
        framework == E2eFramework.patrol &&
        !content.contains('  patrol:'))
      "  patrol: ^4.10.0",
  ];
  if (lines.isEmpty) return;

  final anchor = RegExp(r'^dev_dependencies:\s*\n', multiLine: true);
  final match = anchor.firstMatch(content);
  final updated = match == null
      ? '${content.trimRight()}\n\ndev_dependencies:\n${lines.join('\n')}\n'
      : content.replaceRange(match.end, match.end, '${lines.join('\n')}\n');
  file.writeAsStringSync(updated);
}

void _addPatrolConfig(
  String projectName, {
  required String displayName,
  required String applicationId,
  required List<Flavor> flavors,
}) {
  final file = File('$projectName/pubspec.yaml');
  if (!file.existsSync()) return;
  final content = file.readAsStringSync();
  if (RegExp(r'^patrol:', multiLine: true).hasMatch(content)) return;

  final flavor = flavors.isEmpty ? null : flavors.first;
  final id = '$applicationId${flavor?.idSuffix ?? ''}';
  file.writeAsStringSync('''
${content.trimRight()}

patrol:
  app_name: ${flavor?.displayName ?? displayName}${flavor == null ? '' : '\n  flavor: ${flavor.name}'}
  android:
    package_name: $id
  ios:
    bundle_id: $id
''');
}

void _writeTestingDoc(
  String projectName, {
  required Set<TestKind> kinds,
  required E2eFramework framework,
  required List<Flavor> flavors,
}) {
  final flavorArg = flavors.isEmpty ? '' : ' --flavor ${flavors.first.name}';
  final sections = <String>[
    '''
# Testing

Generated by Flutter Bunny. Run everything except end-to-end tests with:

```sh
flutter test
```
''',
    '''
## Static analysis

```sh
flutter analyze
```

`analysis_options.yaml` holds the Bunny lint preset. The architecture rules
(features don't import each other, the domain layer stays pure, HTTP clients
only in `lib/core/network/`, ...) run as a test in `test/architecture/` and,
on Flutter 3.38+, as an analyzer plugin in `packages/bunny_lints/` so they
show in your IDE.
''',
    if (kinds.contains(TestKind.unit))
      '''
## Unit tests

`test/features/` and `test/core/`: models, repositories and use cases (with
[mocktail](https://pub.dev/packages/mocktail) mocks) and each feature's state
(view models, controllers, providers or reducers).
''',
    if (kinds.contains(TestKind.widget))
      '''
## Widget tests

`test/features/*/*_page_test.dart` / `*_view_test.dart`. Use
`tester.pumpApp(widget)` from `test/helpers/test_app.dart` to render a widget
with the app's theme${flavors.isEmpty ? '' : ''}.
''',
    if (kinds.contains(TestKind.golden))
      '''
## Golden tests

`test/goldens/`, using [Alchemist](https://pub.dev/packages/alchemist). Each
screen is captured in light and dark mode. After changing UI on purpose,
update the images and commit them:

```sh
flutter test --update-goldens --tags golden
```

Run only goldens with `flutter test --tags golden`, or skip them with
`flutter test --exclude-tags golden`.
''',
    if (kinds.contains(TestKind.e2e) &&
        framework == E2eFramework.integrationTest)
      '''
## End-to-end tests

`integration_test/` runs the real app on a device or simulator with
Flutter's `integration_test`:

```sh
flutter test integration_test$flavorArg
```
''',
    if (kinds.contains(TestKind.e2e) && framework == E2eFramework.patrol)
      '''
## End-to-end tests (Patrol)

`patrol_test/` runs the real app with [Patrol](https://patrol.leancode.co),
which can also tap native dialogs, permissions and notifications.

```sh
dart pub global activate patrol_cli
patrol test -t patrol_test/app_test.dart
```

Both platforms are set up: Android has Patrol's test runner, orchestrator
and `MainActivityTest.java`; iOS has a `RunnerUITests` UI test target in
`ios/Runner.xcodeproj` (built from `ios/RunnerUITests/RunnerUITests.m`).

iOS on a physical device needs signing for RunnerUITests; see
https://patrol.leancode.co/documentation/physical-ios-devices-setup.
''',
  ];
  File('$projectName/TESTING.md').writeAsStringSync(sections.join('\n'));
}
