/// Chopper layout, keyed by path under `lib/core/network/`.
Map<String, String> chopperNetworkFiles() => {
      'chopper_factory.dart': _factory,
      'api_call.dart': _apiCall,
      'interceptors/auth_interceptor.dart': _authInterceptor,
      'services/post_api.dart': _postApi,
      'services/post_service.dart': _postService,
    };

const _factory = r'''
import 'package:chopper/chopper.dart';
import 'package:flutter/foundation.dart';

import 'api_constants.dart';
import 'auth/token_storage.dart';
import 'interceptors/auth_interceptor.dart';
import 'services/post_api.dart';

/// Builds the app's [ChopperClient] with every generated service registered.
ChopperClient createChopperClient({TokenStorage? tokenStorage}) {
  return ChopperClient(
    baseUrl: Uri.parse(ApiConstants.baseUrl),
    services: [
      PostApi.create(),
      // Register new services here.
    ],
    converter: const JsonConverter(),
    errorConverter: const JsonConverter(),
    interceptors: [
      AuthInterceptor(tokenStorage ?? TokenStorage()),
      if (kDebugMode) const _DebugLogInterceptor(),
    ],
  );
}

class _DebugLogInterceptor implements Interceptor {
  const _DebugLogInterceptor();

  @override
  Future<Response<BodyType>> intercept<BodyType>(
    Chain<BodyType> chain,
  ) async {
    final response = await chain.proceed(chain.request);
    debugPrint(
      '${chain.request.method} ${chain.request.url} -> ${response.statusCode}',
    );
    return response;
  }
}
''';

const _authInterceptor = r'''
import 'package:chopper/chopper.dart';

import '../api_constants.dart';
import '../auth/token_storage.dart';

/// Adds default headers and the bearer token to every request.
class AuthInterceptor implements Interceptor {
  AuthInterceptor(this._tokenStorage, {this.onUnauthorized});

  final TokenStorage _tokenStorage;

  /// Called when the server rejects the token, for example to sign out.
  final Future<void> Function()? onUnauthorized;

  @override
  Future<Response<BodyType>> intercept<BodyType>(
    Chain<BodyType> chain,
  ) async {
    final token = await _tokenStorage.readAccessToken();
    final request = applyHeaders(chain.request, {
      ...ApiConstants.defaultHeaders,
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    });

    final response = await chain.proceed(request);
    if (response.statusCode == 401) {
      await onUnauthorized?.call();
    }
    return response;
  }
}
''';

const _apiCall = r'''
import 'dart:async' as async;
import 'dart:io';

import 'package:chopper/chopper.dart';

import 'exceptions/api_exception.dart';
import 'models/api_result.dart';

/// Runs a Chopper call and turns the [Response] into an [ApiResult], using
/// [parse] to build the model from the decoded JSON body.
Future<ApiResult<T>> apiCall<T, B>(
  Future<Response<B>> Function() request,
  T Function(B body) parse,
) async {
  try {
    final response = await request();
    final body = response.body;

    if (!response.isSuccessful || body == null) {
      return Failure(
        ApiException.fromStatusCode(
          response.statusCode,
          _message(response.error),
        ),
      );
    }
    return Success(parse(body), statusCode: response.statusCode);
  } on async.TimeoutException {
    return const Failure(TimeoutException());
  } on SocketException {
    return const Failure(NoConnectionException());
  } on FormatException catch (error) {
    return Failure(ParseException(error.message));
  } on TypeError catch (error) {
    return Failure(ParseException(error.toString()));
  }
}

String? _message(Object? error) {
  if (error is Map) {
    final message = error['message'] ?? error['error'];
    if (message is String) return message;
  }
  return null;
}
''';

const _postApi = r'''
import 'package:chopper/chopper.dart';

import '../api_constants.dart';

part 'post_api.chopper.dart';

/// Chopper API definition. Run `dart run build_runner build` after editing.
@ChopperApi(baseUrl: ApiConstants.posts)
abstract class PostApi extends ChopperService {
  static PostApi create([ChopperClient? client]) => _$PostApi(client);

  @GET()
  Future<Response<List<dynamic>>> getPosts();

  @GET(path: '/{id}')
  Future<Response<Map<String, dynamic>>> getPost(@Path() int id);

  @POST()
  Future<Response<Map<String, dynamic>>> createPost(
    @Body() Map<String, dynamic> body,
  );
}
''';

const _postService = r'''
// `show` avoids a clash between Chopper's @Post annotation and the Post model.
import 'package:chopper/chopper.dart' show ChopperClient;

import '../api_call.dart';
import '../models/api_result.dart';
import '../models/post.dart';
import 'post_api.dart';

/// Wraps the generated [PostApi] so callers get models in an [ApiResult].
class PostService {
  PostService(ChopperClient client) : _api = client.getService<PostApi>();

  final PostApi _api;

  Future<ApiResult<List<Post>>> getPosts() => apiCall(
        _api.getPosts,
        (body) => body
            .map((item) => Post.fromJson(item as Map<String, dynamic>))
            .toList(),
      );

  Future<ApiResult<Post>> getPost(int id) =>
      apiCall(() => _api.getPost(id), Post.fromJson);

  Future<ApiResult<Post>> createPost(Post post) =>
      apiCall(() => _api.createPost(post.toJson()), Post.fromJson);
}
''';
