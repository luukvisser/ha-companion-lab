"""ha_restart.py: the Python side of tools/ha-restart.sh (lab ha-restart), in the lab's Python
container (/out the results folder; the lab's Home Assistant at $HA_URL with its token at /token).

    ha_restart.py level <debug|info>   homeassistant.core's log level (logger.set_level; set before
                                       every stop), for the stop events in Home Assistant's log
    ha_restart.py running <seconds>    waits until Home Assistant reports RUNNING; prints the time
    ha_restart.py page-mark <name>     marks the app's page and records its connection events
                                       (writes <name>.page-before.json)
    ha_restart.py page-check <name>    reads them back (writes <name>.page-after.json)
    ha_restart.py report <name>        <name>.json from the run's files (times, HA log, sniffer log,
                                       page files) and one summary line
    ha_restart.py summary <name>...    per app state: the ranges over the given rounds
    ha_restart.py --self-test          the report's parsing on a made-up run

Times are the host's clock: the sniffer's and Home Assistant's log lines come from this machine's
clock; the page's Date.now() is the emulator's, put on the host's clock with the offset measured
when the page was marked (half the DevTools round trip is its error).
"""
import asyncio, json, os, re, sys, time, urllib.request
from datetime import datetime

OUT = os.environ.get("LAB_OUT", "/out")
HA_URL = os.environ.get("HA_URL", "http://127.0.0.1:8124")


def ha(path, body=None):
    token = open("/token").read().strip()
    req = urllib.request.Request(HA_URL + path, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(req, timeout=5))


def level(lvl):
    ha("/api/services/logger/set_level", {"homeassistant.core": lvl})


def running(seconds):
    end = time.time() + seconds
    while time.time() < end:
        try:
            if ha("/api/config").get("state") == "RUNNING":
                print(f"{time.time():.3f}")
                return
        except Exception:
            pass
        time.sleep(0.25)
    sys.exit("Home Assistant not RUNNING after %s s" % seconds)


# The page's side: a mark that a reload would lose, and the frontend connection's own events.
MARK_JS = """(() => {
  const ha = document.querySelector('home-assistant');
  const c = ha && ha.hass && ha.hass.connection;
  if (!c) return { error: 'no hass.connection' };
  const log = [];
  window.__labRestart = { mark: %s, log };
  for (const e of ['disconnected', 'ready', 'reconnect-error']) c.addEventListener(e, () => log.push([e, Date.now()]));
  document.addEventListener('visibilitychange', () => log.push(['visibility-' + document.visibilityState, Date.now()]));
  return { now: Date.now(), timeOrigin: performance.timeOrigin, connected: ha.hass.connected,
           path: location.pathname, visibility: document.visibilityState };
})()"""
CHECK_JS = """(() => {
  const r = window.__labRestart, ha = document.querySelector('home-assistant');
  return { mark: r ? r.mark : null, log: r ? r.log : null, now: Date.now(), timeOrigin: performance.timeOrigin,
           connected: !!(ha && ha.hass && ha.hass.connected), path: location.pathname,
           visibility: document.visibilityState };
})()"""


async def page(name, which):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from lablib import Cdp, connect
    async with await connect() as ws:
        cdp = Cdp(ws, timeout=20)
        ta = time.time()
        v = await cdp.ev(MARK_JS % json.dumps(name) if which == "before" else CHECK_JS)
        tb = time.time()
    v = v or {}
    v["host_before"], v["host_after"] = ta, tb
    if "now" in v:
        v["clock_offset_s"] = round(v["now"] / 1000 - (ta + tb) / 2, 3)  # emulator minus host
        v["clock_error_s"] = round((tb - ta) / 2, 3)
    json.dump(v, open(f"{OUT}/{name}.page-{which}.json", "w"))
    print(json.dumps({k: v.get(k) for k in ("error", "connected", "path", "visibility", "mark") if k in v}))


ANSI = re.compile(r"\x1b\[[0-9;]*m")
TS = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3,6}(?:[+-]\d\d:\d\d)?)")


def ha_events(lines):
    """First time of each stop event in Home Assistant's log (homeassistant.core at debug)."""
    ev = {}
    for line in lines:
        line = ANSI.sub("", line)
        m = TS.match(line)
        if not m:
            continue
        t = datetime.fromisoformat(m.group(1)).timestamp()
        for name in ("homeassistant_stop", "homeassistant_final_write", "homeassistant_close"):
            if f"Bus:Handling <Event {name}" in line and name not in ev:
                ev[name] = t
        if re.search(r"\b(WARNING|ERROR)\b", line):
            ev.setdefault("problems", []).append(t)
    return ev


