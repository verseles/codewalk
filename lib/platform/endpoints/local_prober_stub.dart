import 'package:codewalk_core/codewalk_core.dart';

/// A browser runs nothing on the computer it is on.
EndpointProber? createLocalProber({
  bool fresh = false,
  bool startServices = true,
}) => null;

/// A browser runs no local service.
Future<EndpointAssessment?> prepareLocalEndpoint(
  EndpointProfile profile,
) async => null;
