# A build of the app from a checkout

The lab installs the Companion app's release APK (`setup/get-companion-apk.sh`). To test a change
to the app itself, such as a pull request, build a debug APK from a checkout of
[home-assistant/android](https://github.com/home-assistant/android) and install that instead.
Everything below was done on 30-11-2026 with the app's main branch (2026.11.3) and a pull request
branch, on the Docker route with the Android 17 emulator and WebView 145.

## Building

- **More of the SDK.** The app needs more than the lab installs. We installed
  `platforms;android-37.2`, `build-tools;37.0.0`, `ndk;29.0.14206865` and `cmake;4.1.2` into a
  separate SDK folder, and they were enough. We fetched their zips from Google's repository the way
  `setup/install-sdk.sh` fetches the emulator (SHA-1 checked), each with its `package.xml`, which
  Gradle needs to recognise the package; Google's `sdkmanager` should do the same (not tried). They
  are under Google's Android SDK licence: the person running the lab reads and accepts it
  themselves, as for the emulator; an agent asks and never answers a licence prompt.
- **Gradle in a container.** With the checkout in `$W/android`, the SDK in `$W/sdk` and
  `build-tools-37.init.gradle` (below) in `$W`:

  ```bash
  W=/absolute/path/to/work   # -v "$W:$W" needs an absolute path
  nice -n 19 docker run --rm --cpus 2 --memory 6g --user "$(id -u):$(id -g)" \
    -e HOME="$W/home" -e GRADLE_USER_HOME="$W/gradle-home" -e ANDROID_HOME="$W/sdk" \
    -v "$W:$W" -w "$W/android" eclipse-temurin:25-jdk \
    ./gradlew --console=plain -I "$W/build-tools-37.init.gradle" --configure-on-demand \
    :app:assembleMinimalDebug
  ```

  The APK lands in `app/build/outputs/apk/minimal/debug/app-minimal-debug.apk`. The first build of
  a tree took 22-28 minutes, later ones about 13; the `:common` unit tests with ktlint and Detekt
  4-11 minutes. `eclipse-temurin:25-jdk` is a moving tag; pin a digest if results must repeat.
- **Build-tools version.** The Android Gradle plugin asks for build-tools 36.0.0 by default. With
  only 37.0.0 installed, the init script points every Android module at it:

  ```groovy
  gradle.beforeProject { p ->
      ['com.android.library', 'com.android.application', 'com.android.test'].each { id ->
          p.plugins.withId(id) { p.extensions.getByName('android').buildToolsVersion = '37.0.0' }
      }
  }
  ```

- **An older branch may want another platform.** One pull request branch based on an older main
  failed with `Failed to find target with hash string 'android-37.0'`. Merging the current main
  into a local copy of the branch fixed it.

## Installing and running

Start the lab as usual first (`./lab up`, with the release app), then set `PKG` to the debug build's
package (in the environment or the settings file; a second lab, `LAB_INSTANCE`, keeps your usual
lab's app as it is) and install it:

```bash
export PKG=io.homeassistant.companion.android.minimal.debug
./lab app install "$W/android/app/build/outputs/apk/minimal/debug/app-minimal-debug.apk"
./lab up      # logs the debug build in as the test user
```

- **Package name.** A debug build is `io.homeassistant.companion.android.minimal.debug` (the release
  is `io.homeassistant.companion.android.minimal`). `lab app install` reads the package from the
  APK and refuses it, before installing or uninstalling anything, when it is not `PKG`.
- **LeakCanary's launcher.** A debug build has a second launcher activity, LeakCanary's, and
  `monkey` on the launcher category opened LeakCanary instead of the app. The lab starts the app's
  own launcher activity instead (`APP_ACTIVITY`, `LaunchActivity` in both builds; `launch_app` and
  `return_cmd` in `lib.sh`) with the flags a launcher sends. A bare `am start -n` without the action
  and category said the activity does not exist.
- **Logging in.** `setup/app-login.sh` fills the password over DevTools from the 600 file, never
  through `adb input`, and never prints it. For a debug build we ran a copy whose `launch_app` was
  an `am start` of `LaunchActivity` with the action and category (without the launcher's flags);
  `launch_app` now starts that activity itself.
- **A new signing key per build.** Each build signed with its own debug key (the signing
  certificates differed), so a build of another tree cannot be installed over the previous one:
  `lab app install` uninstalls it first (its login goes) and the next `lab up` logs in again. An
  install over the same build's key keeps the app's data and login.
- **Version.** The version name comes from `git describe` (main at a tag: `2026.11.3-minimal`; one
  commit later: `2026.11.4-SNAPSHOT-minimal`), and the version code is 1.
- **Debug is not release.** No R8, and LeakCanary runs. Compare debug builds with each other, not
  with the release app.

Not tried: `lab app install` with a debug build (it was run with the release APK), the full
(Play) flavor, release builds of the app, Wear OS and Automotive at runtime, app versions other
than 2026.11, and the host route.
