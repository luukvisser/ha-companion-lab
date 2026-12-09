#!/bin/bash
# app-login.sh <HA URL as the emulator sees it, e.g. http://localhost:8124>: walks the Companion
# app's onboarding (2026.11 on Android 17) with the lab's limited test user (setup/ha-test-user.sh):
# server address, local-network access, the login (filled over DevTools from the 600 password file,
# never typed through adb, never printed), the device name, and declines location and
# notifications. Run it on a freshly installed app (setup/get-companion-apk.sh), or on one that is
# already logged in to this URL (it then exits 0).
#
# Never dumps the screen (uiautomator) while the login form is on screen: Android reports the text
# of password fields too. The screens before and after the login are read by their texts only.
set -euo pipefail
. "$(dirname "$0")/../lib.sh"
URL=${1:?usage: app-login.sh <HA URL from the emulator, e.g. http://localhost:8124>}
[ -s "$TEST_USER_PASSWORD_FILE" ] || { echo "no test user password at $TEST_USER_PASSWORD_FILE: run setup/ha-test-user.sh create first" >&2; exit 1; }

# Texts of the screen, one per line (only for screens without a password field).
# emu.sh prints each text as a Python string literal: in single quotes, or in double quotes when
# the text has an apostrophe ("you're").
texts() { "$LAB_ROOT/tools/emu.sh" ui 2>/dev/null | python3 -c 'import sys,re; [print(m.group(2)) for l in sys.stdin for m in [re.search(r"^\S+ ([\x27\x22])(.*?)\1", l)] if m and m.group(2)]'; }
# Also answers an "isn't responding" dialog (an ANR) with Wait first: under host load System UI's
# covered the app's welcome screen until that run gave up.
has() {
  local t
  t=$(texts)
  if grep -q -i "isn.t responding" <<<"$t" && grep -q -i -x "Wait" <<<"$t"; then
    echo "an 'isn't responding' dialog (host load?): tapping Wait" >&2
    tap "Wait"; sleep 2; t=$(texts)
  fi
  grep -q -i -- "$1" <<<"$t"
}
tap() { "$LAB_ROOT/tools/emu.sh" tap "$1" >/dev/null; }
wait_for() { for _ in $(seq 1 "${2:-20}"); do has "$1" && return 0; sleep 2; done; return 1; }
# The app has a task (an activity), as the activity manager lists it: A=<uid>:<package>.
app_task() { [ "$("$ADB" shell dumpsys activity activities </dev/null 2>/dev/null | grep -cE "A=[0-9]+:$PKG( |\$)" || true)" -gt 0 ]; }
# Already logged in to $URL: the app's page is on that server, outside its login, and connected to
# it (hass.connected). `lab up` comes here when this lab's login mark is missing (or fresh_app
# failed), also for an app that is logged in.
logged_in() {
  local u=${URL%/} r
  forward_devtools >/dev/null 2>&1 || return 1
  # cdp.sh waits about 20 s for a page that is not there: ask DevTools' list first.
  case "$(curl -sf "http://127.0.0.1:$CDP_PORT/json" 2>/dev/null)" in *'"type": "page"'*) ;; *) return 1 ;; esac
  r=$(echo '(() => { const h = document.querySelector("home-assistant"); return h && h.hass && h.hass.connected ? location.href : ""; })()' |
    "$LAB_ROOT/tools/cdp.sh" 2>/dev/null) || return 1
  case "$r" in "\"$u/auth/"* | "\"$u/onboarding"*) return 1 ;; "\"$u/"*) return 0 ;; esac
  return 1
}

"$ADB" shell pm grant "$PKG" android.permission.ACCESS_LOCAL_NETWORK </dev/null 2>/dev/null || true
launch_app
# From the welcome screen, or from the address screen if an earlier run got that far; or already
# logged in.
screen=""
for _ in $(seq 1 30); do
  logged_in && { echo "the app is already logged in at $URL"; exit 0; }
  has "Connect to my Home\|What is your Home\|Enter address manually\|Welcome home\|name this device" && { screen=1; break; }
  sleep 2
  # The WebView's start crash (fresh_app in lib.sh) ends the app's screen; Android starts its
  # process again at once for a background job (measured), so look for its task, not its pid.
  app_task || { echo "the app's screen is gone (the WebView's start crash?): starting it again" >&2
    "$ADB" shell am force-stop "$PKG" </dev/null; launch_app; }