def sniff_conns(lines):
    """The sniffer's lines as one record per websocket connection (a port seen again starts a new one)."""
    recs, cur = [], {}
    for line in lines:
        m = re.match(r"^(\d+\.\d+) conn=(\d+) (.*)$", line.strip())
        if not m:
            continue
        t, port, rest = float(m.group(1)), int(m.group(2)), m.group(3)
        if rest.startswith("UPGRADE"):
            ua = re.search(r"UA='(.*)'$", rest)
            ua = ua.group(1) if ua else ""
            cur[port] = {"port": port, "kind": "webview" if "Mozilla/" in ua else "native", "ua": ua,
                         "upgrade": t, "events": []}
            recs.append(cur[port])
        elif port in cur:
            cur[port]["events"].append((t, rest))
    return recs


def first(rec, pat, after=None):
    for t, rest in rec["events"]:
        if (after is None or t >= after) and re.search(pat, rest):
            return t, rest
    return None, None


def r3(x):
    return None if x is None else round(x, 3)


def analyse(times, ha_lines, sniff_lines, before, after):
    t0, t_round = times["t0"], times["t_round"]
    # From the state's start (the page's mark): connections of app processes that fresh_app
    # replaced before that do not count as closed before the stop.
    t_state = times.get("t_state") or (before or {}).get("host_before") or t_round
    ev = ha_events(ha_lines)
    fin = datetime.fromisoformat(re.sub(r"(\.\d{6})\d*", r"\1", times["finished"].replace("Z", "+00:00"))).timestamp()

    def d(a, b):
        return r3(ev[b] - ev[a]) if a in ev and b in ev else None

    out = {"state": times["state"], "ha": {
        "stop_stage_s": d("homeassistant_stop", "homeassistant_final_write"),
        "stop_to_close_s": d("homeassistant_stop", "homeassistant_close"),
        "sigterm_to_stop_event_s": r3(ev["homeassistant_stop"] - t0) if "homeassistant_stop" in ev else None,
        "sigterm_to_exit_s": r3(fin - t0),
        "docker_stop_wall_s": r3(times["t1"] - t0),
        "warnings_errors_during_stop": len([t for t in ev.get("problems", []) if t0 <= t <= fin + 1]),
        "down_s": r3(times["t_start"] - fin),
        "start_to_running_s": r3(times["t_running"] - times["t_start"]),
    }}
    recs = sniff_conns(sniff_lines)
    at_stop, closed_before = [], []
    for rec in recs:
        end, _ = first(rec, r"\b(FIN|RST)$")
        if rec["upgrade"] < t0 and (end is None or end >= t0):
            sc, _ = first(rec, r"^S->C CLOSE", t0)
            cc, ccr = first(rec, r"^C->S CLOSE", t0)
            cf, _ = first(rec, r"^C->S (FIN|RST)$", t0)
            sf, _ = first(rec, r"^S->C (FIN|RST)$", t0)
            ref = sc if sc is not None else t0
            code = re.search(r"code=(\d+)", ccr or "")
            at_stop.append({
                "kind": rec["kind"], "port": rec["port"],
                "server_close_after_sigterm_s": r3(sc - t0) if sc else None,
                "client_close_reply_ms": round((cc - ref) * 1000) if cc else None,
                "client_close_code": int(code.group(1)) if code else None,
                "client_fin_after_server_close_s": r3(cf - ref) if cf else None,
                "server_fin_after_server_close_s": r3(sf - ref) if sf else None,
                "first_fin_by": None if cf is None and sf is None else
                ("client" if sf is None or (cf is not None and cf <= sf) else "server"),
            })
        elif rec["upgrade"] < t0 and end is not None and t_state <= end < t0:
            closed_before.append({"kind": rec["kind"], "closed_before_sigterm_s": r3(t0 - end)})
    out["at_stop"] = at_stop
    out["closed_before_stop"] = closed_before
    tr, tret = times["t_running"], times.get("t_return")
    back = [r for r in recs if r["upgrade"] >= times["t_start"]]
    out["after_restart"] = [{
        "kind": r["kind"], "after_running_s": r3(r["upgrade"] - tr), "after_start_s": r3(r["upgrade"] - times["t_start"]),
        "switched": first(r, r"^101 ")[0] is not None,
        "while_away": bool(tret) and r["upgrade"] < tret,
    } for r in back]
    if tret:
        wv = [r for r in back if r["kind"] == "webview" and r["upgrade"] >= tret]
        out["webview_after_return_s"] = r3(wv[0]["upgrade"] - tret) if wv else None
    # The page: did it reload (the mark gone or a new time origin), and when did the frontend's
    # connection report its events, on the host's clock relative to SIGTERM.
    pg = {}
    if before and "now" in before:
        off = before["clock_offset_s"]
        pg["clock_offset_s"], pg["clock_error_s"] = off, before["clock_error_s"]
        pg["connected_before"] = before.get("connected")
        if after:
            pg["reloaded"] = after.get("mark") != times["name"] or after.get("timeOrigin") != before.get("timeOrigin")
            pg["connected_after"] = after.get("connected")
            pg["events_after_sigterm_s"] = [[e, r3(t / 1000 - off - t0)] for e, t in (after.get("log") or [])]
    out["page"] = pg or None
    out["app"] = {"pid_before": times.get("pid_before") or None, "pid_after": times.get("pid_after") or None,
                  "same_process": bool(times.get("pid_before")) and times.get("pid_before") == times.get("pid_after"),
                  "fatal_lines_in_logcat": times.get("fatal"), "doze_at_stop": times.get("doze_at_stop")}
    return out


