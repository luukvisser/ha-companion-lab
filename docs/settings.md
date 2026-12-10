# Settings

Every setting the lab reads, in one place. Set them in `lab.env` (copy `lab.env.example`; it is read
first) or in the environment of a command (`VAR=value lab ...`). What neither sets comes from
`defaults.env`, which you do not edit. Nothing here is secret: tokens and passwords live in their own
files (mode 600), named by the `*_FILE` settings, and no script prints them.

**Where they apply.** *lab.env* settings are read by every script through `lib.sh`. *Container*
settings are read when the emulator container starts (`docker/compose.yml`): set them on the
`lab up` / `docker compose up` command. *Run* settings are read by one measurement, on its command.

**A second lab (`LAB_INSTANCE`).** `LAB_INSTANCE=<name> ./lab ...` (lower-case letters, digits and
`-`, not `stack`; set in the environment only, never in a settings file) runs a lab with its own
emulator container, AVD (`ha-companion-lab-<name>`, with the app's login) and data volume, its own
settings file `lab.<name>.env` (never `lab.env`, also inside the container), and its own results
under `~/ha-companion-lab-data/instances/<name>/out`. The SDK volume, `LAB_STATE_DIR` and the lab's
Home Assistant are shared; `lab up` sets that Home Assistant up from the settings of the lab that
starts it (Compose warns that the SDK volume "was created for project ha-companion-lab": expected,
it is used as is). Use it to test something without touching your usual lab's emulator and app, for
example when your `lab.env` points at your own Home Assistant and its app is logged in there. One
emulator runs at a time (they share adb's port, the emulator's port and `CDP_PORT`): `lab up`
refuses while another lab's emulator runs. The `docker compose -f docker/compose.yml ...` commands
in docker/README.md need `-p ha-companion-lab-<name>` for an instance. Remove an instance with
`LAB_INSTANCE=<name> ./lab down`, then `docker rm ha-companion-lab-<name>-emulator-1` and `docker
volume rm ha-companion-lab-<name>_avd ha-companion-lab-<name>_data`, and its folder under
`instances/` (not `docker compose down -v`, which would also remove the shared SDK volume).

## Core: emulator, app, DevTools

| Setting | Default | Read by | What |
|---|---|---|---|
| `SDK_DIR` | `~/android-sdk` | setup/ | where the SDK pieces are installed (host route) |
| `API_LEVEL` | `37` | setup/ | the system image's Android API level (37 = Android 17) |
| `SDK_ABI` | the host's (x86_64 / arm64-v8a) | setup/ | the image's ABI |
| `AVD_NAME` | `ha-companion-lab` (an instance: `ha-companion-lab-<name>`) | setup/, lib.sh | the AVD; only an emulator running it is ever driven |
| `AVD_WIDTH`, `AVD_HEIGHT`, `AVD_DENSITY` | `1080`, `2400`, `420` | setup/create-avd.sh | the phone's screen |
| `EMULATOR_PORT` | `5554` | setup/start-emulator.sh | the emulator's console port (its serial is `emulator-<port>`) |
| `BOOT_TIMEOUT_STEPS` | `90` (× 4 s) | setup/start-emulator.sh | how long to wait for the boot |
| `ANDROID_SERIAL` | the lab's running emulator | lib.sh, Playwright | the device every adb call drives |
| `ADB_SERVER_PORT` | `5037` | lib.sh | the adb server |
| `COMPANION_VERSION` | `2026.11.1` | setup/get-companion-apk.sh | the Companion app release |
| `PKG` | `io.homeassistant.companion.android.minimal` | everything | the app's package (a debug build: `...minimal.debug`, docs/app-builds.md) |
| `WEBVIEW_VERSION` | `158.0.8127.92` | lab (`up`) | the WebView `lab up` installs over the image's 145 when the emulator reports another; empty: keep the image's ([WebView](webview.md)) |
| `WEBVIEW_APK` | `~/ha-companion-lab-data/webview/webview-$WEBVIEW_VERSION-x86_64.apk` | lab (`up`) | where that APK is; you download it (not the lab) |
| `APP_ACTIVITY` | `io.homeassistant.companion.android.launch.LaunchActivity` | lib.sh, Playwright | the activity the lab starts the app with |
| `HA_URL` | `http://127.0.0.1:$LAB_HA_PORT` (the lab's Home Assistant) | setup/, video/ha-setup.sh | Home Assistant as seen from this machine |
| `HA_URL_EMULATOR` | `http://localhost:$LAB_HA_PORT` (through adb reverse) | setup/app-login.sh | Home Assistant as seen from the emulator |
| `HA_TOKEN_FILE` | `$LAB_HA_DATA/token` | setup/, video/ha-setup.sh | file with an admin token (secret file) |
| `TEST_USER`, `TEST_USER_NAME` | `companion-lab`, `Companion lab` | setup/ha-test-user.sh | the limited user the app logs in with |
| `TEST_USER_PASSWORD_FILE` | `$LAB_HA_DATA/test-user-password` | setup/ | its password (secret file) |
| `CDP_PORT` | `9333` | lib.sh, tools/cdp | the app WebView's DevTools on this machine |
| `OUT_DIR` | `~/ha-companion-lab-data/out` (an instance: `.../instances/<name>/out`) | everything | results: `<name>.json` with `<name>.meta.json` (which records the instance) |
| `LAB_STATE_DIR` | `~/ha-companion-lab-data/state` (shared by every instance) | lab, lib.sh, tools/mcp-ha.sh | what the lab last set (card build, test stream); ha-mcp's install (`mcp-ha/`, an absolute path) |
| `PW_IMAGE` | Playwright 1.62.0 (by digest) | tools/pwa.sh | the Playwright container |
| `PW_NODE_MODULES` | `~/ha-companion-lab-data/playwright/node_modules` | tools/pwa.sh | its `playwright-core` (`lab playwright-install`) |

## Container settings (the emulator container)

| Setting | Default | What |
|---|---|---|
| `EMULATOR_HW_DECODER` | `off` | `off`: the guest's software video decoders, which WebRTC video needs; `on`: the emulator's own |
| `EMULATOR_AUDIO` | `silent` | `silent` (a sound card without host sound: pages play the test stream's audio, nothing is heard), `none` (no sound card, `-no-audio`) |
| `EMULATOR_SNAPSHOT` | `off` | `on`: start from the lab's snapshot instead of a cold boot, when it was saved under the same emulator, system image, AVD and GPU, feature, decoder and audio settings; `lab up` saves one once the guest has settled (20 s under 10 % busy, waiting up to 300 s), and refuses a save under 8 GB free (a snapshot takes about 3.6 GB). A snapshot is a reset point: what changes after it (an app build, a setting inside Android) is gone at the next start, so installing the app or logging it in drops it. `lab snapshot save\|drop\|status` by hand. A `lab up` took 51-66 s instead of 148-247 s from a cold boot (2-core AVD, 3 runs each, 01-12-2026) |
| `EMULATOR_GPU` | `swiftshader_indirect` | the `-gpu` mode; `lab up --gpu` sets `host` with `docker/compose.gpu.yml` (docs/gpu.md) |
| `EMULATOR_VGL` | `0` | `1` (set by `docker/compose.gpu.yml`): run the emulator under VirtualGL with `vglfix.so` |
| `EMULATOR_FEATURES` | none | extra `-feature` flags, space-separated (e.g. `-Vulkan`) |
| `RENDER_GID` | none | the render node's group, for `docker/compose.gpu.yml` |
| `APP_PIP` | `on` (Android's default) | `on` or `off`: picture-in-picture for the app; applied at the emulator's start and whenever a script starts the app fresh, so `APP_PIP=off lab card ...` measures with it off (as on a real Pixel); `lab pip on\|off` switches it now; in a script `app_pip on\|off` (lib.sh) |
| `LAB_REVERSE_PORTS` | `8124` | host ports the app reaches as `localhost` (adb reverse, set at every start) |
| `LAB_MIC` | `0` | `1`: the emulator's microphone hears the lab's test tone (windowed build) |
| `VIEWER`, `VIEWER_PORT` | `0`, `6080` | `1`: the browser viewer (noVNC) on 127.0.0.1 |

## Video layer

| Setting | Default | Read by | What |
|---|---|---|---|
| `TEST_PATH` | `/test-dashboard/test` | measurements | the page under test |
| `OTHER_PATH` | `/profile/general` | measurements | a page to leave it for |
| `OVERLAY_CAMERA` | `camera.test_pattern` | hand-placed cards | the camera of an overlay card |
| `TESTSTREAM_PORT`, `TESTSTREAM_BIND` | `18554`, `127.0.0.1` | video/teststream | the stand-alone test stream |
| `LAB_GO2RTC_IMAGE`, `LAB_MEDIAMTX_IMAGE` | pinned by digest | all layers | the go2rtc and MediaMTX images |
| `TALK_STATUS_DIR`, `LAB_AUDIO_DATA` | under `~/ha-companion-lab-data` | video/audio | talk-back recordings and tones |

## Home Assistant restart (`lab ha-restart`)

Run settings of [`lab ha-restart`](ha-restart.md), in seconds.

| Setting | Default | What |
|---|---|---|
| `RESTART_SETTLE` | `30` | after the app's fresh start, before the state |
| `RESTART_AWAY` | `60` | in the state (`bg`, `idle`) before Home Assistant stops |
| `RESTART_DOWN` | `5` | from the container's exit to its start |
| `RESTART_WATCH` | `60` | after `RUNNING`, with the app still in its state |
| `RESTART_RETURN` | `30` | after the app's return to the front (not in `fg`) |

## Card layer

| Setting | Default | Read by | What |
|---|---|---|---|
| `BUILDS_DIR` | `~/ha-companion-lab-data/builds` | card measurements | one folder per card build (its `dist/`) |
| `CARD_PREFIX` | `/local/community/advanced-camera-card/` | card measurements | where Home Assistant serves the card |
| `CARD_CROP` | `1000:500:40:250` | bg-shots.sh, bg-video.sh | the card's area on screen (ffmpeg crop) |
| `BLIP_FRAMES` | off | run: `lab card blip` | `1`: count presented frames (only useful with `--gpu`) |
| `HOME_DELAYS` | `0.05,0.2,0.4` | run: `lab card blip-interrupt` | seconds from scheduling Home to pressing it, per round |
| `PINCH` | off | run: bg-video.sh | `1`: zoom the live view with a pinch before each round |
| `LEAVE` | `home` | run: bg-rounds.sh, bg-shots.sh, bg-video.sh | how the app is left and resumed: `home`, `switcher` (app switcher) or `off` (screen off and on); in fullscreen only `switcher` and `off` hide the page |
| `BG_SECONDS` | `5` | run: `lab card mute-cycles ... bg\|switcher\|off` | how long the app is away |
| `FRAMES` | off | run: loading-overlap.js | `1`: also print the raw per-frame log |

## The lab's Home Assistant (stack/)

To use your own Home Assistant instead, set `HA_URL`, `HA_URL_EMULATOR`, `HA_TOKEN_FILE` and
`TEST_USER_PASSWORD_FILE` in `lab.env` and start with `./lab up --own-ha`.

| Setting | Default | What |
|---|---|---|
| `LAB_HA_DATA` | `~/ha-companion-lab-data/stack` | its data folder (HA config, token, test user's password; mode 700) |
| `LAB_HA_PORT`, `LAB_WEBRTC_PORT` | `8124`, `8557` | its ports on 127.0.0.1 |
| `LAB_AVENT` | `auto` | the Philips Avent add-on: `on`, `off`, or `auto` (on when an aventproxy checkout is at `AVENT_INTEGRATION_SRC`) |
| `AVENT_INTEGRATION_SRC`, `AVENT_INTEGRATION_REF` | `~/aventproxy`, `origin/main` | where the integration is copied from (`WORKTREE`: the files as they are) |
| `AVENT_LAB_SIM_SOURCE`, `AVENT_LAB_CAMERA_NAME` | the test stream's `baby` path, `Lab baby monitor` | the simulated camera |
| `LAB_AVENT_LAN` | `off` | fake baby monitors on the Tuya LAN protocol for the integration's LAN client (`on` needs the Avent add-on; [stack/README.md](../stack/README.md#fake-lan-monitors-optional)) |
| `AVENT_LAB_LAN_34_VERSION`, `AVENT_LAB_LAN_33_VERSION`, `AVENT_LAB_LAN_DISCOVERY` | `3.4`, `3.3`, `on` | the two fake monitors' protocols at start, and their discovery broadcasts |
| `AVENT_LAB_LAN_33_QUERY` | `unvalid` | how the 3.3 monitor answers a status query: `unvalid` (the text an SCD923 sends), `state` or `silent` |
| `LAB_DEFAULT_BUILD`, `LAB_DEFAULT_STREAM` | `main`, the test stream's `pattern_pcma` (with audio) | the test camera's stream at `lab up`, and what `lab reset-state` restores |
| `LAB_PIN_HA_URL`, `LAB_PIN_HA_TOKEN_FILE`, `LAB_PIN_TEST_USER_PASSWORD_FILE` | none | set by the lab itself (all three or none): every write to Home Assistant goes to the pinned one; `lab.env` cannot set or change them (lib.sh) |
