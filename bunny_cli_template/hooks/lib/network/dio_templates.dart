/// Dio and Retrofit (Dio + generated services) layouts, keyed by path under
/// `lib/core/network/`.
Map<String, String> dioNetworkFiles() => {
      ..._dioCore,
      'api_client.dart': _dioApiClient,
      'services/post_service.dart': _dioPostService,
    };

Map<String, String> retrofitNetworkFiles() => {
      ..._dioCore,
      'api_call.dart': _retrofitApiCall,
      'services/post_api.dart': _retrofitPostApi,
      'services/post_service.dart': _retrofitPostService,
    };

const _dioCore = {
  'dio_factory.dart': _dioFactory,
  'dio_error_mapper.dart': _dioErrorMapper,
  'interceptors/auth_interceptor.dart': _dioAuthInterceptor,
};

const _dioFactory = r'''
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_constants.dart';
import 'auth/token_storage.dart';
import 'interceptors/auth_interceptor.dart';

/// Builds the app's single configured [Dio] instance.
Dio createDio({TokenStorage? tokenStorage, String? baseUrl}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: baseUrl ?? ApiConstants.baseUrl,
      connectTimeout: ApiConstants.connectTimeout,
      receiveTimeout: ApiConstants.receiveTimeout,
      headers: ApiConstants.defaultHeaders,
    ),
  );

  dio.interceptors.add(AuthInterceptor(tokenStorage ?? TokenStorage()));

  if (kDebugMode) {
    dio.interceptors.add(
      LogInterceptor(requestBody: true, responseBody: true),
    );
  }

  return dio;
}
''';

const _dioErrorMapper = r'''
import 'dart:io';

import 'package:dio/dio.dart';

import 'exceptions/api_exception.dart';

/// Converts anything Dio throws into an [ApiException].
ApiException mapDioError(Object error) {
  if (error is ApiException) return error;
  if (error is! DioException) {
    return error is FormatException || error is TypeError
        ? ParseException(error.toString())
        : UnexpectedException(error.toString());
  }

  return switch (error.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout =>
      const TimeoutException(),
    DioExceptionType.cancel => const CancelledException(),
    DioExceptionType.badCertificate => const BadCertificateException(),
    DioExceptionType.connectionError => const NoConnectionException(),
    DioExceptionType.badResponse => ApiException.fromStatusCode(
        error.response?.statusCode ?? 0,
        _serverMessage(error.response?.data),
      ),
    _ => error.error is SocketException
        ? const NoConnectionException()
        : UnexpectedException(error.message ?? 'Unexpected error'),
  };
}

String? _serverMessage(Object? data) {
  if (data is Map) {
    final message = data['message'] ?? data['error'];
    if (message is String) return message;
  }
  return null;
}
''';

const _dioAuthInterceptor = r'''
import 'package:dio/dio.dart';

import '../auth/token_storage.dart';

/// Adds the bearer token to every request and reports 401 responses.
class AuthInterceptor extends Interceptor {
  AuthInterceptor(this._tokenStorage, {this.onUnauthorized});

  final TokenStorage _tokenStorage;

  /// Called when the server rejects the token, for example to sign out or
  /// refresh it. Token refresh with retry can be added here.
  final Future<void> Function()? onUnauthorized;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final token = await _tokenStorage.readAccessToken();
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    if (err.response?.statusCode == 401) {
      await onUnauthorized?.call();
    }
    handler.next(err);
  }
}
''';

const _dioApiClient = r'''
import 'package:dio/dio.dart';

import 'dio_error_mapper.dart';
import 'dio_factory.dart';
import 'models/api_result.dart';

/// Thin wrapper around [Dio] that returns [ApiResult] instead of throwing.
///
/// Each method takes a [parse] function that turns the decoded JSON body into
/// your model, so services stay one line per endpoint.
class ApiClient {
  ApiClient({Dio? dio}) : dio = dio ?? createDio();

  final Dio dio;

  Future<ApiResult<T>> get<T>(
    String path, {
    required T Function(dynamic json) parse,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) =>
      _send(
        () => dio.get<dynamic>(
          path,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        ),
        parse,
      );

  Future<ApiResult<T>> post<T>(
    String path, {
    required T Function(dynamic json) parse,
    Object? data,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) =>
      _send(
        () => dio.post<dynamic>(
          path,
          data: data,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        ),
        parse,
      );

  Future<ApiResult<T>> put<T>(
    String path, {
    required T Function(dynamic json) parse,
    Object? data,
    CancelToken? cancelToken,
  }) =>
      _send(
        () => dio.put<dynamic>(path, data: data, cancelToken: cancelToken),
        parse,
      );

  Future<ApiResult<T>> patch<T>(
    String path, {
    required T Function(dynamic json) parse,
    Object? data,
    CancelToken? cancelToken,
  }) =>
      _send(
        () => dio.patch<dynamic>(path, data: data, cancelToken: cancelToken),
        parse,
      );

  Future<ApiResult<T>> delete<T>(
    String path, {
    required T Function(dynamic json) parse,
    Object? data,
    CancelToken? cancelToken,
  }) =>
      _send(
        () => dio.delete<dynamic>(path, data: data, cancelToken: cancelToken),
        parse,
      );

  Future<ApiResult<T>> _send<T>(
    Future<Response<dynamic>> Function() request,
    T Function(dynamic json) parse,
  ) async {
    try {
      final response = await request();
      return Success(parse(response.data), statusCode: response.statusCode);
    } catch (error) {
      return Failure(mapDioError(error));
    }
  }
}
''';

const _dioPostService = r'''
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
        data: post.toJson(),
        parse: (json) => Post.fromJson(json as Map<String, dynamic>),
      );
}
''';

const _retrofitApiCall = r'''
import 'dio_error_mapper.dart';
import 'models/api_result.dart';

/// Runs a Retrofit call and converts thrown errors into a [Failure].
Future<ApiResult<T>> apiCall<T>(Future<T> Function() request) async {
  try {
    return Success(await request());
  } catch (error) {
    return Failure(mapDioError(error));
  }
}
''';

const _retrofitPostApi = r'''
import 'package:dio/dio.dart';
import 'package:retrofit/retrofit.dart';

import '../api_constants.dart';
import '../models/post.dart';

part 'post_api.g.dart';

/// Retrofit API definition. Run `dart run build_runner build` after editing.
@RestApi()
abstract class PostApi {
  factory PostApi(Dio dio, {String? baseUrl}) = _PostApi;

  @GET(ApiConstants.posts)
  Future<List<Post>> getPosts();

  @GET('${ApiConstants.posts}/{id}')
  Future<Post> getPost(@Path('id') int id);

  @POST(ApiConstants.posts)
  Future<Post> createPost(@Body() Post post);
}
''';

const _retrofitPostService = r'''
import '../api_call.dart';
import '../models/api_result.dart';
import '../models/post.dart';
import 'post_api.dart';

/// Wraps the generated [PostApi] so callers get [ApiResult] instead of
/// exceptions.
class PostService {
  PostService(this._api);

  final PostApi _api;

  Future<ApiResult<List<Post>>> getPosts() => apiCall(_api.getPosts);

  Future<ApiResult<Post>> getPost(int id) => apiCall(() => _api.getPost(id));

  Future<ApiResult<Post>> createPost(Post post) =>
      apiCall(() => _api.createPost(post));
}
''';