def fmt(x, unit="s"):
    return "-" if x is None else f"{x}{unit}"


def line(name, r):
    h = r["ha"]
    parts = [name, r["state"], "stop stage " + fmt(h["stop_stage_s"])]
    for c in r["at_stop"]:
        reply = "none" if c["client_close_reply_ms"] is None else f"{c['client_close_reply_ms']} ms"
        parts.append(f"{c['kind']}: close answered {reply}, first FIN {c['first_fin_by'] or '-'} "
                     f"+{fmt(c['client_fin_after_server_close_s'] if c['first_fin_by'] == 'client' else c['server_fin_after_server_close_s'])}")
    for c in r["closed_before_stop"]:
        parts.append(f"{c['kind']}: closed {c['closed_before_sigterm_s']} s before")
    if not r["at_stop"] and not r["closed_before_stop"]:
        parts.append("no app websocket at the stop")
    firsts = {}
    for c in r["after_restart"]:
        firsts.setdefault(c["kind"], c)
    parts.append("back: " + (", ".join(f"{k} +{fmt(c['after_running_s'])}{' (away)' if c['while_away'] else ''}"
                                       for k, c in firsts.items()) or "none"))
    if r.get("webview_after_return_s") is not None:
        parts.append(f"webview +{r['webview_after_return_s']} s after return")
    pg = r.get("page") or {}
    if "reloaded" in pg:
        parts.append("page reloaded" if pg["reloaded"] else "page kept")
    a = r["app"]
    parts.append("same process" if a["same_process"] else f"process {a['pid_before']} -> {a['pid_after']}")
    parts.append(f"fatal lines {a['fatal_lines_in_logcat']}")
    return "; ".join(parts)


def report(name):
    def read(suffix, kind="lines"):
        p = f"{OUT}/{name}.{suffix}"
        if not os.path.exists(p):
            return None if kind == "json" else []
        return json.load(open(p)) if kind == "json" else open(p, errors="replace").read().splitlines()
    times = read("times.json", "json")
    times["name"] = name
    r = analyse(times, read("ha.log"), read("sniff.log"), read("page-before.json", "json"), read("page-after.json", "json"))
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from lablib import save_result
    save_result(name, r, {"ha_restart": {k: times.get(k) for k in ("state", "away_s", "down_s", "watch_s", "return_s")}})
    print(line(name, r))


