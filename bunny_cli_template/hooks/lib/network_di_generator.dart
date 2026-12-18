import 'dart:io';

import 'package:mason/mason.dart';

import 'network_layer_generator.dart';

/// Wires the network layer into the app's dependency injection:
///
/// - always: `lib/core/network/network_module.dart`, a composition root with
///   `NetworkModule.instance`
/// - Clean Architecture and Feature-First: registered in get_it via
///   `setupInjector()`, which `main()` now calls. Feature-First also
///   registers each feature's repository there
/// - Riverpod: `networkModuleProvider` and `postServiceProvider`
/// - GetX: `Get.put` in `main()`
///
/// Runs after `main.dart` is generated.
void integrateNetworkDependencies(
  HookContext context, {
  required String projectName,
  required String architecture,
  required String stateManagement,
  required List<dynamic> modules,
}) {
  final hasNetwork = modules.contains('Network Layer');
  final isClean = architecture == 'Clean Architecture';
  final isFeatureFirst = architecture == 'Feature-First';
  final injectorPath = isFeatureFirst
      ? 'core/di/injector.dart'
      : 'infrastructure/injector/injector.dart';
  final kind = ApiClientKind.parse(context.vars['api_client']);

  if (hasNetwork) {
    _write('$projectName/lib/core/network/network_module.dart', _module(kind));
  }

  if (isClean || isFeatureFirst) {
    _write(
      '$projectName/lib/$injectorPath',
      _injector(
        projectName,
        hasNetwork: hasNetwork,
        repositories: isFeatureFirst ? _featureRepositories(projectName) : [],
      ),
    );
    _addToMain(
      projectName,
      imports: ["import 'package:$projectName/$injectorPath';"],
      statement: '  // Register dependencies with get_it.\n  setupInjector();',
    );
  }

  if (!hasNetwork) return;

  if (stateManagement == 'Riverpod') {
    _write(
      '$projectName/lib/core/network/network_providers.dart',
      _riverpodProviders,
    );
  } else if (stateManagement == 'GetX' && !isClean && !isFeatureFirst) {
    _addToMain(
      projectName,
      imports: [
        "import 'package:get/get.dart';",
        "import 'package:$projectName/core/network/network_module.dart';",
      ],
      statement:
          '  // Make the network layer available through Get.find().\n'
          '  Get.put<NetworkModule>(NetworkModule.instance, permanent: true);',
    );
  }

  context.logger.info('Registered the network layer for dependency injection');
}

void _write(String path, String content) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

/// Inserts [statement] after `WidgetsFlutterBinding.ensureInitialized();`
/// and adds any missing [imports].
void _addToMain(
  String projectName, {
  required List<String> imports,
  required String statement,
}) {
  final file = File('$projectName/lib/main.dart');
  if (!file.existsSync()) return;
  var content = file.readAsStringSync();
  if (content.contains(statement.trim().split('\n').last.trim())) return;

  const anchor = 'WidgetsFlutterBinding.ensureInitialized();';
  final index = content.indexOf(anchor);
  if (index < 0) return;
  final insertAt = index + anchor.length;
  content = '${content.substring(0, insertAt)}\n$statement'
      '${content.substring(insertAt)}';

  final missing = imports.where((line) => !content.contains(line)).join('\n');
  if (missing.isNotEmpty) content = '$missing\n$content';
  file.writeAsStringSync(content);
}

/// Feature-First repositories: `lib/features/<f>/data/<f>_repository.dart`,
/// as (class name, import path).
List<(String, String)> _featureRepositories(String projectName) {
  final root = Directory('$projectName/lib/features');
  if (!root.existsSync()) return const [];
  final found = <(String, String)>[];
  for (final dir in root.listSync().whereType<Directory>()) {
    final name = dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final file = File('${dir.path}/data/${name}_repository.dart');
    if (!file.existsSync()) continue;
    final match =
        RegExp(r'^class (\w+Repository)\b', multiLine: true)
            .firstMatch(file.readAsStringSync());
    if (match == null) continue;
    found.add((
      match[1]!,
      'package:$projectName/features/$name/data/${name}_repository.dart',
    ));
  }
  found.sort((a, b) => a.$2.compareTo(b.$2));
  return found;
}

