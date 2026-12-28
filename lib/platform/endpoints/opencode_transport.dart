import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'endpoint_transport.dart';
import 'local_opencode_stub.dart'
    if (dart.library.io) 'local_opencode_io.dart'
    as local;

/// The way to an OpenCode server: the saved address with the saved password,
/// or the service that runs on this computer (#763), whose address and password
/// are read from OpenCode itself and never saved.
///
/// With [starts], what the user opens may start that service once; everything
/// else only finds it.
EndpointHttpTransport createOpenCodeTransport({
  required Uri endpoint,
  required String Function() secret,
  Duration? connectionTimeout,
  Duration headerTimeout = const Duration(seconds: 30),
  bool starts = false,
}) => endpoint == EndpointProfile.localEndpoint
    ? local.createLocalOpenCodeTransport(
        headerTimeout: headerTimeout,
        starts: starts,
      )
    : createEndpointTransport(
        endpoint: endpoint,
        headers: basicEndpointHeaders(
          endpoint: endpoint,
          username: 'opencode',
          secret: secret,
        ),
        connectionTimeout: connectionTimeout,
        headerTimeout: headerTimeout,
      );

/// The terminals' socket. It signs in with a ticket in each address, so it
/// takes no password.
EndpointWebSocketTransport createOpenCodeWebSocketTransport(Uri endpoint) =>
    endpoint == EndpointProfile.localEndpoint
    ? local.createLocalOpenCodeWebSocketTransport()
    : createEndpointWebSocketTransport(endpoint: endpoint);
