import { INTERNAL_ERROR, ProtocolError, Server } from '@modelcontextprotocol/server';
import { StdioServerTransport, serveStdio } from '@modelcontextprotocol/server/stdio';

import { Phone, PhoneError, parsePairingCode } from './phone.mjs';

const instructions = 'RepForge connects to the paired phone and reads actual workout data. '
  + 'For broad date-range audits, use run_sql_query when available. Aggregate on the phone and page detailed reads by date and ID. '
  + 'Use dedicated tools for the saved program, displayed goals and PRs, or simple lookups. '
  + 'Training changes require approval in RepForge. When status is awaiting_approval, '
  + 'ask the user to review the change on the phone and use repforge_get_operation after they act. '
  + 'Do not rerun the write or report the change saved until the operation reports applied. '
  + 'When the user asks to show their analysis in RepForge, use repforge_save_report if available. '
  + 'Include the written analysis and an optional native GenUI dashboard with the real data you read.';

function serverFor(phone) {
  const server = new Server({ name: 'repforge', version: '0.1.0' }, {
    capabilities: { tools: {} },
    instructions,
  });
  server.setRequestHandler('tools/list', async (_request, context) => {
    try {
      const catalog = await phone.listTools(context.mcpReq.signal);
      if (!Array.isArray(catalog?.tools)) {
        throw new PhoneError('RepForge returned an invalid tool list. Check the MCP session on your phone.');
      }
      return { tools: catalog.tools };
    } catch (error) {
      throw new ProtocolError(INTERNAL_ERROR, messageFor(error));
    }
  });
  server.setRequestHandler('tools/call', async ({ params }, context) => {
    try {
      const result = await phone.callTool(params, context.mcpReq.signal);
      if (!Array.isArray(result?.content)) {
        throw new PhoneError('RepForge returned an invalid tool result. Check the MCP session on your phone.');
      }
      return result;
    } catch (error) {
      return { isError: true, content: [{ type: 'text', text: messageFor(error) }] };
    }
  });
  return server;
}

function messageFor(error) {
  return error instanceof PhoneError ? error.message : 'The RepForge companion encountered an unexpected error.';
}

try {
  const phone = new Phone(parsePairingCode(process.env.REPFORGE_MCP_PAIRING));
  delete process.env.REPFORGE_MCP_PAIRING;
  serveStdio(() => serverFor(phone), {
    transport: new StdioServerTransport(process.stdin, process.stdout, { maxBufferSize: 4 * 1024 * 1024 }),
    onerror: () => process.stderr.write('The RepForge MCP connection encountered a protocol error.\n'),
  });
} catch (error) {
  process.stderr.write(`${messageFor(error)}\n`);
  process.exitCode = 1;
}
