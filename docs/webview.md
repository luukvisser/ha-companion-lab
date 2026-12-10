# The WebView version

The Android 17 system image brings Android System WebView 145 (`com.google.android.webview`,
145.0.7632.218 in `x86_64-37.0_r08`), the only WebView provider in it. A phone usually runs a newer
one from the Play Store, which the emulator's image has no access to. **The lab runs WebView
158.0.8127.92 by default** (`WEBVIEW_VERSION`): `lab up` installs it as an update over the image's
own when the emulator reports another version, from the APK at `WEBVIEW_APK`
(`~/ha-companion-lab-data/webview/webview-158.0.8127.92-x86_64.apk`). The lab does not download it
(below): without the file, `lab up` prints a note and goes on with the image's 145; results record
the version that ran (`meta.json`, `webview`). `WEBVIEW_VERSION=` (empty) in `lab.env` keeps the
image's. To install a pinned version by hand:

```bash
./lab webview install ~/Downloads/<the APK>     # or: setup/install-webview.sh <apk>
```

Only `lab up` (the Docker route) installs the default; on the host route run the command above.

## Where to get it

The lab does not download it, and it is not in this repository: the files are Google's, under
Google's terms. Download it yourself from APKMirror ("Android System WebView", by Google LLC).
APKMirror is a third-party mirror, not Google: what the lab relies on is the file's pinned SHA-256
and the certificate check below, not the site.

- **The version** in the table below (the lab knows only those files; another version needs a new
  pin first, see below).
- **The variant `x86 + x86_64`**, not arm: this is for x86_64 hosts only (on an arm64 host the
  system image is arm64-v8a, which this variant is not built for; not tried there).
- **The APK, not a bundle** (`.apkm`, `.xapk`): `adb install` takes a single APK.

| Version | SHA-256 of the APK |
|---|---|
| 158.0.8127.92 | `sha256:97eb2e94080b368cab29345946b87c357daa7e4ff184eb71d7d571cf8a8788f1` |

## What the script checks

Before anything is installed, `setup/install-webview.sh` refuses an APK whose SHA-256 is not in its
table, whose package is not `com.google.android.webview` (`setup/apk_package.py`), or whose signer
certificate (`setup/apk_signer.py`: the certificate listed in the APK's v3 signature block, or v2
when there is no v3; an APK with a v3.1 block is refused) is not Google's WebView certificate,
SHA-256 `6faf3c4140407473400934d117815a21af1cfefc5c0bee61c858bc3d72ba6fe5`, the one the image's
preinstalled WebView carries. `apk_signer.py` reads the certificate, it does not verify the
signature; Android verifies it at the install. It read the same certificate as `apksigner verify
--print-certs` (build-tools 37.0.0) for WebView 158, the image's WebView 145 and its stub (v3
signatures) and the Companion app 2026.11.2 (v2) (08-12-2026).

Then it installs with `adb install -r`, drops the snapshot (a snapshot load would bring the old
WebView back), and waits until `dumpsys webviewupdate` names the new version as the current
provider. The app loads it at its next start. Results record the version in their `meta.json`
(`webview`).

To add a version: put its SHA-256 in the script's `PINNED` table after checking the file with
`apksigner verify --print-certs` (the signer certificate above), and add its row to the table above.

## Back to the image's WebView

- **On the same AVD:** remove the update with the lab's own adb and the lab's serial, so a phone
  attached next to it is never touched, then drop the snapshot (a snapshot load would bring the
  installed WebView back). On the Docker route:

  ```bash
  ~/android-sdk/platform-tools/adb -s emulator-5554 shell pm uninstall-system-updates com.google.android.webview
  ./lab snapshot drop
  ```

  `pm` prints "Success" but exits 1, with or without an update to remove (Android 17,
  08-12-2026: 158 back to 145, and 145 alone); check the result with
  `adb -s emulator-5554 shell dumpsys webviewupdate`, which names the current provider.
  (`SDK_DIR` and `EMULATOR_PORT` from [settings](settings.md), when you changed them.) On the host
  route the emulator takes the first free port, so with another emulator running the lab's may be
  `emulator-5556` or higher: find the serial whose `adb -s <serial> emu avd name` prints the lab's
  `AVD_NAME` in `adb devices`, and drop the snapshot with `setup/snapshot.sh drop` instead of
  `./lab snapshot drop` (which runs in the Docker route's container).
- **A new AVD or a new avd volume** (a new `LAB_INSTANCE`, `docker volume rm ...`) starts with the
  image's WebView 145 again: install the APK again there.

## Measured

08-12-2026, one AVD (Android 17, `x86_64-37.0_r08`), the lab's Home Assistant 2026.12.1, the release
app 2026.11.1 (minimal). A cold start: `am force-stop`, then the app's launcher activity, 90 s
for a page connected to Home Assistant. A crash: SIGSEGV in `libwebviewchromium.so` in the app's
process (logcat, and Android's `dumpsys dropbox data_app_native_crash`).

| WebView | Software rendering: crashes in 4 cold starts | `lab up --gpu`: crashes in 4 cold starts |
|---|---|---|
| 145.0.7632.218 | 0 (the `lab up` before it: its first launch crashed) | 4; the app's own restart after each crash did not connect within the 90 s |
| 158.0.8127.92 | 1 (and the first launch of the next `fresh_app`) | 1; the `lab up --gpu` connected at its first launch |

Every crash had the same form: `SEGV_MAPERR`, fault address 0x18, in the app's main thread (145:
`pc 0x3a44852`; 158: `pc 0x7b7d80c`). So 158 does not fix this crash; with `--gpu` it crashed less
often here, but four starts per row are few. The page's user agent on 158: `Chrome/158.0.0.0`
(Chrome's reduced user agent: no minor version). The host was not idle (load average 3-12 over the
runs); nothing here is a timing.
