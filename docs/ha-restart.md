# The app's websockets at a Home Assistant restart (`lab ha-restart`)

`./lab ha-restart` stops the lab's Home Assistant and starts it again, with the app in a given
state, and measures what happens to the app's two websockets: the native one (the app's own
connection, OkHttp) and the dashboard's in the WebView. It turns the hand measurements behind
[home-assistant/core#195574](https://github.com/home-assistant/core/issues/195574) and
[home-assistant/android#8010](https://github.com/home-assistant/android/issues/8010) into one
command.

```bash
./lab ha-restart                      # fg, bg, idle and noapp, 3 rounds each (about an hour)
./lab ha-restart -r 3 -l main fg bg   # only these states; results named ha-restart-main-...
```

Only with the lab's own Home Assistant (`./lab up`, not `--own-ha`): it stops that container. The
app must be logged in there, as `./lab up` does. The lab's Home Assistant is shared by every
`LAB_INSTANCE`, so nothing else should use it during a run.

## A round

1. The packet logger starts (below), then the app starts fresh (`fresh_app`) and settles
   (`RESTART_SETTLE`, 30 s). A round without an app websocket to the lab's Home Assistant stops
   here.
2. The page gets a mark (a value on `window` that a reload loses) and a recorder of the frontend
   connection's own events (`disconnected`, `ready`, `reconnect-error`) and of
   `visibilitychange`, over plain CDP.
3. The app goes into its state for `RESTART_AWAY` (60 s):
   - `fg`: stays in front.
   - `bg`: Home key.
   - `idle`: Home key, battery unplugged (`dumpsys battery unplug`), screen off, forced deep doze
     (`dumpsys deviceidle force-idle`).
   - `noapp`: force-stopped, and again right before the stop (once the app ran again within 7 s
     of a force-stop): Home Assistant's stop without the app, the baseline.
4. `homeassistant.core` goes to debug for the stop's events (`logger.set_level`, set again before
   every stop; the run sets it back to `info` at its end), and the container stops
   (`docker stop -t 60`, the same as a container restart's stop).
5. After `RESTART_DOWN` (5 s) the container starts again, the stack's outbound rules are loaded
   into its new network namespace (`stack.sh lockdown`), and the script waits for `RUNNING`.
6. The app stays in its state for `RESTART_WATCH` (60 s), then is woken and brought to the front
   (not in `fg`) and given `RESTART_RETURN` (30 s).
7. The page is read back (mark, events, `hass.connected`), and logcat is counted for crashes.

## What it reports

A line per round, a summary per state at the end, and per round in `$OUT_DIR`:
`ha-restart-<label>-<state>-<n>.json` with its `.meta.json` (app, WebView, Android versions), the
packet log (`.sniff.log`), the stop's lines from Home Assistant's log (`.ha.log`), the page's
records (`.page-before.json`, `.page-after.json`) and the round's times (`.times.json`).

| Field | What | From |
|---|---|---|
| `ha.stop_stage_s` | `homeassistant_stop` to `homeassistant_final_write`: the stop's wait for its clients | Home Assistant's log |
| `ha.sigterm_to_exit_s`, `docker_stop_wall_s` | SIGTERM to the container's exit (`FinishedAt`), and `docker stop`'s own wall time | Docker |
| `at_stop[]` | per websocket open at the stop (`native`, `webview`): when the server sent its close frame, how many ms later the app answered it (`null`: never) and with which code, when each side sent its FIN, and who closed first | packet log |
| `closed_before_stop[]` | app websockets that had already closed before the stop (the WebView's in doze, for one) | packet log |
| `after_restart[]` | each websocket that came back: seconds after `RUNNING` (negative: before it) and after the container's start, and whether that was while the app was still away | packet log |
| `webview_after_return_s` | the WebView's reconnect after the app came back to the front | packet log |
| `page.reloaded` | the mark is gone or the page has a new time origin: the page loaded anew | the page |
| `page.events_after_sigterm_s` | the frontend connection's events in seconds after SIGTERM (the emulator's clock put on the host's, `page.clock_offset_s`; its error is `page.clock_error_s`) | the page |
| `app.same_process`, `fatal_lines_in_logcat` | whether the app kept its process; `FATAL EXCEPTION` and `Fatal signal` lines (all processes) in the round | adb |

The packet logger (`tools/cdp/wssniff.py`) runs in a container in `lab-proxy`'s network namespace
with only `NET_RAW`, and sees the traffic between the lab's proxy and Home Assistant. It logs the
upgrade request's path and User-Agent (the app's native websocket and its WebView tell themselves
apart there), the 101 answer, close, ping and pong frames with the close code, and FIN and RST. It
counts data frames and never prints them: no message content, no tokens.

## Reading the numbers

- The timings are the emulator's, against a Home Assistant in a container with one CPU: compare
  states and builds with each other, not with a phone ([pitfalls](pitfalls.md)).
- `RUNNING` is polled four times a second from a container: the `after_running_s` values carry
  that much error. A websocket can come back before `RUNNING` (a negative value): with the app in
  front, the WebView's did so 6-15 s before it in every round measured below.
- A container stop is not Home Assistant's own restart (Settings, or `homeassistant.restart`),
  which keeps the process's container and network; this command measures the container's stop
  and start.
- Not yet run with a debug build of the app ([app-builds.md](app-builds.md)).

## Measured with it

01-12-2026, the Docker route on Linux, Android 17 emulator (google_apis x86_64, software
rendering), WebView 145.0.7632.218, the release app 2026.11.1-minimal, the lab's Home Assistant
2026.11.0, the defaults above, 3 rounds per state. Other containers ran on the machine at the same
time (load average 2-9), so take the seconds as rough.

| State | Stop stage | Native websocket at the stop | WebView websocket at the stop | Back after the container's start | Page |
|---|---|---|---|---|---|
| `fg` | 10.034-10.047 s | no answer to the close frame; the connection closes at +10.00 s, when Home Assistant's close timeout runs out (both sides' FIN within 3 ms) | answers in 3-15 ms (1000), closes its connection at +2.01 s | WebView 5.3-6.2 s (6-15 s before `RUNNING`), native 20.9-21.3 s | `disconnected` 2.09-2.15 s after SIGTERM, `ready` 25.4-27.4 s; no reload, same process |
| `bg` | 10.008-10.036 s | as `fg` | answers in 3-7 ms, closes at +2.01 s | native 20.3-21.3 s, while away; WebView only after the return, 1.8-2.3 s after it | `disconnected` only after the return (0.05-0.14 s after `visible`), `ready` 0.7-1.1 s later; no reload, same process |
| `idle` | 10.032-10.040 s | as `fg` (doze `IDLE` at the stop) | already closed, 6.9-7.0 s before the stop | native 20.6-20.8 s, while away; WebView 4.4-5.0 s after the return | `disconnected` 0.05-0.46 s after `visible`, `ready` 0.8-1.4 s later; no reload, same process |
| `noapp` | 0.024-0.079 s | none | none | after the app's cold start: WebView 5.0-5.8 s after the return | (a new process) |

`docker stop` took 14.8-16.3 s with the app running and 4.8-9.5 s without (9.5 s in the first
round after `lab up`). With the app running no round logged a warning or error during the stop,
and the app kept its process. The `noapp` rounds logged 0-4 warnings or errors each, from setups
that the stop cancelled: a `noapp` round is short, so Home Assistant was still starting up from the
round before (or from `lab up`). Logcat's crash lines (0-3 a round) matched
the number of times `fresh_app` had to relaunch the app at the round's start (the WebView crash at
start, [pitfalls](pitfalls.md)).

The 29-11 and 30-11 hand measurements behind the issues above gave the same picture
([pitfalls](pitfalls.md)): the native websocket of 2026.11.1 never answers the close frame, so Home
Assistant's stop waits its 10 s close timeout; the WebView answers at once and closes its
connection 2 s later.
