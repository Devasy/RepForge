import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { X509Certificate, randomBytes } from 'node:crypto';
import { createServer } from 'node:https';
import { once } from 'node:events';
import { networkInterfaces } from 'node:os';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { promisify } from 'node:util';

import { Client } from '@modelcontextprotocol/client';
import { StdioClientTransport } from '@modelcontextprotocol/client/stdio';
import selfsigned from 'selfsigned';

import { parsePairingCode, Phone } from '../phone.mjs';

const token = randomBytes(32).toString('base64url');
const { private: key, cert } = await selfsigned.generate(
  [{ name: 'commonName', value: 'RepForge MCP test' }],
  { algorithm: 'sha256' },
);
const fingerprint = new X509Certificate(cert).fingerprint256.replaceAll(':', '').toLowerCase();
const pairingCode = (host, port, pin = fingerprint) =>
  `repforge-mcp://${host}:${port}?token=${token}&fingerprint=${pin}`;
const catalog = {
  tools: [{
    name: 'update_training_program',
    description: 'Propose a program change',
    inputSchema: {
      type: 'object',
      properties: { name: { type: 'string' } },
      required: ['name'],
    },
    annotations: { readOnlyHint: false },
  }],
};
const awaiting = {
  structuredContent: { status: 'awaiting_approval', operation_id: 'demo' },
  content: [{ type: 'text', text: 'Review this change on your phone.' }],
};
const entrypoint = fileURLToPath(new URL('../index.mjs', import.meta.url));

async function listen(t, handler, host = '127.0.0.1') {
  const server = createServer({ key, cert }, handler);
  t.after(() => {
    server.closeAllConnections();
    return new Promise((resolve) => server.close(resolve));
  });
  server.listen(0, host);
  await once(server, 'listening');
  return server.address().port;
}

function reply(response, value) {
  response.setHeader('Content-Type', 'application/json');
  response.end(JSON.stringify(value));
}

test('accepts a private phone address and rejects malformed or remote destinations', () => {
  const code = pairingCode('192.168.1.42', 48822);
  assert.deepEqual(parsePairingCode(code), { host: '192.168.1.42', port: 48822, token, fingerprint });
  for (const host of ['127.0.0.1', '8.8.8.8', 'example.org', '010.000.000.001']) {
    assert.throws(() => parsePairingCode(pairingCode(host, 48822)), /pairing code/i);
  }
  for (const invalid of [
    code + '&token=other',
    code + '#note',
    code.replace('repforge-mcp:', 'https:'),
    code.replace('48822', '65536'),
    code.replace(token, 'short'),
  ]) {
    assert.throws(() => parsePairingCode(invalid), (error) =>
      /pairing code/i.test(error.message) && !error.message.includes(token));
  }
});

test('rejects the wrong TLS pin before sending any HTTP request', async (t) => {
  let requestCount = 0;
  const port = await listen(t, (_request, response) => {
    requestCount++;
    reply(response, catalog);
  });
  const phone = new Phone({ host: '127.0.0.1', port, fingerprint: '0'.repeat(64), token });
  await assert.rejects(phone.listTools(), /identity changed/i);
  assert.equal(requestCount, 0);
});

test('sends bearer credentials only to the pinned phone and rejects redirect and revoked codes', async (t) => {
  let mode = 'normal';
  const port = await listen(t, (request, response) => {
    assert.equal(request.headers.authorization, `Bearer ${token}`);
    assert.equal(request.method, 'GET');
    assert.equal(request.url, '/v1/tools');
    if (mode === 'redirect') {
      response.writeHead(302, { Location: 'https://example.org' }).end();
    } else if (mode === 'revoked') {
      response.writeHead(401).end();
    } else {
      reply(response, catalog);
    }
  });
  const phone = new Phone({ host: '127.0.0.1', port, fingerprint, token });
  assert.deepEqual(await phone.listTools(), catalog);
  mode = 'redirect';
  await assert.rejects(phone.listTools(), /unexpected response/i);
  mode = 'revoked';
  await assert.rejects(phone.listTools(), /pair a new session/i);
});

