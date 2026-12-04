import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// Serves the bridge on one LAN interface for one explicitly enabled session.
class McpPairingServer {
  McpPairingServer({
    required this.listTools,
    required this.callTool,
    this.onStopped,
    Future<InternetAddress> Function()? resolveAddress,
    this.pairingDuration = const Duration(hours: 2),
  }) : _resolveAddress = resolveAddress ?? _resolveLanAddress,
       _keepAndroidScreenOn = resolveAddress == null && Platform.isAndroid;

  final List<Map<String, Object?>> Function() listTools;
  final Future<Map<String, Object?>> Function(
    String name,
    Map<String, Object?> arguments,
  )
  callTool;
  final void Function()? onStopped;
  final Future<InternetAddress> Function() _resolveAddress;
  final bool _keepAndroidScreenOn;
  final Duration pairingDuration;

  static const _channel = MethodChannel('repforge/mcp_pairing');
  static const _maxRequestBytes = 2 * 1024 * 1024;
  static const _maxResponseBytes = 4 * 1024 * 1024;
  static const _maxConcurrentRequests = 8;
  static const _requestBodyTimeout = Duration(seconds: 10);

  _Pairing? _pairing;
  Future<Uri>? _starting;
  int _generation = 0;

  bool get isRunning => _pairing != null;

  /// The URI includes a bearer credential and must be kept private.
  Future<Uri> start() {
    final pairing = _pairing;
    if (pairing != null) return Future.value(pairing.code);
    final pending = _starting;
    if (pending != null) return pending;
    final generation = ++_generation;
    return _starting = _start(generation).whenComplete(() {
      if (generation == _generation) _starting = null;
    });
  }

  Future<Uri> _start(int generation) async {
    final address = await _resolveAddress();
    _checkStartup(generation);
    if (address.type != InternetAddressType.IPv4 ||
        address.address == InternetAddress.anyIPv4.address) {
      throw StateError('Pairing requires a specific local IPv4 address.');
    }

    final (certificate, privateKey) = await Isolate.run(_createCertificate);
    _checkStartup(generation);
    final random = Random.secure();
    final token = base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    final der = base64.decode(
      certificate
          .split(RegExp(r'\r?\n'))
          .where((line) => !line.startsWith('-----'))
          .join(),
    );
    final fingerprint = sha256.convert(der).toString();
    final context = SecurityContext(withTrustedRoots: false)
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_2
      ..useCertificateChainBytes(ascii.encode(certificate))
      ..usePrivateKeyBytes(ascii.encode(privateKey));
    final server = await HttpServer.bindSecure(
      address,
      0,
      context,
      backlog: 16,
    );
    if (generation != _generation) {
      await server.close(force: true);
      _checkStartup(generation);
    }
    final code = Uri(
      scheme: 'repforge-mcp',
      host: address.address,
      port: server.port,
      queryParameters: {'token': token, 'fingerprint': fingerprint},
    );
    final pairing = _Pairing(server, code, token);
    _pairing = pairing;
    void stopIfCurrent() {
      if (identical(_pairing, pairing)) stop().ignore();
    }

    pairing.expiry = Timer(pairingDuration, stopIfCurrent);
    server.idleTimeout = const Duration(seconds: 15);
    server.listen(
      (request) => _serve(request, pairing).ignore(),
      // HttpServer consumes client handshake errors and only forwards listener errors.
      onError: (Object _) => stopIfCurrent(),
      onDone: stopIfCurrent,
    );
    _setScreenOn(true);
    return code;
  }

  void _checkStartup(int generation) {
    if (generation != _generation) {
      throw StateError('Pairing was stopped before it started.');
    }
  }

  Future<void> stop() async {
    final pairing = _pairing;
    if (pairing == null && _starting == null) return;
    ++_generation;
    _starting = null;
    _pairing = null;
    pairing?.expiry.cancel();
    final closing = pairing?.server.close(force: true);
    if (pairing != null) _setScreenOn(false);
    try {
      onStopped?.call();
    } finally {
      await closing;
    }
  }

  void _setScreenOn(bool enabled) {
    if (_keepAndroidScreenOn) {
      _channel.invokeMethod<void>('setKeepScreenOn', enabled).ignore();
    }
  }

  bool _active(_Pairing pairing) =>
      identical(_pairing, pairing) && pairing.age.elapsed < pairingDuration;

