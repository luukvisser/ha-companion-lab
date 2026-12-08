#!/bin/bash
# install-webview.sh <apk>: installs an Android System WebView APK that you downloaded yourself
# (docs/webview.md) on the lab's running emulator, as an update over the image's own WebView.
# Refuses, before anything is installed, an APK whose SHA-256 is not in the table below, whose
# package is not com.google.android.webview, or whose signer certificate is not Google's WebView
# certificate. The checks and the install all read one private copy of the file, so a file that is
# replaced meanwhile, or one named `-`, cannot slip past them. Drops the snapshot (a snapshot load
# would bring the old WebView back) and prints the version the emulator reports afterwards.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
APK=${1:?"usage: install-webview.sh <apk>  (docs/webview.md)"}
[ -f "$APK" ] || { echo "no file $APK" >&2; exit 1; }
[ -n "${ANDROID_SERIAL:-}" ] || { echo "no lab emulator runs (./lab up first)" >&2; exit 1; }
WV=com.google.android.webview
# The copy, in a folder only this user can read, on disk (the APK is about 350 MB; /tmp may be RAM).
mkdir -p "$LAB_STATE_DIR"
tmp=$(mktemp -d "$LAB_STATE_DIR/webview.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cp -- "$APK" "$tmp/webview.apk"
# SHA-256 of the signer certificate of Google's WebView: the WebView preinstalled in the Android 17
# system image carries the same one.
WV_CERT_SHA256=6faf3c4140407473400934d117815a21af1cfefc5c0bee61c858bc3d72ba6fe5
# The APKs the lab knows: version, SHA-256 of the file (APKMirror's "x86 + x86_64" APK variant).
PINNED="
158.0.8127.92 sha256:97eb2e94080b368cab29345946b87c357daa7e4ff184eb71d7d571cf8a8788f1
"

sha=$(sha256_of "$tmp/webview.apk")
version=$(awk -v s="sha256:$sha" '$2 == s {print $1}' <<<"$PINNED")
[ -n "$version" ] || { echo "refusing: SHA-256 $sha of $APK is not a pinned WebView (docs/webview.md); nothing installed" >&2; exit 1; }
pkg=$(python3 -I "$LAB_ROOT/setup/apk_package.py" "$tmp/webview.apk" 2>/dev/null) || pkg="?"
[ "$pkg" = "$WV" ] || { echo "refusing: $APK is $pkg, not $WV; nothing installed" >&2; exit 1; }
cert=$(python3 -I "$LAB_ROOT/setup/apk_signer.py" "$tmp/webview.apk" 2>/dev/null) || cert="?"
[ "$cert" = "$WV_CERT_SHA256" ] || { echo "refusing: $APK is signed by certificate $cert, not Google's WebView certificate; nothing installed" >&2; exit 1; }
echo "WebView $version: SHA-256 pinned, package $WV, Google's WebView certificate"

out=$("$ADB" install -r "$tmp/webview.apk" </dev/null 2>&1) || true
[ "${out##*$'\n'}" = Success ] || { printf 'installing %s failed:\n%s\n' "$APK" "$out" >&2; exit 1; }
snapshot_drop  # a snapshot load would bring the previous WebView back
got=$("$ADB" shell dumpsys package "$WV" </dev/null | awk -F= '/versionName/ {print $2; exit}' | tr -d '\r' || true)
[ "$got" = "$version" ] || { echo "the emulator reports $WV ${got:-(no versionName)}, not $version" >&2; exit 1; }
# Android switches the provider a few seconds after the install (it prepares the new library
# first; 08-12-2026: still the old one right after "Success", the new one within 6 s).
for _ in $(seq 60); do
  provider=$("$ADB" shell dumpsys webviewupdate </dev/null | grep -m1 'Current WebView package' | tr -d '\r' | sed 's/^ *//' || true)
  [[ "$provider" != *", $version)" ]] || break
  sleep 1
done
echo "installed: $WV versionName $got; ${provider:-no current WebView provider reported}"
[[ "$provider" == *"($WV, $version)" ]] || { echo "the current WebView provider is not $version after 60 s" >&2; exit 1; }
# Android stopped the app with the old WebView (08-12-2026, both ways); it loads the new one when it starts.
echo "a running app was stopped by the switch; lab up or lab reset-state starts it on $version"
