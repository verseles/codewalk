import 'dart:typed_data';

import '../../shared/push/push_ports.dart';

PushDistributor? platformPushDistributor() => null;

Future<bool> postPush(String url, Uint8List content) async => false;
