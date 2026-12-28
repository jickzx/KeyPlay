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

## Check playback

The menu's playback controls work independently of keyboard capture. To check the Spotifast connection without changing playback, run:

```sh
"./KeyPlay.app/Contents/MacOS/KeyPlay" --check-spotifast
```

For a keyboard check, pause a browser video, select Spotifast and press Play/Pause. Spotifast should change state while the video stays paused.
