# RepForge MCP companion

The companion gives a local MCP client access to a live RepForge session on your Android phone. The phone and computer must be on the same local network. The assistant can read the data available to the built-in Coach. Review proposed changes on your phone before they are applied. Your MCP client or its model provider may retain the tool data it receives.

## Connect

1. Install [Node.js](https://nodejs.org/) 20.12 or newer. Run `npm ci --ignore-scripts` in this directory.
2. Open the MCP beta in RepForge, start a pairing session, and copy its pairing code. You can switch to other apps unless the pairing screen says Android did not allow it. Swiping RepForge away ends the session.
3. Give the local MCP process the code as `REPFORGE_MCP_PAIRING`. Configure your client to run `node` with the absolute path to this directory's `index.mjs` as its argument.
4. Restart the server in your MCP client. Ask the assistant to list some recent workouts, then check your phone when it proposes a change.

Use a private local configuration. Treat the pairing code as a session credential and keep it out of chat messages, command history, and shared configuration files. Disconnect on your phone to revoke the code. Start a new pairing session, replace the credential, and restart the companion to reconnect.

## Codex

Set the environment variable before starting Codex, and add this entry to the local Codex configuration. Replace the sample path with the path on your computer.

```toml
[mcp_servers.repforge]
command = "node"
args = ["C:/path/to/RepForge/tools/repforge-mcp/index.mjs"]
env_vars = ["REPFORGE_MCP_PAIRING"]
```

For a GUI that cannot inherit the variable, use the private file approach below. [Codex MCP configuration](https://developers.openai.com/codex/mcp/)

## Claude Code

Add a local or user-scoped MCP configuration with the following entry. Claude Code expands the environment variable when it starts the server.

```json
{
  "mcpServers": {
    "repforge": {
      "type": "stdio",
      "command": "node",
      "args": ["C:/path/to/RepForge/tools/repforge-mcp/index.mjs"],
      "env": { "REPFORGE_MCP_PAIRING": "${REPFORGE_MCP_PAIRING}" }
    }
  }
}
```

[Claude Code MCP configuration](https://code.claude.com/docs/en/mcp#environment-variable-expansion-in-mcp-json)

## Antigravity and desktop clients

If the desktop client starts without inheriting your shell's environment, use a temporary file outside the repository in a directory only you can access. Put one assignment in the file, `REPFORGE_MCP_PAIRING=` followed by the code from the phone. Restrict access to the file to your user account and remove it after the session.

In Antigravity's MCP configuration, use the following entry. For Codex desktop, use the same argument list under `args` in the TOML entry above and omit `env_vars` when using this file.

```json
{
  "mcpServers": {
    "repforge": {
      "command": "node",
      "args": [
        "--env-file=C:/Users/you/.repforge/session.env",
        "C:/path/to/RepForge/tools/repforge-mcp/index.mjs"
      ]
    }
  }
}
```

[Antigravity MCP configuration](https://antigravity.google/docs/mcp/#mcp-configuration-structure) · [Node.js environment file option](https://nodejs.org/api/cli.html#--env-fileconfig)

## Read reports on the phone

Turn on **Save activity as a chat** when starting a pairing. Open **AI Coach → Past conversations → MCP activity** to read the session. You can open it during pairing or return to it later. This view needs no RepForge AI key.

Ask the desktop assistant to show its analysis in RepForge. It can call `repforge_save_report` with Markdown in `text` and an optional native GenUI object in `dashboard`. For example:

```json
{
  "text": "Strict pull-ups improved from 7 to 9 reps.",
  "dashboard": {
    "component": "DynamicChart",
    "props": {
      "title": "Strict pull-ups",
      "type": "line",
      "labels": ["October", "November"],
      "values": [7, 9]
    }
  }
}
```

The phone receives reports the assistant explicitly saves and the tool activity from the pairing. The desktop app holds the rest of the conversation.

## Verify

Run `npm test`. The tests use a synthetic HTTPS phone fixture and exercise MCP discovery and calls with both the legacy and current SDK protocol versions. The stdio round-trip tests require a private IPv4 interface on the test computer.

With the companion dependencies installed, run the following from `workout-logger/` to exercise the real companion against RepForge's TLS server and approval flow using synthetic training data.

```sh
flutter test --dart-define=REPFORGE_MCP_DESKTOP_SMOKE=true test/mcp_live_flow_test.dart
```
