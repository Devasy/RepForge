import 'package:flutter/services.dart';

/// Keeps a pairing reachable while another app is in front.
class McpBackground {
  static const _channel = MethodChannel('repforge/mcp_pairing');
  static const _alerts = MethodChannel('repforge/rest_alert');

  /// Returns whether the pairing survives leaving RepForge.
  Future<bool> start({required VoidCallback onDisconnect}) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'disconnect') onDisconnect();
    });
    await _invoke<bool>(_alerts, 'requestPermission');
    if (await _invoke<bool>(_channel, 'startBackground') == true) return true;
    await _invoke<void>(_channel, 'setKeepScreenOn', true);
    return false;
  }

  Future<void> showPending(int count) =>
      _invoke<void>(_channel, 'showPending', count);

  Future<void> stop() async {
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
