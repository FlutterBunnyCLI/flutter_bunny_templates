import 'dart:io';

import 'package:mason/mason.dart';

/// Writes unit tests for the generated network layer's pure-Dart parts.
void generateNetworkTests(
  HookContext context,
  String projectName,
  List<dynamic> modules,
) {
  if (!modules.contains('Network Layer')) return;

  final file = File('$projectName/test/core/network/api_result_test.dart');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    _template.replaceAll('__PROJECT__', projectName),
  );
  context.logger.info('Created network layer tests');
}

const _template = r'''
import 'package:flutter_test/flutter_test.dart';
import 'package:__PROJECT__/core/network/exceptions/api_exception.dart';
import 'package:__PROJECT__/core/network/models/api_result.dart';
import 'package:__PROJECT__/core/network/models/post.dart';

void main() {
  group('ApiException.fromStatusCode', () {
    test('maps common status codes', () {
      expect(ApiException.fromStatusCode(400), isA<BadRequestException>());
      expect(ApiException.fromStatusCode(401), isA<UnauthorizedException>());
      expect(ApiException.fromStatusCode(404), isA<NotFoundException>());
      expect(ApiException.fromStatusCode(422), isA<ValidationException>());
      expect(ApiException.fromStatusCode(503), isA<ServerErrorException>());
    });

    test('keeps the status code and server message', () {
      final error = ApiException.fromStatusCode(418, 'Teapot');
      expect(error, isA<UnexpectedException>());
      expect(error.statusCode, 418);
      expect(error.message, 'Teapot');
    });
  });

  group('ApiResult', () {
    test('map transforms success data', () {
      const ApiResult<int> result = Success(2, statusCode: 200);
      final mapped = result.map((value) => value * 10);
      expect(mapped, isA<Success<int>>());
      expect(mapped.dataOrThrow, 20);
    });

    test('dataOrThrow throws the failure error', () {
      const ApiResult<int> result = Failure(NotFoundException());
      expect(() => result.dataOrThrow, throwsA(isA<NotFoundException>()));
    });
  });

  test('Post round-trips through JSON', () {
    const post = Post(id: 1, title: 'Hello', body: 'World', userId: 7);
    final copy = Post.fromJson(post.toJson());
    expect(copy.id, 1);
    expect(copy.title, 'Hello');
    expect(copy.userId, 7);
  });
}
''';