def summary(names):
    by = {}
    for n in names:
        p = f"{OUT}/{n}.json"
        if os.path.exists(p):
            r = json.load(open(p))
            by.setdefault(r["state"], []).append(r)

    def rng(vals, unit=" s"):
        vals = [v for v in vals if v is not None]
        return "-" if not vals else (f"{min(vals)}{unit}" if min(vals) == max(vals) else f"{min(vals)}-{max(vals)}{unit}")
    for state, rs in by.items():
        out = [f"{state} ({len(rs)} rounds): stop stage {rng([r['ha']['stop_stage_s'] for r in rs])}"]
        for kind in ("native", "webview"):
            cs = [c for r in rs for c in r["at_stop"] if c["kind"] == kind]
            if cs:
                out.append(f"{kind} at stop {len(cs)}x: reply {rng([c['client_close_reply_ms'] for c in cs], ' ms')}"
                           f" ({sum(c['client_close_reply_ms'] is None for c in cs)} none),"
                           f" client FIN +{rng([c['client_fin_after_server_close_s'] for c in cs])}")
            cb = [c for r in rs for c in r["closed_before_stop"] if c["kind"] == kind]
            if cb:
                out.append(f"{kind} closed before the stop {len(cb)}x")
            ba = [next((c for c in r["after_restart"] if c["kind"] == kind), None) for r in rs]
            out.append(f"{kind} back after RUNNING {rng([c['after_running_s'] for c in ba if c])}"
                       f" ({sum(c is None for c in ba)} rounds none)")
        rets = [r.get("webview_after_return_s") for r in rs if "webview_after_return_s" in r]
        if rets:
            out.append(f"webview after return {rng(rets)}")
        pages = [r["page"]["reloaded"] for r in rs if r.get("page") and "reloaded" in r["page"]]
        if pages:
            out.append(f"page reloaded {sum(pages)}/{len(pages)}")
        out.append(f"new process {sum(not r['app']['same_process'] for r in rs)}/{len(rs)}")
        print("; ".join(out))


def self_test():
    t0 = 1000.0
    times = {"name": "x", "state": "fg", "t_round": 900.0, "t0": t0, "t1": 1014.7, "t_start": 1020.0,
             "t_running": 1050.0, "t_return": None, "pid_before": "7", "pid_after": "7", "fatal": 0,
             "finished": datetime.fromtimestamp(1014.5).astimezone().isoformat()}
    stamp = lambda t: datetime.fromtimestamp(t).astimezone().isoformat(sep=" ", timespec="milliseconds")
    ha_lines = [f"{stamp(1000.2)} DEBUG (MainThread) [homeassistant.core] Bus:Handling <Event homeassistant_stop[L]>",
                f"{stamp(1010.23)} DEBUG (MainThread) [homeassistant.core] Bus:Handling <Event homeassistant_final_write[L]>"]
    sniff = ["950.000 conn=1 UPGRADE /api/websocket UA='Mozilla/5.0 (Linux; Android 17) Chrome/145'",
             "950.010 conn=1 101 Switching Protocols",
             "951.000 conn=2 UPGRADE /api/websocket UA='Home Assistant/2026.11.1'",
             "1000.300 conn=1 S->C CLOSE code=1000 (data frames so far 9)",
             "1000.305 conn=1 C->S CLOSE code=1000 (data frames so far 3)",
             "1000.301 conn=2 S->C CLOSE code=1000 (data frames so far 4)",
             "1002.306 conn=1 C->S FIN", "1010.303 conn=2 S->C FIN",
             "1051.000 conn=3 UPGRADE /api/websocket UA='Home Assistant/2026.11.1'"]
    before = {"now": 950_500, "timeOrigin": 1.5, "connected": True, "clock_offset_s": 0.5, "clock_error_s": 0.01}
    after = {"mark": "x", "timeOrigin": 1.5, "connected": True, "log": [["disconnected", 1003_000]]}
    r = analyse(times, ha_lines, sniff, before, after)
    assert r["ha"]["stop_stage_s"] == 10.03, r["ha"]
    wv, nat = r["at_stop"]
    assert (wv["kind"], wv["client_close_reply_ms"], wv["first_fin_by"]) == ("webview", 5, "client"), wv
    assert wv["client_fin_after_server_close_s"] == 2.006, wv
    assert (nat["kind"], nat["client_close_reply_ms"], nat["first_fin_by"]) == ("native", None, "server"), nat
    assert r["after_restart"][0]["after_running_s"] == 1.0, r["after_restart"]
    assert r["page"]["reloaded"] is False and r["page"]["events_after_sigterm_s"] == [["disconnected", 2.5]], r["page"]
    assert r["app"]["same_process"] is True
    line("x", r)
    print("ha_restart self-test ok")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "level":
        level(sys.argv[2])
    elif cmd == "running":
        running(float(sys.argv[2]))
    elif cmd in ("page-mark", "page-check"):
        asyncio.run(page(sys.argv[2], "before" if cmd == "page-mark" else "after"))
    elif cmd == "report":
        report(sys.argv[2])
    elif cmd == "summary":
        summary(sys.argv[2:])
    elif cmd == "--self-test":
        self_test()
    else:
        sys.exit(__doc__)