test('rejects oversized request and response bodies', async (t) => {
  const port = await listen(t, (_request, response) => {
    response.setHeader('Content-Type', 'application/json');
    response.write(' '.repeat(4 * 1024 * 1024));
    response.end('{}');
  });
  const phone = new Phone({ host: '127.0.0.1', port, fingerprint, token });
  await assert.rejects(phone.listTools(), /response.*too large/i);
  await assert.rejects(
    phone.callTool({ name: 'update_training_program', arguments: { text: 'A'.repeat(2 * 1024 * 1024) } }),
    /request.*too large/i,
  );
});

test('forwards program payloads larger than the original beta limits', async (t) => {
  const requestText = 'A'.repeat(1536 * 1024);
  const responseText = 'B'.repeat(3 * 1024 * 1024);
  const port = await listen(t, async (request, response) => {
    const buffers = [];
    for await (const chunk of request) buffers.push(chunk);
    const call = JSON.parse(Buffer.concat(buffers));
    assert.equal(call.arguments.text, requestText);
    reply(response, { content: [{ type: 'text', text: responseText }] });
  });
  const phone = new Phone({ host: '127.0.0.1', port, fingerprint, token });
  const result = await phone.callTool({
    name: 'update_training_program',
    arguments: { text: requestText },
  });
  assert.equal(result.content[0].text, responseText);
});

test('sanitizes startup failures and reserves stdout for MCP', async () => {
  const invalid = pairingCode('example.com', 48822);
  await assert.rejects(
    promisify(execFile)(process.execPath, [entrypoint], {
      env: { ...process.env, REPFORGE_MCP_PAIRING: invalid },
    }),
    (error) => error.code === 1 && error.stdout === ''
      && /pairing code/.test(error.stderr) && !error.stderr.includes(token),
  );
});

const host = Object.values(networkInterfaces()).flat()
  .filter((address) => address.family === 'IPv4' && !address.internal)
  .map(({ address }) => address)
  .find((address) => {
    try {
      parsePairingCode(pairingCode(address, 48822));
      return true;
    } catch {
      return false;
    }
  });

for (const protocol of ['2025-11-25', '2026-07-28']) {
  test(`stdio forwards tools and approval operations over ${protocol}`, { skip: !host }, async (t) => {
    const calls = [];
    const port = await listen(t, async (request, response) => {
      assert.equal(request.headers.authorization, `Bearer ${token}`);
      if (request.method === 'GET' && request.url === '/v1/tools') {
        reply(response, catalog);
        return;
      }
      assert.equal(request.method, 'POST');
      assert.equal(request.url, '/v1/call');
      assert.equal(request.headers['content-type'], 'application/json');
      const buffers = [];
      for await (const chunk of request) buffers.push(chunk);
      calls.push(JSON.parse(Buffer.concat(buffers)));
      reply(response, awaiting);
    }, host);
    const client = new Client(
      { name: 'repforge-mcp-test', version: '1.0.0' },
      {
        supportedProtocolVersions: [protocol],
        ...(protocol === '2026-07-28' ? { versionNegotiation: { mode: { pin: protocol } } } : {}),
      },
    );
    const transport = new StdioClientTransport({
      command: process.execPath,
      args: [entrypoint],
      env: { REPFORGE_MCP_PAIRING: pairingCode(host, port) },
    });
    t.after(() => client.close());
    await client.connect(transport);
    assert.deepEqual((await client.listTools()).tools, catalog.tools);
    const params = { name: 'update_training_program', arguments: { name: 'Strength 2' } };
    const result = await client.callTool(params);
    assert.deepEqual(result.structuredContent, awaiting.structuredContent);
    assert.deepEqual(result.content, awaiting.content);
    assert.deepEqual(calls, [params]);
  });
}