String _injector(
  String projectName, {
  required bool hasNetwork,
  required List<(String, String)> repositories,
}) {
  final imports = [
    "import 'package:get_it/get_it.dart';",
    if (hasNetwork) ...[
      "import 'package:$projectName/core/network/network_module.dart';",
      "import 'package:$projectName/core/network/services/post_service.dart';",
    ],
    for (final (_, path) in repositories) "import '$path';",
  ]..sort((a, b) {
      // dart: and other packages before the app's own imports.
      final own = "import 'package:$projectName/";
      final aOwn = a.startsWith(own), bOwn = b.startsWith(own);
      if (aOwn != bOwn) return aOwn ? 1 : -1;
      return a.compareTo(b);
    });

  final registrations = [
    if (hasNetwork) ...[
      '    ..registerSingleton<NetworkModule>(NetworkModule.instance)',
      '    ..registerLazySingleton<PostService>(\n'
          '      () => getIt<NetworkModule>().postService,\n'
          '    )',
    ],
    for (final (name, _) in repositories)
      '    ..registerLazySingleton<$name>($name.new)',
  ];
  final body = registrations.isEmpty
      ? '''
  // Register your services here, for example:
  // getIt.registerLazySingleton<AuthRepository>(() => AuthRepositoryImpl());'''
      : '''
  getIt
${registrations.join('\n')};

  // Register your own services here, for example:
  // getIt.registerLazySingleton<AuthRepository>(() => AuthRepositoryImpl());''';

  return '''
${imports.join('\n')}

/// The app's service locator.
final getIt = GetIt.instance;

/// Registers dependencies. Called from `main()` before `runApp`.
void setupInjector() {
$body
}
''';
}

const _riverpodProviders = r'''
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'network_module.dart';
import 'services/post_service.dart';

part 'network_providers.g.dart';

/// The shared network layer, exposed as `networkModuleProvider`. Override it
/// in tests with `networkModuleProvider.overrideWithValue(...)`.
@Riverpod(keepAlive: true)
NetworkModule networkModule(Ref ref) => NetworkModule.instance;

/// Exposed as `postServiceProvider`.
@Riverpod(keepAlive: true)
PostService postService(Ref ref) => ref.watch(networkModuleProvider).postService;
''';

String _module(ApiClientKind kind) {
  final (imports, members) = switch (kind) {
    ApiClientKind.dio => (
        "import 'api_client.dart';\nimport 'dio_factory.dart';",
        '  late final ApiClient apiClient =\n'
            '      ApiClient(dio: createDio(tokenStorage: tokenStorage));\n\n'
            '  late final PostService postService = PostService(apiClient);',
      ),
    ApiClientKind.http => (
        "import 'api_client.dart';\nimport 'auth_client.dart';",
        '  late final ApiClient apiClient =\n'
            '      ApiClient(client: AuthClient(tokenStorage: tokenStorage));\n\n'
            '  late final PostService postService = PostService(apiClient);',
      ),
    ApiClientKind.retrofit => (
        "import 'package:dio/dio.dart';\n\n"
            "import 'dio_factory.dart';\nimport 'services/post_api.dart';",
        '  late final Dio dio = createDio(tokenStorage: tokenStorage);\n\n'
            '  late final PostService postService = PostService(PostApi(dio));',
      ),
    ApiClientKind.chopper => (
        "import 'package:chopper/chopper.dart' show ChopperClient;\n\n"
            "import 'chopper_factory.dart';",
        '  late final ChopperClient chopperClient =\n'
            '      createChopperClient(tokenStorage: tokenStorage);\n\n'
            '  late final PostService postService = PostService(chopperClient);',
      ),
    ApiClientKind.graphql => (
        "import 'package:graphql/client.dart' show GraphQLClient;\n\n"
            "import 'graphql_factory.dart';",
        '  late final GraphQLClient graphQLClient =\n'
            '      createGraphQLClient(tokenStorage: tokenStorage);\n\n'
            '  late final PostService postService = PostService(graphQLClient);',
      ),
  };

  return '''
$imports
import 'auth/token_storage.dart';
import 'network_info.dart';
import 'services/post_service.dart';

/// Builds the network layer once and shares it across the app.
///
/// Use [NetworkModule.instance] directly, or through the app's dependency
/// injection. Add a getter here for each new service.
class NetworkModule {
  NetworkModule({TokenStorage? tokenStorage})
      : tokenStorage = tokenStorage ?? TokenStorage();

  static final NetworkModule instance = NetworkModule();

  final TokenStorage tokenStorage;

  late final NetworkInfo networkInfo = NetworkInfoImpl();

$members
}
''';
}
