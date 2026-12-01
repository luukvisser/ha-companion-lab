"""connected.py [seconds]: waits until the app's page has Home Assistant's frontend connected
(`hass.connected` of its <home-assistant> element), polling DevTools on localhost:$CDP_PORT every
0.25 s. lib.sh's fresh_app runs it once a page is on DevTools.

Exit codes: 0 connected; 1 not within the time (default 30 s), or the page went away (DevTools
stopped answering: the WebView crashed); 2 the page is Home Assistant's login or onboarding (the app
is not logged in). Read-only: it evaluates one expression, and prints only the page's path.
"""
import asyncio, json, os, sys, time, urllib.request

import websockets

PORT = int(os.environ.get("CDP_PORT", "9333"))
EXPR = ("(() => { const h = document.querySelector('home-assistant');"
        " return JSON.stringify({p: location.pathname, c: !!(h && h.hass && h.hass.connected)}); })()")


def pages():
    """The WebView's http pages; raises when DevTools does not answer (its process is gone)."""
    ps = json.load(urllib.request.urlopen(f"http://127.0.0.1:{PORT}/json", timeout=2))
    return [p for p in ps if p.get("type") == "page" and p.get("url", "").startswith("http")]


async def state(page):
    """(path, connected) of the page; raises when it does not answer in time (a busy page)."""
    async with websockets.connect(page["webSocketDebuggerUrl"], max_size=None, open_timeout=2) as ws:
        await ws.send(json.dumps({"id": 1, "method": "Runtime.evaluate",
                                  "params": {"expression": EXPR, "returnByValue": True}}))
        r = json.loads(await asyncio.wait_for(ws.recv(), 2))
    v = json.loads(r["result"]["result"]["value"])
    return v["p"], v["c"]


async def main():
    limit = float(sys.argv[1]) if len(sys.argv) > 1 else 30
    end, fails, path = time.monotonic() + limit, 0, "?"
    while time.monotonic() < end:
        try:
            ps = pages()
            fails = 0
        except Exception:
            ps, fails = [], fails + 1
        # Four failures in a row (1 s): the DevTools socket is gone with its process.
        if fails >= 4:
            print("the page went away (the WebView's process ended)", file=sys.stderr)
            return 1
        try:
            s = await state(ps[0]) if ps else None
        except Exception:
            s = None  # a page busy loading answers late; ask again
        if s:
            path, connected = s
            if connected:
                return 0
            if path.startswith(("/auth/", "/onboarding")):
                print(f"the app shows {path}: not logged in", file=sys.stderr)
                return 2
        await asyncio.sleep(0.25)
    print(f"the page ({path}) did not connect to Home Assistant within {limit:.0f} s", file=sys.stderr)
    return 1


sys.exit(asyncio.run(main()))
