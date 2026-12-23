import 'retry_after.dart';

enum OpenCodeSessionReadFailure {
  closed,
  cancelled,
  unsupportedQuery,
  invalidScope,
  invalidCursor,
  invalidRequest,
  authenticationRequired,
  notFound,
  rateLimited,
  unavailable,
  incompatibleResponse,
  timeout,
  bodyTooLarge,
  projectionBudget,
  connection,
}

/// Contains no native error message, identifier, URL, body or credential.
final class OpenCodeSessionReadException implements Exception {
  const OpenCodeSessionReadException(
    this.failure, {
    this.statusCode,
    this.retryAfter,
    this.size,
  });

  final OpenCodeSessionReadFailure failure;
  final int? statusCode;

  /// When the endpoint asked to be read again, if it did.
  final RetryAfterHint? retryAfter;

  /// How large the endpoint said the body is, when it is over the cap.
  final int? size;

  @override
  String toString() =>
      'OpenCodeSessionReadException(${failure.name}'
      '${statusCode == null ? '' : ', status: $statusCode'})';
}