done
[ -n "$screen" ] || { echo "the app's welcome screen did not appear" >&2; exit 1; }
# The onboarding changes the app's state from here on, which a snapshot load would bring back. Not
# before: an app that is already logged in (exit 0 above) keeps a good snapshot.
snapshot_drop
at_login=""; past_login=""
has "name this device" && past_login=1           # an earlier run already logged in
has "Welcome home" && at_login=1                # an earlier run reached the (empty) login page
if [ -z "$at_login" ] && [ -z "$past_login" ]; then
if has "Connect to my Home"; then tap "Connect to my Home"; sleep 3; fi
has "Don.t allow" && tap "Don"           # a nearby-devices prompt: local-network access is granted above
wait_for "Enter address manually\|What is your Home" 20 || { echo "no address screen" >&2; exit 1; }
has "Enter address manually" && { tap "Enter address manually"; sleep 2; }
wait_for "What is your Home" 10 || { echo "no address field" >&2; exit 1; }
# Tap the address field (the screen's only edit field), type the address and read it back: a
# wrong address would fail later as a login that does not come. Up to three tries, each emptying
# what the field holds first.
field() { "$LAB_ROOT/tools/emu.sh" ui | awk '/^EditText/ {print; exit}'; }
field_text() { field | python3 -c 'import sys,re; m=re.search(r"^\S+ ([\x27\x22])(.*?)\1", sys.stdin.read()); print(m.group(2) if m else "")'; }
typed=""
for try in 1 2 3; do
  bounds=$(field | grep -o '\[[0-9,]*\]\[[0-9,]*\]')
  xy=$(python3 -c 'import re,sys; a=list(map(int,re.findall(r"\d+",sys.argv[1]))); print((a[0]+a[2])//2,(a[1]+a[3])//2)' "$bounds")
  # shellcheck disable=SC2086 # two numbers
  "$ADB" shell input tap $xy </dev/null
  typed=$(field_text)
  # shellcheck disable=SC2046 # one key code per character to delete
  [ -z "$typed" ] || "$ADB" shell input keyevent KEYCODE_MOVE_END $(printf 'KEYCODE_DEL %.0s' $(seq 0 "${#typed}")) </dev/null
  "$ADB" shell input text "$URL" </dev/null
  sleep 1
  typed=$(field_text)
  [ "$typed" = "$URL" ] && break
  echo "the address field reads '$typed', not $URL (try $try of 3)" >&2
done
[ "$typed" = "$URL" ] || { echo "could not type the address into the app" >&2; exit 1; }
tap "Connect"
fi

# The login page is a web page in the app's WebView: from here on, no UI dumps until it is gone.
if [ -z "$past_login" ]; then
for _ in $(seq 1 30); do
  pid=$("$ADB" shell pidof "$PKG" </dev/null 2>/dev/null | tr -d '\r') || true
  [ -n "$pid" ] && "$ADB" shell cat /proc/net/unix </dev/null 2>/dev/null | grep -q "webview_devtools_remote_$pid" && break
  sleep 2
done
forward_devtools
rc=0
docker run --rm --network host -u "$(id -u):$(id -g)" -e CDP_PORT -e TEST_USER \
  -v "$TEST_USER_PASSWORD_FILE:/secret:ro" -v "$LAB_ROOT/setup:/t:ro" \
  ha-companion-lab-py python -I -u /t/app_login_cdp.py || rc=$?
# The app takes the login over natively, so the page itself may not show that it went through;
# its next screen does. (On a failed login the DevTools step has cleared the password field, so
# reading the screen is safe from here.)
[ "$rc" = 2 ] && { echo "no login form appeared" >&2; exit 1; }
wait_for "name this device" 15 || { echo "the login did not go through (no device-name screen)" >&2; exit 1; }
fi

# After the login: keep the suggested device name (the emulator's model), then the remote-access
# note, the location question (no location), and the notifications sheet (no notifications),
# which only appears once the dashboard has loaded.
has "name this device" && tap "Save"
for _ in $(seq 1 12); do
  sleep 3
  if has "Got it"; then tap "Got it"
  elif has "Less secure"; then tap "Less secure"; sleep 1; tap "Next"
  elif has "Do not allow"; then tap "Do not allow"; break
  elif has "Don.t allow"; then tap "Don"
  fi
done
forward_devtools
echo "logged in as $TEST_USER at $URL"
