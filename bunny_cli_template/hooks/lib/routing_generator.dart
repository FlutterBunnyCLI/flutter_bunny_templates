import 'dart:io';

import 'package:mason/mason.dart';

import 'flutter_release.dart';
import 'testing/feature_scan.dart';
import 'utils.dart';

/// Routing setups `create` can generate.
enum RoutingKind {
  navigator('Navigator'),
  goRouter('go_router'),
  autoRoute('auto_route'),
  getx('GetX');

  const RoutingKind(this.label);

  final String label;

  /// Parses the `routing` brick variable. GetX apps use GetX routing unless
  /// Navigator was asked for; go_router and auto_route need MaterialApp, so
  /// they fall back to GetX routing there.
  static RoutingKind parse(Object? value, {required String stateManagement}) {
    final text = '${value ?? ''}'.toLowerCase().replaceAll(RegExp('[ _-]'), '');
    final kind = switch (text) {
      'gorouter' => RoutingKind.goRouter,
      'autoroute' => RoutingKind.autoRoute,
      'getx' || 'get' => RoutingKind.getx,
      'navigator' => RoutingKind.navigator,
      _ => null,
    };
    if (stateManagement == 'GetX') {
      return kind == RoutingKind.navigator ? kind! : RoutingKind.getx;
    }
    return kind == null || kind == RoutingKind.getx ? RoutingKind.navigator : kind;
  }
}

/// One route: the home screen or a feature screen.
class _Route {
  const _Route({
    required this.name,
    required this.path,
    required this.title,
    required this.className,
    required this.importPath,
  });

  final String name;
  final String path;
  final String title;
  final String className;
  final String importPath;

  /// auto_route route class, set with @RoutePage(name: ...):
  /// `SettingsPage` / `SettingsView` -> `SettingsRoute`.
  String get autoRouteName =>
      '${className.replaceFirst(RegExp(r'(Page|Screen|View)$'), '')}Route';
}

/// Adds routing for every feature screen with the chosen [kind]:
///
/// - `lib/core/routes/route_constants.dart`: one path per screen
/// - `lib/core/routes/app_router.dart`: the router for [kind]
/// - `lib/core/routes/app_navigator.dart`: `AppNavigator.open(context, path)`
/// - `lib/app/feature_menu.dart`: links to every feature on the home screen
/// - `App` wired to the router
///
/// Runs after the features, the app and the home screen are generated.
void generateRouting(
  HookContext context, {
  required String projectName,
  required String stateManagement,
  required FlutterRelease release,
}) {
  final kind = RoutingKind.parse(
    context.vars['routing'],
    stateManagement: stateManagement,
  );
  context.vars['routing'] = kind.label;

  final routes = <_Route>[
    const _Route(
      name: 'home',
      path: '/',
      title: 'Home',
      className: 'FlutterBunnyScreen',
      importPath: 'app/app_flutter_bunny.dart',
    ),
    for (final feature in scanFeatures(projectName))
      if (feature.screens.isNotEmpty)
        _Route(
          name: toCamelCase(feature.name),
          path: '/${feature.name.replaceAll('_', '-')}',
          title: feature.screens.first.title ?? _titleCase(feature.name),
          className: feature.screens.first.className,
          importPath: feature.screens.first.importPath,
        ),
  ];
  final featureRoutes = routes.skip(1).toList();

  _write('$projectName/lib/core/routes/route_constants.dart', _constants(routes));
  _write(
    '$projectName/lib/core/routes/app_router.dart',
    switch (kind) {
      RoutingKind.navigator => _navigatorRouter(projectName, routes),
      RoutingKind.goRouter => _goRouter(projectName, routes),
      RoutingKind.autoRoute => _autoRouter(routes),
      RoutingKind.getx => _getxPages(projectName, routes),
    },
  );
  _write('$projectName/lib/core/routes/app_navigator.dart', _navigator(kind));
  _write(
    '$projectName/lib/app/feature_menu.dart',
    _featureMenu(projectName, featureRoutes),
  );

  if (kind == RoutingKind.autoRoute) {
    for (final route in routes) {
      _addRoutePage(
        '$projectName/lib/${route.importPath}',
        route.className,
        route.autoRouteName,
      );
    }
  }
  _wireApp(projectName, kind);
  _addMenuToHome(projectName);
  _addDependencies(projectName, kind, release);

  context.logger.info(
    'Routing: ${kind.label} (${featureRoutes.length} feature routes)',
  );
}

String _constants(List<_Route> routes) => '''
/// Paths of the app's screens.
class RouteConstants {
  RouteConstants._();

${routes.map((r) => "  /// ${r.title}\n  static const String ${r.name} = '${r.path}';").join('\n\n')}

  /// Feature screens, in menu order: (path, title).
  static const List<(String, String)> features = [
${routes.skip(1).map((r) => "    (${r.name}, '${r.title.replaceAll("'", r"\'")}'),").join('\n')}
  ];
}
''';

