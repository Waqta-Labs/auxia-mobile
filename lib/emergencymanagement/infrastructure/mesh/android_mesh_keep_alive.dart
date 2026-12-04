import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../application/mesh_service.dart';

/// [MeshKeepAlive] with an Android foreground service: its notification
/// tells the user that Mesh is on, and it keeps the process (and the
/// location Nearby needs) alive while the screen is off.
class AndroidMeshKeepAlive implements MeshKeepAlive {
  AndroidMeshKeepAlive({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'pe.waqtalabs.auxia/mesh_service';

  final MethodChannel _channel;

  @override
  Future<void> start() => _invoke('start');

  @override
  Future<void> stop() => _invoke('stop');

  Future<void> _invoke(String method) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method);
    } on PlatformException catch (error) {
      // The system may refuse it (for example, the app is not in front):
      // Mesh keeps working while the app is open.
      debugPrint('[AuxIAMesh] keep-alive $method failed: $error');
    } on MissingPluginException catch (error) {
      debugPrint('[AuxIAMesh] keep-alive $method unavailable: $error');
    }
  }
}
