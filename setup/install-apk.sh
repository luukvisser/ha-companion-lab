#!/bin/bash
# install-apk.sh <apk>: installs a build of the Companion app, for example a debug build from a
# checkout (docs/app-builds.md), as $PKG on the lab's emulator, and lets `lab up` log it in when its
# login is gone. A debug build is io.homeassistant.companion.android.minimal.debug: set PKG to it
# (in the environment or the settings file) before running this; an APK of another package is
# refused before anything is installed or uninstalled. A build signed with another key than the
# installed one (every debug build of another tree) cannot be installed over it: the installed app
# is uninstalled first, and its login goes with it. The package check and the install read one
# private copy of the file, so a file that is replaced meanwhile cannot slip past the check.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
APK=${1:?"usage: install-apk.sh <apk>  (with PKG set to the package of the APK)"}
[ -f "$APK" ] || { echo "no file $APK" >&2; exit 1; }
[ -n "${ANDROID_SERIAL:-}" ] || { echo "no lab emulator runs (./lab up first)" >&2; exit 1; }
# The copy, in a folder only this user can read, on disk (/tmp may be RAM).
mkdir -p "$LAB_STATE_DIR"
tmp=$(mktemp -d "$LAB_STATE_DIR/app.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cp -- "$APK" "$tmp/app.apk"
pkg=$(python3 -I "$LAB_ROOT/setup/apk_package.py" "$tmp/app.apk" 2>/dev/null) || { echo "cannot read the package of $APK" >&2; exit 1; }
[ "$pkg" = "$PKG" ] || { echo "$APK is $pkg, but PKG is $PKG: set PKG to $pkg first; nothing installed" >&2; exit 1; }

# A login survives an install over the same app (same key, data kept); not an uninstall, and a new app has none.
login_gone=""
case "$("$ADB" shell pm path "$PKG" </dev/null 2>/dev/null || true)" in package:*) ;; *) login_gone=1 ;; esac
out=$("$ADB" install -r "$tmp/app.apk" </dev/null 2>&1) || true
if [[ "$out" == *INSTALL_FAILED_UPDATE_INCOMPATIBLE* ]]; then
  echo "signed with another key than the installed $PKG: uninstalling it first (its login goes)"
  "$ADB" uninstall "$PKG" </dev/null >/dev/null
  login_gone=1
  out=$("$ADB" install "$tmp/app.apk" </dev/null 2>&1) || true
fi
if [ -n "$login_gone" ]; then
  # This lab's login records no longer hold, also when the install below failed (the app is gone
  # then): the next `lab up` logs the app in. (Only this lab's: the default lab's marks are
  # app-login-<12 hex>, an instance's app-login-<name>-<12 hex>.)
  for f in "$LAB_STATE_DIR"/app-login-*; do
    [[ "$(basename "$f")" =~ ^app-login-${LAB_INSTANCE:+$LAB_INSTANCE-}[0-9a-f]{12}$ ]] && rm -f "$f"
  done
fi
# adb install ends with "Success"; anything else (a downgrade, storage, a damaged APK) failed.
[ "${out##*$'\n'}" = Success ] || { printf 'installing %s failed:\n%s\n' "$APK" "$out" >&2; exit 1; }
# Android 17 asks for "nearby devices" (the local-network permission) on first use; denied, the app
# times out on a LAN address. As setup/get-companion-apk.sh does.
"$ADB" shell pm grant "$PKG" android.permission.ACCESS_LOCAL_NETWORK </dev/null 2>/dev/null || true
if [ -n "$login_gone" ]; then
  echo "installed $PKG; run ./lab up to log it in as the test user"
else
  echo "installed $PKG over the installed one (its login kept)"
fi
