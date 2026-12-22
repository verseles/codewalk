import 'dart:convert';

typedef AcpJson = Map<String, Object?>;

abstract final class AcpMethod {
  static const initialize = 'initialize';
  static const newSession = 'session/new';
  static const load = 'session/load';
  static const resume = 'session/resume';
  static const list = 'session/list';
  static const fork = 'session/fork';
  static const close = 'session/close';
  static const setConfigOption = 'session/set_config_option';
  static const prompt = 'session/prompt';
  static const cancel = 'session/cancel';
  static const update = 'session/update';
  static const requestPermission = 'session/request_permission';
  static const elicitation = 'elicitation/create';
}

bool isAntigravityId(String value) =>
    RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(value);

/// Use a fresh prefix per client attachment, or restore the last sequence.
final class AcpIds {
  AcpIds(this.run, {int last = 0}) : _last = last {
    if (!isAntigravityId(run) || last < 0) throw ArgumentError();
  }

  final String run;
  int _last;
  String next() => 'cw.$run.${++_last}';

  List<AcpRequest> requests(
    List<({String method, Map<String, Object?> params})> calls,
  ) => [for (final call in calls) AcpRequest(next(), call.method, call.params)];
}

final class AcpError {
  const AcpError(this.code, this.message, {this.data});

  static const authenticationRequired = -32000;
  static const sessionNotFound = -32002;
  static const methodNotFound = -32601;
  static const invalidParams = -32602;

  final int code;
  final String message;
  final Object? data;

  AcpJson toJson() => {'code': code, 'message': message, 'data': ?data};
}

Object _id(Object? id) {
  if (id is String || id is int) return id!;
  throw const FormatException('Expected a string or integer ACP id');
}

/// ACP uses objects for parameters. Retain the wire object, including any
/// extensions, for projection and replay. Never stringify a numeric id.
sealed class AcpMessage {
  AcpMessage(this.raw);

  final AcpJson raw;

  static AcpMessage parse(String line) {
    final Object? json = jsonDecode(line);
    if (json is! AcpJson || json['jsonrpc'] != '2.0') {
      throw const FormatException('Expected JSON-RPC 2.0');
    }
    if (json.containsKey('method')) {
      final method = json['method'];
      final params = json['params'] ?? const <String, Object?>{};
      if (method is! String ||
          params is! AcpJson ||
          json.containsKey('result') ||
          json.containsKey('error')) {
        throw const FormatException('Invalid ACP method call');
      }
      return json.containsKey('id')
          ? AcpRequest._(json, _id(json['id']), method, params)
          : AcpNotification._(json, method, params);
    }
    final id = _id(json['id']);
    if (json.containsKey('result') && !json.containsKey('error')) {
      return AcpResponse._(json, id, json['result'], null);
    }
    if (json['error']
        case {'code': int code, 'message': String message} && final Map error
        when !json.containsKey('result')) {
      return AcpResponse._(
        json,
        id,
        null,
        AcpError(code, message, data: error['data']),
      );
    }
    throw const FormatException('Invalid ACP response');
  }

  /// No delimiter: the write script appends the LF after staging.
  String encode() {
    final line = jsonEncode(raw);
    assert(!line.contains('\n'));
    return line;
  }
}

final class AcpRequest extends AcpMessage {
  AcpRequest._(super.raw, this.id, this.method, this.params);

  factory AcpRequest(Object id, String method, AcpJson params) {
    if (method == AcpMethod.list &&
        (params['cwd'] is! String || (params['cwd'] as String).isEmpty)) {
      throw ArgumentError('session/list requires cwd');
    }
    return AcpRequest._(
      {'jsonrpc': '2.0', 'id': _id(id), 'method': method, 'params': params},
      id,
      method,
      params,
    );
  }

  factory AcpRequest.initialize(String id) =>
      AcpRequest(id, AcpMethod.initialize, const {
        'protocolVersion': 1,
        'clientCapabilities': {
          'elicitation': {'form': <String, Object?>{}},
        },
      });

  final Object id;
  final String method;
  final AcpJson params;

  AcpResponse unsupported() => AcpResponse.failure(
    id,
    const AcpError(AcpError.methodNotFound, 'Method not found'),
  );
}

final class AcpNotification extends AcpMessage {
  AcpNotification._(super.raw, this.method, this.params);

  AcpNotification(this.method, this.params)
    : super({'jsonrpc': '2.0', 'method': method, 'params': params});

  final String method;
  final AcpJson params;
}

final class AcpResponse extends AcpMessage {
  AcpResponse._(super.raw, this.id, this.result, this.error);

  AcpResponse(this.id, this.result)
    : error = null,
      super({'jsonrpc': '2.0', 'id': _id(id), 'result': result});

  AcpResponse.failure(this.id, AcpError failure)
    : result = null,
      error = failure,
      super({'jsonrpc': '2.0', 'id': _id(id), 'error': failure.toJson()});

  final Object id;
  final Object? result;
  final AcpError? error;

  bool get isProtocolV1 => switch (result) {
    {'protocolVersion': 1} => true,
    _ => false,
  };
}
