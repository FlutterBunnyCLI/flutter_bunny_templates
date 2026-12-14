/// `package:http` layout, keyed by path under `lib/core/network/`.
Map<String, String> httpNetworkFiles() => {
      'api_client.dart': _apiClient,
      'auth_client.dart': _authClient,
      'services/post_service.dart': _postService,
    };

const _authClient = r'''
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api_constants.dart';
import 'auth/token_storage.dart';

/// An [http.Client] that adds default headers and the bearer token to every
/// request, and logs traffic in debug builds.
class AuthClient extends http.BaseClient {
  AuthClient({http.Client? inner, TokenStorage? tokenStorage})
      : _inner = inner ?? http.Client(),
        _tokenStorage = tokenStorage ?? TokenStorage();

  final http.Client _inner;
  final TokenStorage _tokenStorage;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    for (final header in ApiConstants.defaultHeaders.entries) {
      request.headers.putIfAbsent(header.key, () => header.value);
    }

    final token = await _tokenStorage.readAccessToken();
    if (token != null && token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $token';
    }

    final response = await _inner.send(request);
    if (kDebugMode) {
      debugPrint('${request.method} ${request.url} -> ${response.statusCode}');
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
''';

const _apiClient = r'''
import 'dart:async' as async;
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_constants.dart';
import 'auth_client.dart';
import 'exceptions/api_exception.dart';
import 'models/api_result.dart';

/// Small REST client on top of `package:http` that returns [ApiResult].
///
/// Each method takes a [parse] function that turns the decoded JSON body into
/// your model, so services stay one line per endpoint.
class ApiClient {
  ApiClient({http.Client? client, String? baseUrl})
      : _client = client ?? AuthClient(),
        _baseUrl = Uri.parse(baseUrl ?? ApiConstants.baseUrl);

  final http.Client _client;
  final Uri _baseUrl;

  Future<ApiResult<T>> get<T>(
    String path, {
    required T Function(dynamic json) parse,
    Map<String, String>? queryParameters,
  }) =>
      _send(() => _client.get(_uri(path, queryParameters)), parse);

  Future<ApiResult<T>> post<T>(
    String path, {
    required T Function(dynamic json) parse,
    Object? body,
  }) =>
      _send(
        () => _client.post(_uri(path), body: _encode(body)),
        parse,
      );

  Future<ApiResult<T>> put<T>(
    String path, {
    required T Function(dynamic json) parse,
    Object? body,
  }) =>
      _send(() => _client.put(_uri(path), body: _encode(body)), parse);

  Future<ApiResult<T>> patch<T>(
    String path, {
    required T Function(dynamic json) parse,
    Object? body,
  }) =>
      _send(() => _client.patch(_uri(path), body: _encode(body)), parse);

  Future<ApiResult<T>> delete<T>(
    String path, {
    required T Function(dynamic json) parse,
  }) =>
      _send(() => _client.delete(_uri(path)), parse);

  void close() => _client.close();

  Uri _uri(String path, [Map<String, String>? queryParameters]) =>
      _baseUrl.replace(
        path: '${_baseUrl.path}$path',
        queryParameters: queryParameters,
      );

  String? _encode(Object? body) => body == null ? null : jsonEncode(body);

  Future<ApiResult<T>> _send<T>(
    Future<http.Response> Function() request,
    T Function(dynamic json) parse,
  ) async {
    try {
      final response = await request().timeout(ApiConstants.receiveTimeout);
      final json = response.body.isEmpty ? null : jsonDecode(response.body);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return Failure(
          ApiException.fromStatusCode(response.statusCode, _message(json)),
        );
      }
      return Success(parse(json), statusCode: response.statusCode);
    } on async.TimeoutException {
      return const Failure(TimeoutException());
    } on http.ClientException {
      return const Failure(NoConnectionException());
    } on FormatException catch (error) {
      return Failure(ParseException(error.message));
    } on TypeError catch (error) {
      return Failure(ParseException(error.toString()));
    }
  }

  String? _message(Object? json) {
    if (json is Map) {
      final message = json['message'] ?? json['error'];
      if (message is String) return message;
    }
    return null;
  }
}
''';

const _postService = r'''
import '../api_client.dart';
import '../api_constants.dart';
import '../models/api_result.dart';
import '../models/post.dart';

/// Sample service: one method per endpoint, each returning [ApiResult].
class PostService {
  PostService(this._client);

  final ApiClient _client;

  Future<ApiResult<List<Post>>> getPosts() => _client.get(
        ApiConstants.posts,
        parse: (json) => (json as List)
            .map((item) => Post.fromJson(item as Map<String, dynamic>))
            .toList(),
      );

  Future<ApiResult<Post>> getPost(int id) => _client.get(
        '${ApiConstants.posts}/$id',
        parse: (json) => Post.fromJson(json as Map<String, dynamic>),
      );

  Future<ApiResult<Post>> createPost(Post post) => _client.post(
        ApiConstants.posts,
        body: post.toJson(),
        parse: (json) => Post.fromJson(json as Map<String, dynamic>),
      );
}
''';
