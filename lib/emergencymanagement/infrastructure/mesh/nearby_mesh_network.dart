import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../../application/mesh_service.dart';

/// [MeshNetwork] over Google Nearby Connections: Bluetooth and Wi-Fi Direct
/// between Android phones, without internet (plan D5). Every phone both
/// advertises and discovers, in a cluster where any phone can talk to any
/// other.
class NearbyMeshNetwork implements MeshNetwork {
  NearbyMeshNetwork({Random? random})
    : _name = 'AuxIA-${(random ?? Random()).nextInt(0xFFFF).toRadixString(16)}';

  /// Only phones with AuxIA answer to this id.
  static const String serviceId = 'pe.waqtalabs.auxia.mesh';
  static const Strategy _strategy = Strategy.P2P_CLUSTER;

  /// Name shown to nearby phones; it says nothing about the user.
  final String _name;
  final Nearby _nearby = Nearby();
  final Set<String> _requested = {};
  final Set<String> _connected = {};
  final Map<String, int> _attempts = {};
  bool _stopped = false;

  static const String _logName = 'AuxIAMesh';
  static const Duration _retryAfter = Duration(seconds: 5);
  static const int _maxAttempts = 5;

  void _log(String message) => debugPrint('[$_logName] $message');

  late void Function(String peer) _onConnected;
  late void Function(String peer) _onDisconnected;
  late void Function(String peer, List<int> bytes) _onBytes;

  @override
  bool get supported => Platform.isAndroid;

  @override
  Future<void> start({
    required void Function(String peer) onConnected,
    required void Function(String peer) onDisconnected,
    required void Function(String peer, List<int> bytes) onBytes,
  }) async {
    _onConnected = onConnected;
    _onDisconnected = onDisconnected;
    _onBytes = onBytes;
    _stopped = false;
    // Advertising and discovery start apart: if one fails, the other still
    // runs, and the failure is logged and tried again (the phone may deny the
    // location while the app is not in front).
    await _guarded('startAdvertising', () async {
      await _nearby.startAdvertising(
        _name,
        _strategy,
        onConnectionInitiated: _accept,
        onConnectionResult: _result,
        onDisconnected: _disconnected,
        serviceId: serviceId,
      );
    });
    await _guarded('startDiscovery', () async {
      await _nearby.startDiscovery(
        _name,
        _strategy,
        onEndpointFound: (peer, name, _) {
          _log('found $peer ($name)');
          _attempts.remove(peer);
          unawaited(_request(peer));
        },
        onEndpointLost: (peer) {
          _log('lost $peer');
          if (peer != null) _requested.remove(peer);
        },
        serviceId: serviceId,
      );
    });
  }

  Future<void> _guarded(
    String action,
    Future<void> Function() run, [
    int attempt = 1,
  ]) async {
    try {
      await run();
      _log('$action ok');
    } on PlatformException catch (error) {
      _log('$action failed ($attempt): $error');
      if (attempt >= _maxAttempts) return;
      Timer(_retryAfter, () {
        if (!_stopped) unawaited(_guarded(action, run, attempt + 1));
      });
    }
  }

  Future<void> _request(String peer) async {
    if (_connected.contains(peer) || !_requested.add(peer)) return;
    try {
      await _nearby.requestConnection(
        _name,
        peer,
        onConnectionInitiated: _accept,
        onConnectionResult: _result,
        onDisconnected: _disconnected,
      );
    } on PlatformException catch (error) {
      // Both phones asked at the same time, or the link failed: ask again.
      _log('requestConnection $peer failed: $error');
      _requested.remove(peer);
      _retryLater(peer);
    }
  }

  /// A failed request is repeated a few times while the phone is in range.
  void _retryLater(String peer) {
    final attempts = (_attempts[peer] ?? 0) + 1;
    if (_connected.contains(peer) || attempts > _maxAttempts) return;
    _attempts[peer] = attempts;
    Timer(_retryAfter, () {
      if (!_stopped) unawaited(_request(peer));
    });
  }

  /// Any phone with AuxIA is accepted: what travels is an SOS anyone may
  /// upload, never personal data of this phone.
  void _accept(String peer, ConnectionInfo _) {
    _log('connection initiated with $peer');
    _nearby
        .acceptConnection(
          peer,
          onPayLoadRecieved: (peer, payload) {
            final bytes = payload.bytes;
            if (payload.type == PayloadType.BYTES && bytes != null) {
              _log('payload from $peer: ${bytes.length} bytes');
              _onBytes(peer, bytes);
            }
          },
        )
        .catchError((Object error) {
          _log('accept $peer failed: $error');
          return false;
        });
  }

  void _result(String peer, Status status) {
    _log('result $peer: $status');
    if (status == Status.CONNECTED) {
      _connected.add(peer);
      _attempts.remove(peer);
      _onConnected(peer);
    } else {
      _requested.remove(peer);
      _retryLater(peer);
    }
  }

  void _disconnected(String peer) {
    _connected.remove(peer);
    _requested.remove(peer);
    _onDisconnected(peer);
  }

  @override
  Future<void> send(String peer, List<int> bytes) async {
    try {
      await _nearby.sendBytesPayload(peer, Uint8List.fromList(bytes));
      _log('payload to $peer: ${bytes.length} bytes');
    } on PlatformException catch (error) {
      throw MeshSendException('$error');
    }
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _requested.clear();
    _connected.clear();
    _attempts.clear();
    try {
      await _nearby.stopAdvertising();
      await _nearby.stopDiscovery();
      await _nearby.stopAllEndpoints();
    } on PlatformException {
      // Already stopped.
    }
  }
}

class MeshSendException implements Exception {
  MeshSendException(this.message);

  final String message;

  @override
  String toString() => 'MeshSendException: $message';
}

/// Bluetooth and nearby devices (Android 12 and later), or the location
/// that older Android versions ask to find nearby phones.
class DeviceMeshPermissions implements MeshPermissions {
  @override
  Future<bool> request() async {
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothAdvertise,
      Permission.bluetoothConnect,
      Permission.nearbyWifiDevices,
      Permission.locationWhenInUse,
      // Only for the notification of the Mesh service; denying it does not
      // turn Mesh off.
      Permission.notification,
    ].request();
    bool granted(Permission permission) =>
        statuses[permission]?.isGranted ?? false;
    final bluetooth =
        granted(Permission.bluetoothScan) &&
        granted(Permission.bluetoothAdvertise) &&
        granted(Permission.bluetoothConnect);
    return bluetooth &&
        (granted(Permission.nearbyWifiDevices) ||
            granted(Permission.locationWhenInUse));
  }
}

/// [MeshSettings] in the `key_values` table: Mesh starts off.
class SqliteMeshSettings implements MeshSettings {
  SqliteMeshSettings(this._db);

  static const String _key = 'settings.mesh';

  final Database _db;

  @override
  Future<bool> enabled() async {
    final rows = await _db.query(
      'key_values',
      where: 'key = ?',
      whereArgs: [_key],
    );
    return rows.isNotEmpty && rows.first['value'] == 'on';
  }

  @override
  Future<void> setEnabled(bool enabled) => _db.insert('key_values', {
    'key': _key,
    'value': enabled ? 'on' : 'off',
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}
