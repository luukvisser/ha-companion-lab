# MCP servers for AI agents

An AI agent can reach the app's WebView through an MCP server instead of the lab's scripts. One was
tested: Google's [chrome-devtools-mcp](https://github.com/ChromeDevTools/chrome-devtools-mcp)
(Apache-2.0), which attaches to the DevTools endpoint the lab already forwards
(`127.0.0.1:$CDP_PORT`, default 9333). It is not part of the lab: you install it yourself.

For the lab's own Home Assistant, `tools/mcp-ha.sh` runs ha-mcp: see
[the last section](#the-labs-home-assistant-ha-mcp).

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

## The lab's Home Assistant: ha-mcp

[ha-mcp](https://github.com/homeassistant-ai/ha-mcp) (MIT) gives an agent tools to read and change
a Home Assistant: states, history, dashboards, automations, helpers, and in write mode also
restarts and backups. Pointed at a real Home Assistant, one wrong call changes a household's
setup, so the lab runs it only through `tools/mcp-ha.sh`:

- **Only the lab's own instance.** The server runs in the network namespace of the stack's
  `lab-proxy` container (pinned by its ID), where the stack's lockdown leaves only the lab's own
  network; Home Assistant is the proxy's port 8123 there. It uses the stack's own token; `HA_URL`
  and `HA_TOKEN_FILE` (`./lab up --own-ha`) are not used. Before starting, the script checks that
  `lab-ha` and `lab-proxy` are the stack's own running containers (compose project and service),
  that `LAB_HA_PORT` is `lab-proxy`'s port, that the lockdown is loaded in its namespace, and that
  this port accepts the stack's token. A restart of `lab-proxy` after these checks and before the
  server starts (a moment) is not caught.
- **Read-only by default**, with ha-mcp's own read-only mode: write tools are hidden and every
  write call is refused. `--write` allows writes to the throwaway instance.
- **Creating or changing configuration needs a key first** (dashboards, automations, scripts,
  helpers, scenes); per ha-mcp's source, deleting them, restarts, backups and service calls do
  not. ha-mcp publishes the key in its own guide (`ha_get_skill_guide`); it changes hourly and
  with every server start, so an agent reads the guide and passes the key as `BestPracticeKey`
  on the retry. The snapshots ha-mcp takes before a write stay in the container's `/tmp` and are
  gone when the server stops.
- **Nothing else leaves the container.** Update checks (ha-mcp's and its bundled FastMCP's) and the
  settings web page are off, and proxy settings (from the environment or Docker's own configuration)
  are cleared, also for the script's token check; the container runs without capabilities, with a
  read-only root filesystem and limits on memory and processes. The token is read from the mounted
  token file by the server's process: it is not on a command line or in the container's
  configuration (`docker inspect`), and it is never printed. stdout carries only the MCP protocol.
- **Install and remove.** `tools/mcp-ha.sh install` puts ha-mcp 9.3.0 and its dependencies, as
  wheels by version and hash (`tools/mcp-ha/requirements.txt`), into `$LAB_STATE_DIR/mcp-ha`
  (default `~/ha-companion-lab-data/state`, see [settings](settings.md)); remove it with
  `rm -rf` of that folder. Trivy's audit of the requirements cannot see what ha-mcp bundles
  inside its own wheel (FastMCP, the MCP SDK, websockets).

Start the lab first: the client starts the script when it starts, and the script refuses while the
lab's Home Assistant is down (reconnect the server in the client after `./lab up`). Stop the server
in the client before `./lab down`: its container (`lab-mcp-ha-*`) is not one of the stack's. As a
`.mcp.json` for Claude Code (add `"args": ["--write"]` for writes):

```json
{
  "mcpServers": {
    "companion-lab-ha": { "command": "/path/to/ha-companion-lab/tools/mcp-ha.sh" }
  }
}
```

Measured on 30-11-2026 (ha-mcp 9.3.0 in `python:3.14-slim`, the lab's Home Assistant 2026.11.0,
Docker route on Linux, driven by a small MCP client through `tools/mcp-ha.sh`):

| Check | Result |
|---|---|
| Read-only | 40 tools; reading a state and the test dashboard works; a dashboard write was refused with `READ_ONLY_MODE` ("no changes were made"), and so was a backup in the same mode in a run without the script |
| `--write` | 77 tools, including `ha_restart`, backups and deleting dashboards; a change to the test dashboard's title (with the key) went through and was reverted to an identical configuration |
| From the server's namespace | `pypi.org` did not resolve; TCP connections to an internet address, to the Docker bridge's gateway and to this machine's own LAN address on port 8123 (where another Home Assistant answers from the machine itself) all timed out |
| The server's log | no HTTP request other than to the lab's Home Assistant (it logs each HTTP request, not websocket traffic); before the namespace and the FastMCP setting, FastMCP asked PyPI for updates although ha-mcp's own check was off |
| The token | not in a tool result, the server's log, or the container's configuration (`docker inspect`) |
| Refused before any request to Home Assistant | a `LAB_HA_PORT` that is not `lab-proxy`'s; `lab-proxy` restarted without its lockdown; `lab-proxy` stopped; `lab-ha` not running (after `stack.sh down`) |

Not tested: a `lab-proxy` of another compose project (the label check), the clients' own
configuration, ha-mcp's other tools, other Home Assistant versions, arm64, macOS and the host
route.
