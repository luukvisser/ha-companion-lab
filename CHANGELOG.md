# Changelog

Dates are DD-MM-YYYY.

## Unreleased

Since then (11-11-2026):

- **WebView 158 by default:** `lab up` installs the pinned WebView 158.0.8127.92 over the image's
  145 when the emulator reports another version and its APK is at `WEBVIEW_APK` (you download it;
  docs/webview.md). Without the file, on an arm64 host, or when the install fails, it prints a note
  and goes on with the WebView it has. `WEBVIEW_VERSION=` keeps the image's.
- **`lab up` warns on a busy host:** when the 5-minute load average per CPU is above 1.0 it says
  so (the emulator may stall and the login time out) and goes on. Measured on a 4-CPU host: 0.3
  to 1.2 per CPU with only check runs (09-12-2026), 3.5 to 5.3 in the `lab up` runs that failed
  (08-12-2026).
- **`setup/app-login.sh` reads the address back:** after typing the Home Assistant address it reads
  the field again; on a difference it empties the field and types again, up to three times, then
  stops with "could not type the address into the app" instead of a login that never comes.
- **`setup/app-login.sh` answers "isn't responding":** an ANR dialog on the screen (System UI's,
  the launcher's) is answered with Wait, and the login goes on. On 08-12-2026, with a load average
  of 12 to 24 on 4 CPUs, System UI's dialog covered the app's welcome screen until `lab up` gave up.
- **Avent entry follows `LAB_AVENT_LAN`:** `stack/stack.sh up` removes and adds the Avent entry
  again when its cameras are not the fake Tuya API's devices of this run. An entry made with the
  fake LAN monitors on kept the second monitor's camera after a `stack.sh down` and an `up` with
  them off, and stayed in setup_retry (DEVICE_NOT_EXIST): measured on 08-12-2026.
- **gitleaks check needs the full history:** `tools/checks.sh` no longer reports gitleaks ok when
  it did not see the whole history. In a copy without git history (`git archive`, 0 commits
  scanned), a shallow clone, or a partial clone whose missing blobs it could not fetch, gitleaks
  exited 0 and the check passed; it now fails and says why. Replace refs and grafts no longer hide
  commits from the scan; a `-diff` or `binary` attribute, a textconv driver, a type change (a
  symlink replaced by a file) or `log.showRoot=false` no longer hides a file's content, and
  `color.ui=always` no longer hides the whole history. Still not scanned (gitleaks reads only the
  diffs): content introduced only in a merge commit, commit and tag messages, and blobs reachable
  only from a tag.
- **`lab webview install <apk>`:** installs an Android System WebView you downloaded yourself
  (APKMirror, `x86 + x86_64`, x86_64 hosts only; not in the repository) over the image's WebView
  145, only when its SHA-256 is pinned (158.0.8127.92 so far) and it carries Google's WebView
  signing certificate (`setup/apk_signer.py`, Python's standard library; an APK with a v3.1
  signature block is refused); the checks and the install read one private copy of the file. It
  drops the snapshot and prints the version the emulator reports ([docs/webview.md](docs/webview.md)).
  Measured on 08-12-2026 (HA 2026.12.1, app 2026.11.1): the WebView crash at start (SIGSEGV, fault
  address 0x18, [pitfalls](docs/pitfalls.md)) also happens on 158; crashes in 4 cold starts with
  software rendering 145 0, 158 1; with `--gpu` 145 4, 158 1. A new AVD or avd volume has WebView
  145 again.
- **Home Assistant 2026.12.1:** the lab's Home Assistant is now 2026.12.1 (was 2026.11.0), pinned
  by digest. Results measured on 2026.11.0 stay as they are in the docs. Checked on 08-12-2026 from
  a fresh data folder (onboarding, test user, Avent add-on, the app's login and a cold start) with
  the release app 2026.11.1, Android 17 (system image `x86_64-37.0_r08`, the newest Google lists)
  and WebView 145.0.7632.218, software rendering.
- **snapshot kept for a logged-in app:** `setup/app-login.sh` drops the snapshot only when it
  starts the onboarding, no longer when it finds the app already logged in, so a `lab up` whose app
  then does not come up keeps a good snapshot.
- **`lab app install <apk>`:** installs a build of the app (a debug build) as `PKG`, refuses an APK
  of another package, uninstalls first when the signing key differs, and lets the next `lab up`
  log in when the login went; the check and the install read one private copy of the APK in the
  lab's state folder (removed afterwards).
- **app start:** the lab starts the app's own launcher activity (`APP_ACTIVITY`) with `am start`
  and the flags a launcher sends, instead of `monkey`, which opened LeakCanary in a debug build.
  `launch_app` prints `am`'s error lines (a wrong `APP_ACTIVITY`, no app) and fails. Times that
  include the return to the app (`lab card bg-video`'s times from the relaunch, and anything timed
  across `return_app`) no longer include `monkey`'s own start (median 1.2 s, against 0.11 s for
  `am start`): compare them in absolute ms only with results from after this change. Builds
  compared within one run are not affected.
- **`LAB_INSTANCE`:** a second lab with its own emulator, AVD, settings file and results folder,
  sharing the SDK and the lab's Home Assistant; `lab up` refuses while another lab's emulator runs.
- **faster start:** `EMULATOR_SNAPSHOT=on` starts the emulator from a snapshot of the logged-in
  app (`lab snapshot save|drop|status`), saved once the guest has settled and only with 8 GB free;
  off by default. The app counts as started once its page is connected to Home Assistant
  (`hass.connected`) instead of 5 s after the page appeared, and `lab up` shows the relaunches.
- **docs:** [a build of the app from a checkout](docs/app-builds.md) (SDK packages, build-tools,
  LeakCanary's launcher, a signing key per build), a pitfall on the app's two websockets at a Home
  Assistant restart, and [MCP servers](docs/mcp.md): chrome-devtools-mcp tested on the app's
  WebView (works; hides `visibilitychange` while attached), with a configuration that keeps its
  telemetry off.
- **`lab ha-restart`:** stops and starts the lab's Home Assistant with the app in front, in the
  background, in deep doze or stopped, and measures the app's websockets: Home Assistant's stop
  stage, how soon each websocket answers the close frame and who closes the connection (a passive
  packet logger, no message content), when they come back, and whether the page reloads
  ([docs/ha-restart.md](docs/ha-restart.md)).
- **`tools/mcp-ha.sh`:** ha-mcp as an MCP server on the lab's own Home Assistant only (in
  `lab-proxy`'s locked-down network, with the stack's token), read-only unless `--write`.
- **audio by default:** the test camera streams `pattern_pcma` (with G.711 audio) and the emulator
  has a silent sound card (`EMULATOR_AUDIO=silent`); fixes for `lab up` after `lab down`, a stale
  AVD lock, and the stream recorded in `meta.json`.
- **`lab card doubletap`** uses Chrome's synthesized double tap and zooms in with `ptz_digital`:
  touch events sent one by one reach the page several times slower than sent.
- **fake LAN monitors** (`LAB_AVENT_LAN=on`, with the Avent add-on): two fake baby monitors on the
  Tuya LAN protocol (3.3, 3.4, 3.5; `stack/lan_monitor.py`) for the integration's LAN client:
  discovery, the session-key handshake, heartbeats, queries, writes and pushes, the session limit
  and wrong-key hold measured on a real monitor, and faults (`stack.sh lan`); the fake cloud reports
  both with their made-up local keys. CI runs the fake's self-test against tinytuya.
- **fake cloud scenarios:** every device reports a made-up mac (RFC 7042 documentation range), so
  redaction can be checked; `POST /lab/device` sets a device offline, its firmware (`verSw`), hides
  it from the device lists, or makes `tuya.m.device.get` fail with an error code.
- **new `lab card` measurements:** `menu` (the menu's layout per frame after a return), `taps` (menu
  buttons tapped while the media loads, traced to the action the card runs) and `config` (every
  camera card of a dashboard file: loads without a configuration error?).
- **CI:** actionlint, zizmor and gitleaks in `tools/checks.sh`; trivy over the requirements files
  and the built images, weekly too (reported, not blocking); Dependabot for the actions, the
  requirements files and the base images.

First public version (11-11-2026):

- **core:** an Android 17 emulator in Docker (or on the host) with the Home Assistant Companion
  app, logged in as a limited test user; checked downloads and an explicit Android SDK licence
  step; Playwright and plain-CDP tools; `./lab` as the front door; a `meta.json` with every result.
- **the lab's Home Assistant (`stack/`):** a throwaway, internet-free Home Assistant started by
  `./lab up`, with go2rtc, a synthetic test stream, a test camera and a hidden test dashboard; an
  optional Philips Avent add-on with a fake vendor API, a simulated bridge, network conditions and
  talk-back analysis. `./lab up --own-ha` uses your own Home Assistant instead.
- **video:** synthetic test streams with sound scenes, a talk-back receiver, a video and audio
  delay measurement.
- **video/advanced-camera-card:** build and compare card builds in the app: fullscreen,
  background and return, calls, loading, zoom, rated screenshots and screen recordings.
- **profilers:** call counts, CPU per function, memory and listeners, instruction counts, traces.
- **WebRTC video in the emulator**, and **GPU rendering (experimental)** with `./lab up --gpu`.
- **CI:** all checks on every pull request; image builds on changes.
