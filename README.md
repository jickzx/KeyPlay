# KeyPlay

ended up realising after that htere's a literal github for this but whatever https://github.com/quentinlesceller/macmediakeyforwarder

KeyPlay is a Swift menu bar app that routes play/pause, next and previous to a selected music player on macOS.

## Build and run

On macOS 14 or later with Xcode Command Line Tools installed, run these commands in the repository folder.

```sh
./build.sh
open "KeyPlay.app"
```

The script builds for your Mac and signs the app locally. Open the music-note menu to choose a player. To capture keyboard controls, choose **Enable KeyPlay** and grant KeyPlay access in **System Settings → Privacy & Security → Accessibility**. Quit other apps that intercept playback keys.

- **Spotifast** is the default. Install it in `/Applications` and launch it before using KeyPlay.
- **Spotify and Apple Music** use AppleScript and may request Automation permission.
- **YouTube Music** uses the first matching tab in Google Chrome. Start a track and enable **View → Developer → Allow JavaScript from Apple Events** in Chrome. This setting also allows other authorized apps to run JavaScript in browser tabs.

## Updates

The first Sparkle-enabled build needs a manual install. On first launch, KeyPlay asks whether to check for updates. Select **Automatically download and install updates** to opt in to installation as well. You can also choose **Check for Updates…** in the menu. Sparkle normally checks once a day while KeyPlay is running.

## Publishing an update

KeyPlay reads [the latest stable release's appcast](https://github.com/jickzx/KeyPlay/releases/latest/download/appcast.xml). Publish both assets together. The feed links to the ZIP for that exact tag. A release without the feed interrupts checks until the next release includes it.

On the release Mac, use the same Developer ID Application certificate and the Sparkle signing key in the login Keychain under account `com.github.jickzx.KeyPlay`. Keep the private key backed up securely. Only the public key belongs in the source. Set `KEYPLAY_SIGN_IDENTITY` to the certificate name and `KEYPLAY_NOTARY_PROFILE` to a configured `notarytool` Keychain profile.

Use a new version and a strictly increasing build number. For example, after version 1.0 (build 1), prepare version 1.1.0 (build 2).

```sh
./prepare-release.sh 1.1.0 2
```

The script builds a universal app, signs and notarizes it, and verifies the signed archive and feed. Create a draft GitHub release tagged `v1.1.0`, attach **both** `.build/releases/v1.1.0/KeyPlay.zip` and `.build/releases/v1.1.0/appcast.xml`, then publish it as the latest stable release. For the next release, change the version, build number and tag together. Local builds use ad hoc signing by default and may need fresh Accessibility approval after rebuilding.

## App volume

Hold **Command (⌘)** while pressing **Volume Up**, **Mute**, or **Volume Down** to control the selected player. Volume changes in 5-point steps. Holding a volume button repeats the adjustment. Mute toggles once per press. Without Command, all three buttons pass through to macOS.

Spotify restores the level saved on mute, or 50% if the app was already at zero and KeyPlay has no saved level. Apple Music and Spotifast use their built-in mute controls. YouTube Music changes the video in the matching Chrome tab and updates the volume slider when present.

## Tests

Run `swift test` to check key routing, repeat handling, and player commands without changing playback or speaker volume. The end-to-end test sends synthetic events through the router and runs a recording subprocess. It does not require Accessibility access.

For a live check, start a track in Spotifast with its volume between 1% and 95%. This test temporarily changes Spotifast volume, restores its starting level, and compares speaker output before and after.

```sh
KEYPLAY_LIVE_VOLUME_TESTS=1 swift test --filter LiveVolumeTests
```

To verify macOS delivers the shortcut, launch the built app, grant Accessibility access for this build, and select a player. Try all three buttons with Command and confirm only the player changes. Repeat without Command and check the speaker controls.

## Check playback

The menu's playback controls work independently of keyboard capture. To check the Spotifast connection without changing playback, run:

```sh
"./KeyPlay.app/Contents/MacOS/KeyPlay" --check-spotifast
```

For a keyboard check, pause a browser video, select Spotifast and press Play/Pause. Spotifast should change state while the video stays paused.