String _imports(String projectName, List<_Route> routes) => routes
    .map((r) => "import 'package:$projectName/${r.importPath}';")
    .toSet()
    .join('\n');

String _navigatorRouter(String projectName, List<_Route> routes) => '''
import 'package:flutter/material.dart';
${_imports(projectName, routes)}

import 'route_constants.dart';

/// Named routes for MaterialApp.onGenerateRoute.
class AppRouter {
  AppRouter._();

  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    final Widget page = switch (settings.name) {
${routes.map((r) => '      RouteConstants.${r.name} => const ${r.className}(),').join('\n')}
      _ => const NotFoundPage(),
    };
    return MaterialPageRoute<void>(settings: settings, builder: (_) => page);
  }
}

/// Shown for paths no route matches.
class NotFoundPage extends StatelessWidget {
  const NotFoundPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Not found')),
      body: const Center(child: Text('This page does not exist.')),
    );
  }
}
''';

String _goRouter(String projectName, List<_Route> routes) => '''
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
${_imports(projectName, routes)}

import 'route_constants.dart';

/// The app's routes, used by MaterialApp.router.
final appRouter = GoRouter(
  initialLocation: RouteConstants.home,
  routes: [
${routes.map((r) => '    GoRoute(\n      path: RouteConstants.${r.name},\n      builder: (context, state) => const ${r.className}(),\n    ),').join('\n')}
  ],
  errorBuilder: (context, state) => const NotFoundPage(),
);

/// Shown for paths no route matches.
class NotFoundPage extends StatelessWidget {
  const NotFoundPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Not found')),
      body: const Center(child: Text('This page does not exist.')),
    );
  }
}
''';

String _autoRouter(List<_Route> routes) => '''
import 'package:auto_route/auto_route.dart';

import 'app_router.gr.dart';
import 'route_constants.dart';

/// The app's routes. Screens are annotated with @RoutePage(); run
/// `dart run build_runner build` after adding one to regenerate
/// app_router.gr.dart.
@AutoRouterConfig()
class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
${routes.map((r) => '        AutoRoute(\n          page: ${r.autoRouteName}.page,\n          path: RouteConstants.${r.name},${r.name == 'home' ? '\n          initial: true,' : ''}\n        ),').join('\n')}
      ];
}

/// The app's router, used by MaterialApp.router.
final appRouter = AppRouter();
''';

String _getxPages(String projectName, List<_Route> routes) => '''
import 'package:get/get.dart';
${_imports(projectName, routes)}

import 'route_constants.dart';

/// Pages for GetMaterialApp.getPages.
class AppPages {
  AppPages._();

  static final List<GetPage<dynamic>> pages = [
${routes.map((r) => '    GetPage<dynamic>(\n      name: RouteConstants.${r.name},\n      page: () => const ${r.className}(),\n    ),').join('\n')}
  ];
}
''';

String _navigator(RoutingKind kind) => '''
${switch (kind) {
      RoutingKind.navigator => "import 'package:flutter/material.dart';",
      RoutingKind.goRouter =>
        "import 'package:flutter/widgets.dart';\nimport 'package:go_router/go_router.dart';",
      RoutingKind.autoRoute =>
        "import 'package:auto_route/auto_route.dart';\nimport 'package:flutter/widgets.dart';",
      RoutingKind.getx =>
        "import 'package:flutter/widgets.dart';\nimport 'package:get/get.dart';",
    }}

/// Navigation by path, so screens don't depend on the routing package.
class AppNavigator {
  AppNavigator._();

  /// Opens the screen at [path] (see RouteConstants).
  static Future<void> open(BuildContext context, String path) async {
    ${switch (kind) {
      RoutingKind.navigator => 'await Navigator.of(context).pushNamed(path);',
      RoutingKind.goRouter => 'await context.push<void>(path);',
      RoutingKind.autoRoute => 'await context.router.pushPath<void>(path);',
      RoutingKind.getx => 'await Get.toNamed<void>(path);',
    }}
  }
}
''';

String _featureMenu(String projectName, List<_Route> routes) => '''
import 'package:flutter/material.dart';
import 'package:$projectName/core/routes/app_navigator.dart';
import 'package:$projectName/core/routes/route_constants.dart';

/// Links to every feature screen.
class FeatureMenu extends StatelessWidget {
  const FeatureMenu({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Features', style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (path, title) in RouteConstants.features)
                ListTile(
                  key: ValueKey('feature-menu-\$path'),
                  title: Text(title),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => AppNavigator.open(context, path),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
''';

