import AppKit
import IOKit.hidsystem

enum Action: Equatable {
    case playback(Playback)
    case volume(Int)
    case mute
}

struct KeyRouter {
    private var captured = Set<Int32>()

    mutating func handle(_ event: NSEvent, send: (Action, Bool) -> Void) -> Bool {
        guard event.type == .systemDefined, event.subtype.rawValue == 8 else { return false }
        let data = event.data1
        let key = Int32((data >> 16) & 0xffff)
        let state = (data >> 8) & 0xff
        guard state == 0x0a || state == 0x0b else { return false }
        let repeated = data & 1 != 0

        if let playback = Playback(key: key) {
            if state == 0x0a && !repeated { send(.playback(playback), false) }
            return true
        }

        let action: Action
        switch key {
        case NX_KEYTYPE_SOUND_UP: action = .volume(5)
        case NX_KEYTYPE_SOUND_DOWN: action = .volume(-5)
        case NX_KEYTYPE_MUTE: action = .mute
        default: return false
        }

        // A release must follow its original press even if Command changed in between.
        if state == 0x0b { return captured.remove(key) != nil }
        if repeated {
            guard captured.contains(key) else { return false }
            if action != .mute { send(action, true) }
            return true
        }
        guard event.modifierFlags.contains(.command) else {
            captured.remove(key)
            return false
        }
        captured.insert(key)
        send(action, false)
        return true
    }
}

final class CommandDispatcher {
    private struct Request {
        let player: Player
        var action: Action
    }

    private let queue = DispatchQueue(label: "com.github.jickzx.KeyPlay.playback")
    private let lock = NSLock()
    private var pending: [Request] = []
    private var running = false
    private var spotifyVolume = 50
    private let run: (PlayerCommand) -> Result<String, CommandFailure>
    private let completion: (Player, String?) -> Void

    init(run: @escaping (PlayerCommand) -> Result<String, CommandFailure> = Player.run,
         completion: @escaping (Player, String?) -> Void) {
        self.run = run
        self.completion = completion
    }

    func submit(_ action: Action, player: Player, isRepeat: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        // Fold only repeats waiting on the same player and direction. Distinct taps stay ordered.
        if isRepeat, let last = pending.last, last.player == player,
           case .volume(let delta) = action, case .volume(let previous) = last.action,
           delta.signum() == previous.signum() {
            pending[pending.count - 1].action = .volume(max(-100, min(100, previous + delta)))
            return
        }
        pending.append(Request(player: player, action: action))
        if !running {
            running = true
            queue.async { self.drain() }
        }
    }

    private func drain() {
        while true {
            lock.lock()
            guard !pending.isEmpty else {
                running = false
                lock.unlock()
                return
            }
            let request = pending.removeFirst()
            lock.unlock()

            let command = request.player.command(request.action, restore: spotifyVolume)
            switch run(command) {
            case .success(let output):
                if request.player == .spotify, request.action == .mute,
                   let value = Int(output), (1...100).contains(value) {
                    spotifyVolume = value
                }
                completion(request.player, nil)
            case .failure(let error):
                completion(request.player, error.message)
            }
        }
    }
}