  Future<void> _serve(HttpRequest request, _Pairing pairing) async {
    final response = request.response
      ..persistentConnection = false
      ..headers.contentType = ContentType.json
      ..deadline = _requestBodyTimeout;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.set('x-content-type-options', 'nosniff');

    try {
      if (!_active(pairing)) {
        return await _reply(response, 503, {'error': 'Pairing ended.'});
      }
      final hosts = request.headers[HttpHeaders.hostHeader];
      if (request.headers['origin'] != null ||
          hosts == null ||
          hosts.length != 1 ||
          hosts.single != pairing.code.authority) {
        return await _reply(response, 403, {'error': 'Connection refused.'});
      }
      final authorization = request.headers[HttpHeaders.authorizationHeader];
      if (authorization == null ||
          authorization.length != 1 ||
          !_sameCredential(authorization.single, pairing.authorization)) {
        return await _reply(response, 401, {
          'error': 'Pairing credential required.',
        });
      }
      if (request.uri.hasQuery ||
          !((request.method == 'GET' && request.uri.path == '/v1/tools') ||
              (request.method == 'POST' && request.uri.path == '/v1/call'))) {
        return await _reply(response, 404, {'error': 'Route unavailable.'});
      }
      if (pairing.activeRequests >= _maxConcurrentRequests) {
        return await _reply(response, 429, {
          'error': 'Too many active requests.',
        });
      }
      pairing.activeRequests++;
      try {
        if (request.method == 'GET') {
          return await _reply(response, 200, {'tools': listTools()});
        }
        if (request.headers.contentType?.mimeType != 'application/json') {
          return await _reply(response, 415, {'error': 'JSON body required.'});
        }
        if (request.contentLength < 0) {
          return await _reply(response, 411, {
            'error': 'Content-Length required.',
          });
        }
        if (request.contentLength > _maxRequestBytes) {
          return await _reply(response, 413, {'error': 'Request too large.'});
        }
        final call = await _readJson(request);
        response.deadline = null;
        if (call is! Map<String, Object?> ||
            call['name'] is! String ||
            (call['name'] as String).isEmpty ||
            (call['name'] as String).length > 128 ||
            call['arguments'] is! Map<String, Object?>) {
          return await _reply(response, 400, {
            'error': 'Invalid tool request.',
          });
        }
        if (!_active(pairing)) {
          return await _reply(response, 503, {'error': 'Pairing ended.'});
        }
        final result = await callTool(
          call['name'] as String,
          call['arguments'] as Map<String, Object?>,
        );
        if (_active(pairing)) {
          await _reply(response, 200, result);
        }
      } finally {
        pairing.activeRequests--;
      }
    } on _RequestTooLarge {
      await _reply(response, 413, {'error': 'Request too large.'});
    } on TimeoutException {
      await _reply(response, 408, {'error': 'Request timed out.'});
    } on FormatException {
      await _reply(response, 400, {'error': 'Invalid JSON body.'});
    } on HttpException {
      // The peer may disconnect while a request is in flight.
    } on SocketException {
      // The socket may already have closed during revocation.
    } catch (_) {
      if (_active(pairing)) {
        await _reply(response, 500, {'error': 'Could not complete request.'});
      }
    }
  }

  static Future<Object?> _readJson(HttpRequest request) async {
    final chunks = StreamIterator(request);
    final bytes = BytesBuilder(copy: false);
    Future<Object?> read() async {
      while (await chunks.moveNext()) {
        final chunk = chunks.current;
        if (bytes.length + chunk.length > _maxRequestBytes) {
          throw const _RequestTooLarge();
        }
        bytes.add(chunk);
      }
      return jsonDecode(utf8.decode(bytes.takeBytes()));
    }

    try {
      return await read().timeout(_requestBodyTimeout);
    } finally {
      await chunks.cancel();
    }
  }

  static Future<void> _reply(
    HttpResponse response,
    int status,
    Map<String, Object?> value,
  ) async {
    var bytes = utf8.encode(jsonEncode(value));
    if (bytes.length > _maxResponseBytes) {
      status = 413;
      bytes = utf8.encode('{"error":"Response too large."}');
    }
    response.statusCode = status;
    response.contentLength = bytes.length;
    if (status != 200) {
      // The standard response drains any unread body before sending. Reject
      // invalid requests immediately, without waiting for the peer's upload.
      final socket = await response.detachSocket();
      try {
        socket.add(bytes);
        await socket.close();
      } finally {
        socket.destroy();
      }
      return;
    }
    response.add(bytes);
    await response.close();
  }

  static bool _sameCredential(String candidate, String expected) {
    if (candidate.length != expected.length) return false;
    var difference = 0;
    for (var index = 0; index < expected.length; index++) {
      difference |= candidate.codeUnitAt(index) ^ expected.codeUnitAt(index);
    }
    return difference == 0;
  }

  static (String, String) _createCertificate() {
    final keyPair = CryptoUtils.generateRSAKeyPair();
    final privateKey = keyPair.privateKey as RSAPrivateKey;
    final csr = X509Utils.generateRsaCsrPem(
      {'CN': 'RepForge MCP'},
      privateKey,
      keyPair.publicKey as RSAPublicKey,
    );
    final certificate = X509Utils.generateSelfSignedCertificate(
      privateKey,
      csr,
      1,
      extKeyUsage: [ExtendedKeyUsage.SERVER_AUTH],
      cA: false,
    );
    return (certificate, CryptoUtils.encodeRSAPrivateKeyToPem(privateKey));
  }

  static Future<InternetAddress> _resolveLanAddress() async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Live pairing is available on Android.');
    }
    final String? address;
    try {
      address = await _channel.invokeMethod<String>('requestLanAddress');
    } on PlatformException catch (error) {
      throw StateError(
        error.code == 'permission_denied'
            ? 'Allow local network access in Android settings to pair.'
            : 'Could not check local network access. Try pairing again.',
      );
    }
    if (address == null) {
      throw StateError('Connect to a Wi-Fi or Ethernet network to pair.');
    }
    return InternetAddress(address, type: InternetAddressType.IPv4);
  }
}

class _Pairing {
  _Pairing(this.server, this.code, String token)
    : authorization = 'Bearer $token';

  final HttpServer server;
  final Uri code;
  final String authorization;
  final Stopwatch age = Stopwatch()..start();
  late final Timer expiry;
  int activeRequests = 0;
}

class _RequestTooLarge implements Exception {
  const _RequestTooLarge();
}
