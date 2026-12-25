import 'dart:async';

import 'package:flutter/services.dart';

/// Keeps a pairing reachable while another app is in front.
class McpBackground {
  static const _channel = MethodChannel('repforge/mcp_pairing');
  static const _alerts = MethodChannel('repforge/rest_alert');

  bool _running = false;

  /// Returns whether the pairing survives leaving RepForge.
  Future<bool> start({required VoidCallback onDisconnect}) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'disconnect') onDisconnect();
    });
    _running = true;
    if (await _invoke<bool>(_channel, 'startBackground') == true) {
      unawaited(_showNotification());
      return true;
    }
    if (_running) await _invoke<void>(_channel, 'setKeepScreenOn', true);
    return false;
  }

  /// Asks after the service is up, so an open prompt cannot delay it.
  Future<void> _showNotification() async {
    final allowed = await _invoke<bool>(_alerts, 'requestPermission');
    if (allowed == true && _running) {
      await _invoke<bool>(_channel, 'startBackground');
    }
  }

  Future<void> showPending(int count) =>
      _invoke<void>(_channel, 'showPending', count);

  Future<void> stop() async {
    _running = false;
    await _invoke<void>(_channel, 'stopBackground');
    await _invoke<void>(_channel, 'setKeepScreenOn', false);
  }

  static Future<T?> _invoke<T>(
    MethodChannel channel,
    String method, [
    Object? arguments,
  ]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
