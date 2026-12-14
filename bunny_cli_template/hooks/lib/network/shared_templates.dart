/// Files every API client option generates, keyed by path under
/// `lib/core/network/`.
///
/// Templates are raw strings so generated code needs no `$` escaping.
Map<String, String> sharedNetworkFiles({required bool graphql}) => {
      'api_constants.dart': graphql ? _graphqlConstants : _restConstants,
      'network_info.dart': _networkInfo,
      'exceptions/api_exception.dart': _apiException,
      'models/api_result.dart': _apiResult,
      'models/post.dart': _post,
      'auth/token_storage.dart': _tokenStorage,
    };

const _restConstants = r'''
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Endpoints and defaults for the REST API.
///
/// The base URL comes from `API_BASE_URL` in the loaded `.env` file (one per
/// flavor when flavors are on), then `--dart-define=API_BASE_URL=...`, then
/// JSONPlaceholder so the sample [PostService] works out of the box.
abstract final class ApiConstants {
  static String get baseUrl =>
      (dotenv.isInitialized ? dotenv.maybeGet('API_BASE_URL') : null) ??
      const String.fromEnvironment(
        'API_BASE_URL',
        defaultValue: 'https://jsonplaceholder.typicode.com',
      );

  static const Duration connectTimeout = Duration(seconds: 30);
  static const Duration receiveTimeout = Duration(seconds: 30);

  static const String posts = '/posts';

  static const Map<String, String> defaultHeaders = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };
}
''';

const _graphqlConstants = r'''
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Endpoint and defaults for the GraphQL API.
///
/// The URL comes from `GRAPHQL_URL` in the loaded `.env` file (one per flavor
/// when flavors are on), then `--dart-define=GRAPHQL_URL=...`, then
/// GraphQLZero (a public demo API) so the sample [PostService] works.
abstract final class ApiConstants {
  static String get graphqlUrl =>
      (dotenv.isInitialized ? dotenv.maybeGet('GRAPHQL_URL') : null) ??
      const String.fromEnvironment(
        'GRAPHQL_URL',
        defaultValue: 'https://graphqlzero.almansi.me/api',
      );

  static const Duration timeout = Duration(seconds: 30);
}
''';

const _networkInfo = r'''
import 'package:internet_connection_checker/internet_connection_checker.dart';

/// Reports whether the device can reach the internet.
abstract interface class NetworkInfo {
  Future<bool> get isConnected;
}

class NetworkInfoImpl implements NetworkInfo {
  NetworkInfoImpl([InternetConnectionChecker? checker])
      : _checker = checker ?? InternetConnectionChecker.instance;

  final InternetConnectionChecker _checker;

  @override
  Future<bool> get isConnected => _checker.hasConnection;
}
''';

const _apiException = r'''
/// Every failure the network layer can return, whichever HTTP client made the
/// request. Switch over it exhaustively:
///
/// ```dart
/// final message = switch (error) {
///   UnauthorizedException() => 'Please sign in again',
///   NoConnectionException() => 'You are offline',
///   _ => error.message,
/// };
/// ```
sealed class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  /// Maps an HTTP status code to the matching exception.
  factory ApiException.fromStatusCode(int statusCode, [String? serverMessage]) {
    return switch (statusCode) {
      400 => BadRequestException(serverMessage),
      401 => UnauthorizedException(serverMessage),
      403 => ForbiddenException(serverMessage),
      404 => NotFoundException(serverMessage),
      409 => ConflictException(serverMessage),
      422 => ValidationException(serverMessage),
      429 => TooManyRequestsException(serverMessage),
      >= 500 && < 600 => ServerErrorException(statusCode, serverMessage),
      _ => UnexpectedException(
          serverMessage ?? 'Request failed with status $statusCode',
          statusCode: statusCode,
        ),
    };
  }

  @override
  String toString() => '$runtimeType($statusCode): $message';
}

final class BadRequestException extends ApiException {
  const BadRequestException([String? message])
      : super(message ?? 'Bad request', statusCode: 400);
}

final class UnauthorizedException extends ApiException {
  const UnauthorizedException([String? message])
      : super(message ?? 'Unauthorized', statusCode: 401);
}

final class ForbiddenException extends ApiException {
  const ForbiddenException([String? message])
      : super(message ?? 'Forbidden', statusCode: 403);
}

final class NotFoundException extends ApiException {
  const NotFoundException([String? message])
      : super(message ?? 'Not found', statusCode: 404);
}

final class ConflictException extends ApiException {
  const ConflictException([String? message])
      : super(message ?? 'Conflict', statusCode: 409);
}

final class ValidationException extends ApiException {
  const ValidationException([String? message])
      : super(message ?? 'Validation failed', statusCode: 422);
}

final class TooManyRequestsException extends ApiException {
  const TooManyRequestsException([String? message])
      : super(message ?? 'Too many requests', statusCode: 429);
}

final class ServerErrorException extends ApiException {
  const ServerErrorException(int statusCode, [String? message])
      : super(message ?? 'Server error', statusCode: statusCode);
}

final class TimeoutException extends ApiException {
  const TimeoutException() : super('The request timed out');
}

final class NoConnectionException extends ApiException {
  const NoConnectionException() : super('No internet connection');
}

final class CancelledException extends ApiException {
  const CancelledException() : super('The request was cancelled');
}

final class BadCertificateException extends ApiException {
  const BadCertificateException() : super('Invalid server certificate');
}

final class ParseException extends ApiException {
  const ParseException([String? message])
      : super(message ?? 'Could not read the server response');
}

final class UnexpectedException extends ApiException {
  const UnexpectedException(super.message, {super.statusCode});
}
''';

