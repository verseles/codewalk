import 'package:codewalk_core/codewalk_core.dart';
import '../../shared/sessions/session_catalog_source.dart';
import 'session_catalog_factory_connected.dart' as platform;

SessionCatalogSource createSessionCatalogSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => platform.createSessionCatalogSource(profile, credential);
