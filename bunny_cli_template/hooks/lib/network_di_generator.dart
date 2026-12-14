import 'dart:io';

import 'package:mason/mason.dart';

import 'network_layer_generator.dart';

/// Wires the network layer into the app's dependency injection:
///
/// - always: `lib/core/network/network_module.dart`, a composition root with
///   `NetworkModule.instance`
/// - Clean Architecture: registered in get_it via `setupInjector()`, which
///   `main()` now calls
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
  final kind = ApiClientKind.parse(context.vars['api_client']);

  if (hasNetwork) {
    _write('$projectName/lib/core/network/network_module.dart', _module(kind));
  }

  if (isClean) {
    _write(
      '$projectName/lib/infrastructure/injector/injector.dart',
      _injector(projectName, hasNetwork: hasNetwork),
    );
    _addToMain(
      projectName,
      imports: ["import 'package:$projectName/infrastructure/injector/injector.dart';"],
      statement: '  // Register dependencies with get_it.\n  setupInjector();',
    );
  }

  if (!hasNetwork) return;

  if (stateManagement == 'Riverpod') {
    _write(
      '$projectName/lib/core/network/network_providers.dart',
      _riverpodProviders,
    );
  } else if (stateManagement == 'GetX' && !isClean) {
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

String _injector(String projectName, {required bool hasNetwork}) {
  if (!hasNetwork) {
    return '''
import 'package:get_it/get_it.dart';

/// The app's service locator.
final getIt = GetIt.instance;

/// Registers dependencies. Called from `main()` before `runApp`.
void setupInjector() {
  // Register your services here, for example:
  // getIt.registerLazySingleton<AuthRepository>(() => AuthRepositoryImpl());
}
''';
  }
  return '''
import 'package:get_it/get_it.dart';
import 'package:$projectName/core/network/network_module.dart';
import 'package:$projectName/core/network/services/post_service.dart';

/// The app's service locator.
final getIt = GetIt.instance;

/// Registers dependencies. Called from `main()` before `runApp`.
void setupInjector() {
  getIt
    ..registerSingleton<NetworkModule>(NetworkModule.instance)
    ..registerLazySingleton<PostService>(
      () => getIt<NetworkModule>().postService,
    );

  // Register your own services here, for example:
  // getIt.registerLazySingleton<AuthRepository>(() => AuthRepositoryImpl());
}
''';
}

const _riverpodProviders = r'''
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'network_module.dart';
import 'services/post_service.dart';

/// The shared network layer. Override it in tests with
/// `networkModuleProvider.overrideWithValue(...)`.
final networkModuleProvider = Provider<NetworkModule>(
  (ref) => NetworkModule.instance,
);

final postServiceProvider = Provider<PostService>(
  (ref) => ref.watch(networkModuleProvider).postService,
);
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
