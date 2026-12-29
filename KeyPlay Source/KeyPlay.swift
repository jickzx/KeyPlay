import AppKit
import ApplicationServices
import IOKit.hidsystem
import os
import Sparkle

enum Playback: String, CaseIterable {
    case toggle = "play-pause"
    case next
    case previous

    var title: String {
        switch self {
        case .toggle: return "Play / Pause"
        case .next: return "Next Track"
        case .previous: return "Previous Track"
        }
    }

    init?(key: Int32) {
        switch key {
        case NX_KEYTYPE_PLAY: self = .toggle
        case NX_KEYTYPE_NEXT, NX_KEYTYPE_FAST: self = .next
        case NX_KEYTYPE_PREVIOUS, NX_KEYTYPE_REWIND: self = .previous
        default: return nil
        }
    }
}

typealias PlayerCommand = (String, [String])

struct CommandFailure: Error {
    let message: String
}

enum Player: String, CaseIterable {
    case spotifast = "Spotifast"
    case spotify = "Spotify"
    case music = "Apple Music"
    case youtube = "YouTube Music (Chrome)"

    static let executable = "/Applications/Spotifast.app/Contents/MacOS/Spotifast"

    func command(_ action: Playback) -> PlayerCommand {
        if self == .spotifast {
            return (Self.executable, [action.rawValue])
        }
        if self == .youtube {
            let button: String
            switch action {
            case .toggle: button = "#play-pause-button"
            case .next: button = ".next-button"
            case .previous: button = ".previous-button"
            }
            let js = "(()=>{const b=document.querySelector('ytmusic-player-bar \(button)');if(!b)return 'missing';b.click();return 'ok'})()"
            return chromeCommand(js)
        }

        let app = self == .spotify ? "Spotify" : "Music"
        let verb = action == .toggle ? "playpause" : action.title.lowercased()
        let script = """
        if application "\(app)" is not running then error "Open \(app) first."
        tell application "\(app)" to \(verb)
        """
        return ("/usr/bin/osascript", ["-e", script])
    }

    func command(_ action: Action, restore: Int = 50) -> PlayerCommand {
        if case .playback(let playback) = action { return command(playback) }

        if self == .spotifast {
            if case .volume(let delta) = action {
                return (Self.executable, [delta > 0 ? "volume-up" : "volume-down", String(abs(delta))])
            }
            return (Self.executable, ["mute"])
        }

        if self == .youtube {
            let operation: String
            if case .volume(let delta) = action {
                operation = """
                const level = Math.min(100, Math.max(0, Math.round(video.volume * 100) + \(delta)));
                const slider = document.querySelector('ytmusic-player-bar #volume-slider');
                if (slider) {
                    slider.value = level;
                    slider.dispatchEvent(new Event('input', {bubbles:true}));
                    slider.dispatchEvent(new Event('change', {bubbles:true}));
                }
                video.volume = level / 100;
                video.muted = false;
                """
            } else {
                operation = """
                const button = document.querySelector('ytmusic-player-bar #volume-icon');
                const wasMuted = video.muted;
                const previousVolume = video.volume;
                if (button) button.click();
                if (video.muted === wasMuted && video.volume === previousVolume) {
                    video.muted = !wasMuted;
                }
                """
            }
            return chromeCommand("""
                (() => {
                    const video = document.querySelector('video');
                    if (!video) return 'missing';
                    \(operation)
                    return 'ok';
                })()
                """)
        }

        let app = self == .spotify ? "Spotify" : "Music"
        let operation: String
        if case .volume(let delta) = action {
            operation = """
            set targetLevel to (sound volume) + (\(delta))
            if targetLevel < 0 then set targetLevel to 0
            if targetLevel > 100 then set targetLevel to 100
            set sound volume to targetLevel
            \(self == .music ? "set mute to false" : "")
            """
        } else if self == .music {
            operation = "set mute to not mute"
        } else {
            operation = """
            set previousLevel to sound volume
            if previousLevel is 0 then
                set sound volume to \(restore)
            else
                set sound volume to 0
            end if
            return previousLevel
            """
        }
        let script = """
        if application "\(app)" is not running then error "Open \(app) first."
        tell application "\(app)"
        \(operation)
        end tell
        """
        return ("/usr/bin/osascript", ["-e", script])
    }

