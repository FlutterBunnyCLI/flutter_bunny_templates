import 'dart:io';

import 'package:flutter_bunny_cli/network_layer_generator.dart';
import 'package:flutter_bunny_cli/network_tests_generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('bunny_network_'));
  tearDown(() => root.deleteSync(recursive: true));

  group('ApiClientKind.parse', () {
    test('accepts labels and lowercase names', () {
      expect(ApiClientKind.parse('Retrofit'), ApiClientKind.retrofit);
      expect(ApiClientKind.parse('graphql'), ApiClientKind.graphql);
      expect(ApiClientKind.parse('HTTP'), ApiClientKind.http);
    });

    test('falls back to Dio', () {
      expect(ApiClientKind.parse(null), ApiClientKind.dio);
      expect(ApiClientKind.parse('soap'), ApiClientKind.dio);
    });

    test('only Retrofit and Chopper need codegen', () {
      expect(
        ApiClientKind.values.where((k) => k.usesCodegen),
        [ApiClientKind.retrofit, ApiClientKind.chopper],
      );
    });
  });

  const shared = [
    'api_constants.dart',
    'network_info.dart',
    'exceptions/api_exception.dart',
    'models/api_result.dart',
    'models/post.dart',
    'auth/token_storage.dart',
    'services/post_service.dart',
    'README.md',
  ];
  const perClient = {
    'Dio': ['api_client.dart', 'dio_factory.dart', 'interceptors/auth_interceptor.dart'],
    'HTTP': ['api_client.dart', 'auth_client.dart'],
    'Retrofit': ['dio_factory.dart', 'api_call.dart', 'services/post_api.dart'],
    'Chopper': ['chopper_factory.dart', 'api_call.dart', 'services/post_api.dart'],
    'GraphQL': ['graphql_factory.dart', 'graphql_call.dart', 'graphql/post_operations.dart'],
  };

  for (final entry in perClient.entries) {
    test('${entry.key} writes its network layer', () {
      final context = fakeContext({'api_client': entry.key});
      inDirectory(root, () {
        generateNetworkLayerService(context, 'app', ['Network Layer']);
      });
      final dir = Directory(p.join(root.path, 'app', 'lib', 'core', 'network'));
      for (final file in [...shared, ...entry.value]) {
        expect(File(p.join(dir.path, file)).existsSync(), isTrue,
            reason: '$file missing for ${entry.key}');
      }
    });
  }

  test('nothing is written without the Network Layer module', () {
    inDirectory(root, () {
      generateNetworkLayerService(fakeContext(), 'app', ['Theme Manager']);
      generateNetworkTests(fakeContext(), 'app', ['Theme Manager']);
    });
    expect(Directory(p.join(root.path, 'app')).existsSync(), isFalse);
  });

  test('network tests import the project package', () {
    inDirectory(root, () {
      generateNetworkTests(fakeContext(), 'my_app', ['Network Layer']);
    });
    final test = File(p.join(
      root.path, 'my_app', 'test', 'core', 'network', 'api_result_test.dart',
    )).readAsStringSync();
    expect(test, contains('package:my_app/core/network/models/api_result.dart'));
    expect(test, isNot(contains('__PROJECT__')));
  });
}
