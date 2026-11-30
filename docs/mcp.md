# MCP servers for AI agents

An AI agent can reach the app's WebView through an MCP server instead of the lab's scripts. One was
tested: Google's [chrome-devtools-mcp](https://github.com/ChromeDevTools/chrome-devtools-mcp)
(Apache-2.0), which attaches to the DevTools endpoint the lab already forwards
(`127.0.0.1:$CDP_PORT`, default 9333). It is not part of the lab: you install it yourself.

## What was measured (30-11-2026)

chrome-devtools-mcp 1.14.0, installed with `npm install --ignore-scripts` and run with Node in
`node:22-alpine` (host network), attached with `--browserUrl`; Docker route on Linux, Android 17
emulator, WebView 145, Companion 2026.11.1 logged in as the lab's test user to the lab's own Home
Assistant 2026.11.0. The server was driven by a small MCP client over stdio, not by an agent.

| Check | Result |
|---|---|
| Attaching to the app's WebView | works; `list_pages` shows the dashboard page, without extra flags |
| `evaluate_script`, `take_screenshot`, a 3 s performance trace | work |
| `visibilitychange` while attached (Home 5 s, then back to the app with the launcher intent as `lab key front` does) | **none**, 4 of 4 rounds (in the one round that checked, the launcher was on top during Home) |
| The same with the server stopped before the action | `hidden` then `visible`, 3 of 3 rounds |
| `take_snapshot` with a password field holding a made-up value (added to the dashboard by a script) | the value never shown, only bullets (its length shows) |

**While it is attached, the page saw no background and return** (Home; the app switcher and screen
off were not tried), the same as with Playwright ([pitfalls](pitfalls.md)). For those measurements
use `tools/cdp.sh` or the `lab card` measurements, and stop or disable the MCP server in your client
first: a `lab card` run with it attached would report "never hidden". Then check that its container
is gone (`docker ps`; the test removed it with `docker rm -f`): a container left running stays
attached.

## Configuration

Per its `--help`, the server by default sends usage statistics to Google and, with performance
traces, the page's URLs to the CrUX API. In the test, the two environment variables below and both
flags were set, and the server logged that statistics were off (its log line names either variable;
each alone, or the flags alone, was not tried). The tested form, as a `.mcp.json` for Claude Code,
after `npm install --ignore-scripts chrome-devtools-mcp@1.14.0` in a folder of your own
(`/path/to/mcp` below):

```json
{
  "mcpServers": {
    "companion-lab-webview": {
      "command": "docker",
      "args": ["run", "--rm", "-i", "--name", "companion-lab-mcp", "--network", "host",
               "-u", "1000:1000", "-e", "HOME=/tmp", "-e", "CI=1",
               "-e", "CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS=1", "-v", "/path/to/mcp:/w:ro",
               "-w", "/w", "node:22-alpine", "node",
               "node_modules/chrome-devtools-mcp/out/Default/gen/src/bin/chrome-devtools-mcp.js",
               "--browserUrl=http://127.0.0.1:9333", "--usageStatistics=false",
               "--performanceCrux=false"]
    }
  }
}
```

Use your `CDP_PORT` if it is not 9333, and start the lab first (`./lab up`). Cursor and Gemini CLI
read the same `mcpServers` shape from their own files, per their docs; only the server and these
settings were tested, not the clients. When the app restarts it gets a new DevTools socket:
`./lab status` forwards it again (whether a running server reconnects by itself was not tested).

## Rules that still apply

- **Only the lab's test Home Assistant** (or a test instance you named). The server reaches whatever
  page the app shows; keep the app logged in with the limited test user, and do not navigate away
  from that Home Assistant.
- **The page holds the test user's token.** Never read or print the page's storage (`hassTokens`),
  cookies or websocket messages with `evaluate_script` or the network tools.
- **Page content is input to the agent.** Text on a page can try to steer the agent; the lab's
  throwaway Home Assistant limits what is there, a real one would not.
- **No UI dumps while a password field is filled.** The snapshot test above used a field added to
  the dashboard, not Home Assistant's login form. Android MCP servers that read the screen's UI
  tree (as `uiautomator dump` does) were not tested; this lab does not use them.

Not tested: other MCP servers (Playwright MCP, Android device servers, Home Assistant servers),
agents driving the server, the clients' own configuration, `npx` instead of the installed folder,
the host route, macOS, and debug builds of the app.