    private func chromeCommand(_ js: String) -> PlayerCommand {
        let script = """
        if application "Google Chrome" is not running then error "Open YouTube Music in Chrome."
        tell application "Google Chrome"
            repeat with w in windows
                repeat with t in tabs of w
                    if URL of t starts with "https://music.youtube.com/" then
                        set outcome to execute t javascript "\(js.replacingOccurrences(of: "\n", with: " "))"
                        if outcome is "ok" then return
                        error "Start a track in YouTube Music first."
                    end if
                end repeat
            end repeat
        end tell
        error "Open YouTube Music in Chrome."
        """
        return ("/usr/bin/osascript", ["-e", script])
    }

    static func run(_ command: PlayerCommand) -> Result<String, CommandFailure> {
        run(command, timeout: 3)
    }

    static func run(_ command: PlayerCommand, timeout: TimeInterval) -> Result<String, CommandFailure> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.0)
        process.arguments = command.1
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let finished = DispatchGroup()
        finished.enter()
        process.terminationHandler = { _ in finished.leave() }
        do {
            try process.run()
        } catch {
            return .failure(CommandFailure(message: error.localizedDescription))
        }

        // Keep draining the pipe even after the diagnostic buffer is full.
        let diagnostic = OSAllocatedUnfairLock(initialState: Data())
        finished.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { finished.leave() }
            let reader = output.fileHandleForReading
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                diagnostic.withLock { data in
                    data.append(contentsOf: chunk.prefix(4096 - data.count))
                }
            }
        }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            if process.isRunning { process.terminate() }
            return .failure(CommandFailure(message: "Player command timed out"))
        }
        let message = String(decoding: diagnostic.withLock { $0 }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus == 0 { return .success(message) }
        return .failure(CommandFailure(message: message.isEmpty ? "Player command failed" : message))
    }
}

final class KeyPlay: NSObject, NSApplicationDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let updater = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil
    )
    private let message = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let permission = NSMenuItem(title: "Enable KeyPlay…", action: #selector(enable), keyEquivalent: "")
    private var router = KeyRouter()
    private lazy var dispatcher = CommandDispatcher { [weak self] target, failure in
        DispatchQueue.main.async {
            guard let self, self.player == target, self.error != failure else { return }
            self.error = failure
            self.update()
        }
    }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var player = Player(rawValue: UserDefaults.standard.string(forKey: "player") ?? "") ?? .spotifast
    private var error: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        status.button?.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "KeyPlay")
        status.menu = menu
        menu.addItem(message)
        menu.addItem(.separator())
        for choice in Player.allCases {
            let item = menu.addItem(withTitle: choice.rawValue, action: #selector(selectPlayer(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
        }
        menu.addItem(.separator())
        for action in Playback.allCases {
            let item = menu.addItem(withTitle: action.title, action: #selector(control(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
        }
        menu.addItem(.separator())
        permission.target = self
        menu.addItem(permission)
        let check = menu.addItem(
            withTitle: "Check for Updates…",
            action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
            keyEquivalent: ""
        )
        check.target = updater
        menu.addItem(withTitle: "Quit KeyPlay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        update()
        refreshTap()
        updater.startUpdater()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refreshTap() }
    }

    @objc private func selectPlayer(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let choice = Player(rawValue: name) else { return }
        player = choice
        UserDefaults.standard.set(choice.rawValue, forKey: "player")
        error = nil
        update()
    }

    @objc private func control(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let action = Playback(rawValue: name) else { return }
        dispatcher.submit(.playback(action), player: player)
    }

    private func update() {
        for item in menu.items where item.action == #selector(selectPlayer(_:)) {
            item.state = item.title == player.rawValue ? .on : .off
        }
        let active = tap != nil
        message.title = error.map { String($0.prefix(95)) } ?? (active ? "KeyPlay active" : "KeyPlay inactive")
        permission.isHidden = active
        status.button?.toolTip = "\(message.title) · \(player.rawValue)"
    }

    @objc private func enable() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            refreshTap()
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func refreshTap() {
        if !AXIsProcessTrusted() {
            if let tap, let source {
                CFMachPortInvalidate(tap)
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
                self.tap = nil
                self.source = nil
                update()
            }
            return
        }
        guard tap == nil else { return }
        let callback: CGEventTapCallBack = { _, type, event, context in
            let handler = Unmanaged<KeyPlay>.fromOpaque(context!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = handler.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else if let key = NSEvent(cgEvent: event) {
                let player = handler.player
                let consumed = handler.router.handle(key) { action, repeated in
                    handler.dispatcher.submit(action, player: player, isRepeat: repeated)
                }
                if consumed { return nil }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: 1 << 14, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            error = "KeyPlay could not capture playback shortcuts"
            update()
            return
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        error = nil
        update()
    }
}
