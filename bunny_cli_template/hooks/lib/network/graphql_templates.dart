/// GraphQL layout (`package:graphql`), keyed by path under
/// `lib/core/network/`.
Map<String, String> graphqlNetworkFiles() => {
      'graphql_factory.dart': _factory,
      'graphql_call.dart': _call,
      'graphql/post_operations.dart': _operations,
      'services/post_service.dart': _postService,
    };

const _factory = r'''
import 'package:graphql/client.dart';

import 'api_constants.dart';
import 'auth/token_storage.dart';

/// Builds the app's [GraphQLClient] with the bearer token on every request.
GraphQLClient createGraphQLClient({TokenStorage? tokenStorage}) {
  final storage = tokenStorage ?? TokenStorage();

  final authLink = AuthLink(
    getToken: () async {
      final token = await storage.readAccessToken();
      return token == null || token.isEmpty ? null : 'Bearer $token';
    },
  );

  return GraphQLClient(
    link: authLink.concat(HttpLink(ApiConstants.graphqlUrl)),
    cache: GraphQLCache(store: InMemoryStore()),
    queryRequestTimeout: ApiConstants.timeout,
  );
}
''';

const _call = r'''
import 'package:graphql/client.dart';

import 'exceptions/api_exception.dart';
import 'models/api_result.dart';

/// Turns a [QueryResult] into an [ApiResult], using [parse] to build the
/// model from `result.data`.
ApiResult<T> toApiResult<T>(
  QueryResult result,
  T Function(Map<String, dynamic> data) parse,
) {
  final exception = result.exception;
  if (exception != null) return Failure(mapOperationException(exception));

  final data = result.data;
  if (data == null) return const Failure(ParseException('Empty response'));

  try {
    return Success(parse(data));
  } on TypeError catch (error) {
    return Failure(ParseException(error.toString()));
  }
}

/// Converts a GraphQL [OperationException] into an [ApiException].
ApiException mapOperationException(OperationException exception) {
  final link = exception.linkException;

  if (link is ServerException && link.statusCode != null) {
    return ApiException.fromStatusCode(link.statusCode!);
  }
  if (link is NetworkException) return const NoConnectionException();
  if (link != null) return UnexpectedException(link.toString());

  final errors = exception.graphqlErrors;
  if (errors.isNotEmpty) {
    final code = errors.first.extensions?['code'];
    return switch (code) {
      'UNAUTHENTICATED' => UnauthorizedException(errors.first.message),
      'FORBIDDEN' => ForbiddenException(errors.first.message),
      'BAD_USER_INPUT' => ValidationException(errors.first.message),
      _ => UnexpectedException(errors.map((e) => e.message).join('\n')),
    };
  }
  return const UnexpectedException('Unknown GraphQL error');
}
''';

const _operations = r'''
/// GraphQL documents for posts. Keep one file of operations per feature.
const String getPostsQuery = r"""
query GetPosts($limit: Int!) {
  posts(options: { paginate: { page: 1, limit: $limit } }) {
    data {
      id
      title
      body
    }
  }
}
""";

const String getPostQuery = r"""
query GetPost($id: ID!) {
  post(id: $id) {
    id
    title
    body
  }
}
""";

const String createPostMutation = r"""
mutation CreatePost($input: CreatePostInput!) {
  createPost(input: $input) {
    id
    title
    body
  }
}
""";
''';

const _postService = r'''
import 'package:graphql/client.dart';

import '../graphql/post_operations.dart';
import '../graphql_call.dart';
import '../models/api_result.dart';
import '../models/post.dart';

/// Sample service: one method per operation, each returning [ApiResult].
class PostService {
  PostService(this._client);

  final GraphQLClient _client;

  Future<ApiResult<List<Post>>> getPosts({int limit = 20}) async {
    final result = await _client.query(
      QueryOptions(
        document: gql(getPostsQuery),
        variables: {'limit': limit},
      ),
    );
    return toApiResult(
      result,
      (data) => ((data['posts'] as Map<String, dynamic>)['data'] as List)
          .map((item) => Post.fromJson(item as Map<String, dynamic>))
          .toList(),
    );
  }

  Future<ApiResult<Post>> getPost(int id) async {
    final result = await _client.query(
      QueryOptions(document: gql(getPostQuery), variables: {'id': '$id'}),
    );
    return toApiResult(
      result,
      (data) => Post.fromJson(data['post'] as Map<String, dynamic>),
    );
  }

  Future<ApiResult<Post>> createPost({
    required String title,
    required String body,
  }) async {
    final result = await _client.mutate(
      MutationOptions(
        document: gql(createPostMutation),
        variables: {
          'input': {'title': title, 'body': body},
        },
      ),
    );
    return toApiResult(
      result,
      (data) => Post.fromJson(data['createPost'] as Map<String, dynamic>),
    );
  }
}
''';
