import 'package:codewalk_net/codewalk_net.dart';

/// Nothing runs on the device of a browser.
EndpointHttpTransport createLocalOpenCodeTransport({
  Duration headerTimeout = const Duration(seconds: 30),
  bool starts = false,
}) => throw const TransportException(TransportFailure.invalidTarget);

EndpointWebSocketTransport createLocalOpenCodeWebSocketTransport() =>
    throw const TransportException(TransportFailure.invalidTarget);
