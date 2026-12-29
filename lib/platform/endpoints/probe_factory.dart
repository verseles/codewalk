import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';
import 'probe_factory_connected.dart' as implementation;

EndpointProber createEndpointProber({
  bool fresh = false,
  bool startServices = true,
  DiagnosticsController? diagnostics,
}) => implementation.createEndpointProber(
  fresh: fresh,
  startServices: startServices,
  diagnostics: diagnostics,
);

Future<EndpointAssessment?> prepareLocalEndpoint(EndpointProfile profile) =>
    implementation.prepareLocalEndpoint(profile);
