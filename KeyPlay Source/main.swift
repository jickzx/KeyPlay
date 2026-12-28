import AppKit

if CommandLine.arguments.dropFirst().first == "--check-spotifast" {
    let result = Player.run((Player.executable, ["now-playing", "--raw"]))
    if case .failure(let error) = result { print(error.message); exit(1) }
    print("Spotifast responded")
} else if CommandLine.arguments.dropFirst().first == "--show-commands" {
    for player in Player.allCases {
        for action in Playback.allCases {
            let command = player.command(action)
            print(player.rawValue, action.title, command.0, command.1)
        }
        for action in [Action.volume(5), .mute, .volume(-5)] {
            let command = player.command(action)
            print(player.rawValue, action, command.0, command.1)
        }
    }
} else {
    let app = NSApplication.shared
    let delegate = KeyPlay()
    app.delegate = delegate
    app.run()
}
