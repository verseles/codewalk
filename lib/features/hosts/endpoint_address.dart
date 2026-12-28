import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/l10n/generated/v2_localizations.dart';

/// Where [profile] is, for people to read: this computer has no address.
String endpointAddress(V2Localizations l, EndpointProfile profile) =>
    profile.isLocal ? l.hostsThisComputer : profile.endpoint.toString();
