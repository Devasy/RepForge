import { createHash, timingSafeEqual } from 'node:crypto';
import { request } from 'node:https';
import { isIPv4 } from 'node:net';
import { connect } from 'node:tls';

const requestLimit = 2 * 1024 * 1024;
const responseLimit = 4 * 1024 * 1024;
const timeoutMs = 20_000;

export class PhoneError extends Error {}

export function parsePairingCode(code) {
  const invalid = () => new PhoneError(
    'Set REPFORGE_MCP_PAIRING to the pairing code shown by RepForge on your phone.',
  );
  if (typeof code !== 'string' || code.length > 512) throw invalid();
  // Match the literal authority first. WHATWG URLs accept port and address spellings
  // that a pairing code never generates.
  const match = /^repforge-mcp:\/\/([\d.]+):([1-9]\d{0,4})\?([^#\s]+)$/.exec(code.trim());
  if (!match) throw invalid();
  const [, host, portText, query] = match;
  const port = Number(portText);
  const [first, second] = host.split('.').map(Number);
  const isLan = first === 10 || (first === 172 && second >= 16 && second <= 31)
    || (first === 192 && second === 168) || (first === 169 && second === 254);
  if (!isIPv4(host) || !isLan || port > 65535) throw invalid();

  const parameters = new URLSearchParams(query);
  const token = parameters.get('token');
  const fingerprint = parameters.get('fingerprint');
  if (parameters.size !== 2 || !/^[\w-]{43}$/.test(token ?? '')
      || Buffer.from(token, 'base64url').toString('base64url') !== token
      || !/^[\da-f]{64}$/.test(fingerprint ?? '')) {
    throw invalid();
  }
  return { host, port, token, fingerprint };
}

function connectPinned({ host, port, fingerprint }, signal) {
  return new Promise((resolve, reject) => {
    // The phone creates a short-lived, self-signed certificate. The trust
    // decision is the pairing code's exact certificate pin.
    const socket = connect({ host, port, signal, rejectUnauthorized: false, minVersion: 'TLSv1.2' });
    socket.once('error', reject);
    socket.once('secureConnect', () => {
      const certificate = socket.getPeerCertificate()?.raw;
      const pin = Buffer.from(fingerprint, 'hex');
      const digest = certificate && createHash('sha256').update(certificate).digest();
      if (!digest || pin.length !== digest.length || !timingSafeEqual(pin, digest)) {
        socket.destroy();
        reject(new PhoneError('The phone identity changed. Pair a new session and restart the MCP client.'));
        return;
      }
      resolve(socket);
    });
  });
}

export class Phone {
  #pairing;

  constructor(pairing) {
    this.#pairing = pairing;
  }

  listTools(signal) {
    return this.#request('GET', '/v1/tools', undefined, signal);
  }

  callTool({ name, arguments: args = {} }, signal) {
    return this.#request('POST', '/v1/call', { name, arguments: args }, signal);
  }

  async #request(method, path, body, cancellation) {
    const encoded = body === undefined ? undefined : JSON.stringify(body);
    if (encoded !== undefined && Buffer.byteLength(encoded) > requestLimit) {
      throw new PhoneError('The RepForge request is too large.');
    }

    const timeout = AbortSignal.timeout(timeoutMs);
    const signal = cancellation ? AbortSignal.any([timeout, cancellation]) : timeout;
    let socket;
    try {
      // Wait for pin verification before creating the HTTP request. Neither the
      // bearer credential nor tool data is sent to an unverified peer.
      socket = await connectPinned(this.#pairing, signal);
      return await this.#send(socket, { method, path, encoded, signal });
    } catch (error) {
      if (error instanceof PhoneError) throw error;
      if (cancellation?.aborted) throw new PhoneError('The RepForge request was cancelled.');
      if (timeout.aborted) throw new PhoneError('The phone did not respond in time. Check the MCP session on RepForge.');
      throw new PhoneError('Unable to reach RepForge. Keep the MCP session open and check that both devices are on the same network.');
    } finally {
      socket?.destroy();
    }
  }

  #send(socket, { method, path, encoded, signal }) {
    const { host, port, token } = this.#pairing;
    return new Promise((resolve, reject) => {
      const outgoing = request({
        hostname: host,
        port,
        path,
        method,
        signal,
        createConnection: () => socket,
        headers: {
          Accept: 'application/json',
          Authorization: `Bearer ${token}`,
          Connection: 'close',
          Host: `${host}:${port}`,
          ...(encoded === undefined ? {} : {
            'Content-Type': 'application/json',
            'Content-Length': Buffer.byteLength(encoded),
          }),
        },
      }, async (response) => {
        try {
          if (response.statusCode === 401 || response.statusCode === 403) {
            throw new PhoneError('The pairing is no longer authorized. Pair a new session and restart the MCP client.');
          }
          if (response.statusCode === 429) {
            throw new PhoneError('RepForge is handling other requests. Try again in a moment.');
          }
          const contentType = response.headers['content-type']?.split(';', 1)[0].trim().toLowerCase();
          if (response.statusCode !== 200 || contentType !== 'application/json') {
            throw new PhoneError('RepForge returned an unexpected response. Check the MCP session on your phone.');
          }
          const chunks = [];
          let size = 0;
          if (Number(response.headers['content-length']) > responseLimit) {
            throw new PhoneError('The RepForge response is too large. Try a narrower query.');
          }
          for await (const chunk of response) {
            size += chunk.length;
            if (size > responseLimit) {
              throw new PhoneError('The RepForge response is too large. Try a narrower query.');
            }
            chunks.push(chunk);
          }
          try {
            resolve(JSON.parse(Buffer.concat(chunks, size)));
          } catch {
            throw new PhoneError('RepForge returned an invalid response. Check the MCP session on your phone.');
          }
        } catch (error) {
          reject(error);
        }
      });
      outgoing.once('error', reject);
      outgoing.end(encoded);
    });
  }
}