/// Adds `@RoutePage(name: routeName)` to [className] in [path].
void _addRoutePage(String path, String className, String routeName) {
  final file = File(path);
  if (!file.existsSync()) return;
  var content = file.readAsStringSync();
  if (content.contains('@RoutePage(')) return;
  content = content.replaceFirst(
    RegExp('^class $className ', multiLine: true),
    "@RoutePage(name: '$routeName')\nclass $className ",
  );
  content = "import 'package:auto_route/auto_route.dart';\n$content";
  file.writeAsStringSync(content);
}

/// Points the App widget at the router instead of a fixed home screen.
void _wireApp(String projectName, RoutingKind kind) {
  final file = File('$projectName/lib/app/app.dart');
  if (!file.existsSync()) return;
  var content = file.readAsStringSync();
  const home = 'home: const FlutterBunnyScreen(),';
  if (!content.contains(home)) return;

  switch (kind) {
    case RoutingKind.navigator:
      content = content.replaceFirst(
        home,
        'initialRoute: RouteConstants.home,\n'
        '      onGenerateRoute: AppRouter.onGenerateRoute,',
      );
    case RoutingKind.goRouter || RoutingKind.autoRoute:
      content = content
          .replaceFirst(RegExp(r'\bMaterialApp\('), 'MaterialApp.router(')
          .replaceFirst(
            home,
            kind == RoutingKind.goRouter
                ? 'routerConfig: appRouter,'
                : 'routerConfig: appRouter.config(),',
          );
    case RoutingKind.getx:
      content = content.replaceFirst(
        home,
        'initialRoute: RouteConstants.home,\n      getPages: AppPages.pages,',
      );
  }
  final imports = [
    "import 'package:$projectName/core/routes/app_router.dart';",
    if (kind != RoutingKind.goRouter && kind != RoutingKind.autoRoute)
      "import 'package:$projectName/core/routes/route_constants.dart';",
  ];
  final firstImport = RegExp(r'^import ', multiLine: true).firstMatch(content);
  final at = firstImport?.start ?? 0;
  content = content.replaceRange(at, at, '${imports.join('\n')}\n');
  // The home screen is now reached through the router.
  content = content.replaceFirst(
    RegExp("import 'package:$projectName/app/app_flutter_bunny.dart';\\n"),
    '',
  );
  file.writeAsStringSync(content);
}

/// Shows the feature menu at the top of the home screen.
void _addMenuToHome(String projectName) {
  final file = File('$projectName/lib/app/app_flutter_bunny.dart');
  if (!file.existsSync()) return;
  var content = file.readAsStringSync();
  if (content.contains('FeatureMenu()')) return;
  final body = content.indexOf('body: SingleChildScrollView(');
  if (body < 0) return;
  final children = RegExp(r'children: \[\n').firstMatch(content.substring(body));
  if (children == null) return;
  final at = body + children.end;
  content = content.replaceRange(
    at,
    at,
    '              const FeatureMenu(),\n\n'
    '              const SizedBox(height: 30),\n\n',
  );
  content =
      "import 'package:$projectName/app/feature_menu.dart';\n$content";
  file.writeAsStringSync(content);
}

void _addDependencies(String projectName, RoutingKind kind, FlutterRelease release) {
  final file = File('$projectName/pubspec.yaml');
  if (!file.existsSync()) return;
  var content = file.readAsStringSync();
  // From go_router 18 and auto_route 11.2 these build on material_ui, which
  // generated apps only use from Flutter 3.47.
  final modern = release.usesMaterialUi;
  final deps = switch (kind) {
    RoutingKind.goRouter =>
      modern ? "  go_router: ^18.0.0" : "  go_router: '>=14.0.0 <18.0.0'",
    // auto_route 10.2+ uses MediaQuery.heightOf (Flutter 3.35+).
    RoutingKind.autoRoute => modern
        ? '  auto_route: ^11.2.0'
        : release.hasActiveThumbColor
            ? "  auto_route: '>=10.0.0 <11.2.0'"
            : "  auto_route: '>=10.0.0 <10.2.0'",
    _ => null,
  };
  if (deps != null && !content.contains(deps.trim().split(':').first)) {
    content = content.replaceFirstMapped(
      RegExp(r'^dependencies:\s*\n', multiLine: true),
      (m) => '${m[0]}$deps\n',
    );
  }
  if (kind == RoutingKind.autoRoute && !content.contains('auto_route_generator')) {
    content = content.replaceFirstMapped(
      RegExp(r'^dev_dependencies:\s*\n', multiLine: true),
      (m) => "${m[0]}  auto_route_generator: '>=10.0.0 <11.0.0'\n",
    );
  }
  file.writeAsStringSync(content);
}

void _write(String path, String content) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

String _titleCase(String snake) => snake
    .split('_')
    .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');
