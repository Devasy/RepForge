import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/services/mcp/mcp_pairing_server.dart';

void main() {
  late McpPairingServer server;
  late int calls;
  late int stopped;

  McpPairingServer makeServer({
    Future<InternetAddress> Function()? resolveAddress,
    Duration? pairingDuration,
  }) => McpPairingServer(
    resolveAddress: resolveAddress ?? () async => InternetAddress.loopbackIPv4,
    pairingDuration: pairingDuration ?? const Duration(hours: 2),
    onStopped: () => stopped++,
    listTools: () => [
      {'name': 'get_training_programs'},
    ],
    callTool: (name, arguments) async {
      calls++;
      return {'name': name, 'received': arguments};
    },
  );

  setUp(() {
    calls = 0;
    stopped = 0;
    server = makeServer();
  });
  tearDown(() => server.stop());

  test(
    'pinned TLS and bearer authorization serve only scoped JSON routes',
    () async {
      final code = await server.start();
      expect(code.scheme, 'repforge-mcp');
      expect(code.host, '127.0.0.1');
      final token = code.queryParameters['token']!;
      final fingerprint = code.queryParameters['fingerprint']!;
      expect(token, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect(fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));
      final client = _client(fingerprint);
      addTearDown(() => client.close(force: true));

      expect((await _request(client, code, '/v1/tools')).$1, 401);
      expect(
        (await _request(client, code, '/v1/tools', token: 'wrong')).$1,
        401,
      );
      expect(
        (await _request(
          client,
          code,
          '/v1/tools',
          token: token,
          origin: 'https://example.org',
        )).$1,
        403,
      );
      expect((await _request(client, code, '/v1/tools', token: token)).$2, {
        'tools': [
          {'name': 'get_training_programs'},
        ],
      });
      expect((await _request(client, code, '/unlisted', token: token)).$1, 404);
      expect(
        (await _request(
          client,
          code,
          '/v1/call',
          token: token,
          body: '{"name":"tool","arguments":[]}',
        )).$1,
        400,
      );
      expect(
        (await _request(
          client,
          code,
          '/v1/call',
          token: token,
          body: '{"name":"tool","arguments":{"id":42}}',
        )).$2,
        {
          'name': 'tool',
          'received': {'id': 42},
        },
      );
      expect(calls, 1);
      final unpinned = _client('wrong');
      addTearDown(() => unpinned.close(force: true));
      await expectLater(
        _request(unpinned, code, '/v1/tools', token: token),
        throwsA(isA<HandshakeException>()),
      );
    },
  );

  test(
    'revocation closes connections and invalidates earlier credentials',
    () async {
      final first = await server.start();
      expect(server.isRunning, isTrue);
      await server.stop();
      expect(stopped, 1);
      expect(server.isRunning, isFalse);
      final second = await server.start();
      final client = _client(second.queryParameters['fingerprint']!);
      addTearDown(() => client.close(force: true));
      expect(
        second.queryParameters['token'],
        isNot(first.queryParameters['token']),
      );
      expect(
        second.queryParameters['fingerprint'],
        isNot(first.queryParameters['fingerprint']),
      );
      expect(
        (await _request(
          client,
          second,
          '/v1/tools',
          token: first.queryParameters['token'],
        )).$1,
        401,
      );
    },
  );

  test('stopping during address selection prevents a late listener', () async {
    final address = Completer<InternetAddress>();
    server = makeServer(resolveAddress: () => address.future);
    final started = server.start();
    final rejected = expectLater(started, throwsStateError);
    await server.stop();
    address.complete(InternetAddress.loopbackIPv4);
    await rejected;
    expect(server.isRunning, isFalse);
    expect(stopped, 1);
  });

  test('oversized bodies and responses produce bounded JSON errors', () async {
    server = McpPairingServer(
      resolveAddress: () async => InternetAddress.loopbackIPv4,
      listTools: () => const [],
      callTool: (_, _) async {
        calls++;
        return {'data': 'x' * (4 * 1024 * 1024)};
      },
    );
    final code = await server.start();
    final client = _client(code.queryParameters['fingerprint']!);
    addTearDown(() => client.close(force: true));
    final token = code.queryParameters['token'];
    final socket = await SecureSocket.connect(
      code.host,
      code.port,
      context: SecurityContext(withTrustedRoots: false),
      onBadCertificate: (certificate) =>
          sha256.convert(certificate.der).toString() ==
          code.queryParameters['fingerprint'],
    );
    addTearDown(socket.destroy);
    socket.write(
      'POST /v1/call HTTP/1.1\r\n'
      'Host: ${code.authority}\r\n'
      'Authorization: Bearer $token\r\n'
      'Content-Type: application/json\r\n'
      'Content-Length: ${2 * 1024 * 1024 + 1}\r\n'
      '\r\n',
    );
    await socket.flush();
    final tooLargeResponse = await utf8.decoder.bind(socket).join();
    expect(tooLargeResponse, startsWith('HTTP/1.1 413'));
    expect(tooLargeResponse, contains('{"error":"Request too large."}'));
    expect(calls, 0);
    final bigResponse = await _request(
      client,
      code,
      '/v1/call',
      token: token,
      body: '{"name":"tool","arguments":{}}',
    );
    expect(bigResponse.$1, 413);
    expect(bigResponse.$2, {'error': 'Response too large.'});
    expect(calls, 1);
  });

  test('expired pairing shuts down without a new client request', () async {
    final expired = Completer<void>();
    server = McpPairingServer(
      resolveAddress: () async => InternetAddress.loopbackIPv4,
      pairingDuration: const Duration(milliseconds: 100),
      onStopped: expired.complete,
      listTools: () => const [],
      callTool: (_, _) async => const {},
    );
    await server.start();
    await expired.future.timeout(const Duration(seconds: 3));
    expect(server.isRunning, isFalse);
  });
}

HttpClient _client(String fingerprint) =>
    HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = (certificate, _, _) =>
          sha256.convert(certificate.der).toString() == fingerprint;

Future<(int, Object?)> _request(
  HttpClient client,
  Uri code,
  String path, {
  String? token,
  String? origin,
  String? body,
}) async {
  final url = Uri(
    scheme: 'https',
    host: code.host,
    port: code.port,
    path: path,
  );
  final request = await client.openUrl(body == null ? 'GET' : 'POST', url);
  if (token != null) {
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
  }
  if (origin != null) request.headers.set('origin', origin);
  if (body != null) {
    request.headers.contentType = ContentType.json;
    final data = utf8.encode(body);
    request.contentLength = data.length;
    request.add(data);
  }
  final response = await request.close();
  return (
    response.statusCode,
    jsonDecode(await utf8.decoder.bind(response).join()),
  );
}