const _apiResult = r'''
import '../exceptions/api_exception.dart';

/// The outcome of a network call: either [Success] with data or [Failure]
/// with an [ApiException]. Services return this instead of throwing.
///
/// ```dart
/// switch (await postService.getPosts()) {
///   case Success(:final data):
///     showPosts(data);
///   case Failure(:final error):
///     showError(error.message);
/// }
/// ```
sealed class ApiResult<T> {
  const ApiResult();

  /// Returns the data, or throws the [ApiException] on failure.
  T get dataOrThrow => switch (this) {
        Success(:final data) => data,
        Failure(:final error) => throw error,
      };

  /// Transforms the data of a [Success], keeping a [Failure] as it is.
  ApiResult<R> map<R>(R Function(T data) transform) => switch (this) {
        Success(:final data, :final statusCode) =>
          Success(transform(data), statusCode: statusCode),
        Failure(:final error) => Failure(error),
      };
}

final class Success<T> extends ApiResult<T> {
  const Success(this.data, {this.statusCode});

  final T data;
  final int? statusCode;
}

final class Failure<T> extends ApiResult<T> {
  const Failure(this.error);

  final ApiException error;
}
''';

const _post = r'''
/// Sample model used by the generated [PostService]. Replace it with your own
/// models; keep the `fromJson` / `toJson` shape so services can parse them.
class Post {
  const Post({
    required this.id,
    required this.title,
    required this.body,
    this.userId,
  });

  factory Post.fromJson(Map<String, dynamic> json) => Post(
        id: int.parse(json['id'].toString()),
        title: json['title'] as String,
        body: json['body'] as String,
        userId: json['userId'] == null
            ? null
            : int.parse(json['userId'].toString()),
      );

  final int id;
  final String title;
  final String body;
  final int? userId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        if (userId != null) 'userId': userId,
      };
}
''';

const _tokenStorage = r'''
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores the access token in the platform keychain / keystore.
///
/// The HTTP client reads the token through [readAccessToken] before each
/// request. Call [saveAccessToken] after sign-in and [clear] on sign-out.
class TokenStorage {
  TokenStorage([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const _accessTokenKey = 'access_token';
  static const _refreshTokenKey = 'refresh_token';

  final FlutterSecureStorage _storage;

  Future<String?> readAccessToken() => _storage.read(key: _accessTokenKey);

  Future<String?> readRefreshToken() => _storage.read(key: _refreshTokenKey);

  Future<void> saveAccessToken(String token) =>
      _storage.write(key: _accessTokenKey, value: token);

  Future<void> saveRefreshToken(String token) =>
      _storage.write(key: _refreshTokenKey, value: token);

  Future<void> clear() async {
    await _storage.delete(key: _accessTokenKey);
    await _storage.delete(key: _refreshTokenKey);
  }
}
''';
