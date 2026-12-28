import AppKit
import ApplicationServices
import IOKit.hidsystem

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

enum Player: String, CaseIterable {
    case spotifast = "Spotifast"
    case spotify = "Spotify"
    case music = "Apple Music"
    case youtube = "YouTube Music (Chrome)"

    static let executable = "/Applications/Spotifast.app/Contents/MacOS/Spotifast"

    func command(_ action: Playback) -> (String, [String]) {
        if self == .spotifast {
            return (Self.executable, [action.rawValue])
        }
        let script: String
        if self == .youtube {
            let button: String
            switch action {
            case .toggle: button = "#play-pause-button"
            case .next: button = ".next-button"
            case .previous: button = ".previous-button"
            }
            let js = "(()=>{const b=document.querySelector('ytmusic-player-bar \(button)');if(!b)return 'missing';b.click();return 'ok'})()"
            script = """
            if application "Google Chrome" is not running then error "Open YouTube Music in Chrome."
            tell application "Google Chrome"
                repeat with w in windows
                    repeat with t in tabs of w
                        if URL of t starts with "https://music.youtube.com/" then
                            set outcome to execute t javascript "\(js)"
                            if outcome is "ok" then return
                            error "Start a track in YouTube Music first."
                        end if
                    end repeat
                end repeat
            end tell
            error "Open YouTube Music in Chrome."
            """
        } else {
            let app = self == .spotify ? "Spotify" : "Music"
            let verb = action == .toggle ? "playpause" : action.title.lowercased()
            script = """
            if application "\(app)" is not running then error "Open \(app) first."
            tell application "\(app)" to \(verb)
            """
        }
        return ("/usr/bin/osascript", ["-e", script])
    }

    static func run(_ command: (String, [String])) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.0)
        process.arguments = command.1
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        do {
            try process.run()
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus == 0 { return nil }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return error.localizedDescription
        }
    }
}

final class KeyPlay: NSObject, NSApplicationDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let message = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let permission = NSMenuItem(title: "Enable KeyPlay…", action: #selector(enable), keyEquivalent: "")
    private let queue = DispatchQueue(label: "com.github.jickzx.KeyPlay.playback")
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
        menu.addItem(withTitle: "Quit KeyPlay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        update()
        refreshTap()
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
        send(action)
    }

    private func send(_ action: Playback) {
        let target = player
        queue.async { [weak self] in
            let failure = Player.run(target.command(action))
            DispatchQueue.main.async {
                guard let self, self.player == target else { return }
                self.error = failure
                self.update()
            }
        }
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
            } else if let key = NSEvent(cgEvent: event), key.type == .systemDefined, key.subtype.rawValue == 8 {
                let data = key.data1
                if let action = Playback(key: Int32((data >> 16) & 0xffff)) {
                    let state = (data >> 8) & 0xff
                    if state == 0x0a && data & 1 == 0 { handler.send(action) }
                    if state == 0x0a || state == 0x0b { return nil }
                }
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

if CommandLine.arguments.dropFirst().first == "--check-spotifast" {
    let result = Player.run((Player.executable, ["now-playing", "--raw"]))
    if let result { print(result); exit(1) }
    print("Spotifast responded")
} else if CommandLine.arguments.dropFirst().first == "--show-commands" {
    for player in Player.allCases {
        for action in Playback.allCases {
            let command = player.command(action)
            print(player.rawValue, action.title, command.0, command.1)
        }
    }
} else {
    let app = NSApplication.shared
    let delegate = KeyPlay()
    app.delegate = delegate
    app.run()
}
