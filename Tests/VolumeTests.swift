import AppKit
import IOKit.hidsystem
import JavaScriptCore
import XCTest
@testable import KeyPlay

final class VolumeTests: XCTestCase {
    private let keys: [(Int32, Action)] = [
        (NX_KEYTYPE_SOUND_UP, .volume(5)),
        (NX_KEYTYPE_MUTE, .mute),
        (NX_KEYTYPE_SOUND_DOWN, .volume(-5))
    ]

    private func event(_ key: Int32, _ state: Int, command: Bool = true, subtype: Int16 = 8) throws -> NSEvent {
        try XCTUnwrap(NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: command ? .command : [],
            timestamp: 0, windowNumber: 0, context: nil, subtype: subtype,
            data1: Int(key) << 16 | state, data2: 0
        ))
    }

    func testPlainButtonsPassThroughEvenIfCommandIsPressedLater() throws {
        var router = KeyRouter()
        for (key, _) in keys {
            XCTAssertFalse(router.handle(try event(key, 0x0a00, command: false)) { _, _ in XCTFail() })
            XCTAssertFalse(router.handle(try event(key, 0x0a01, command: false)) { _, _ in XCTFail() })
            XCTAssertFalse(router.handle(try event(key, 0x0a01)) { _, _ in XCTFail() })
            XCTAssertFalse(router.handle(try event(key, 0x0b00)) { _, _ in XCTFail() })
        }
    }

    func testCommandVolumeKeepsPressAndReleaseTogether() throws {
        var router = KeyRouter()
        for (key, action) in keys {
            var sent: [Action] = []
            var repeats: [Bool] = []
            func send(_ action: Action, _ repeated: Bool) {
                sent.append(action)
                repeats.append(repeated)
            }
            XCTAssertTrue(router.handle(try event(key, 0x0a00), send: send))
            XCTAssertTrue(router.handle(try event(key, 0x0a01, command: false), send: send))
            XCTAssertTrue(router.handle(try event(key, 0x0b00, command: false), send: send))
            XCTAssertFalse(router.handle(try event(key, 0x0b00, command: false), send: send))
            XCTAssertEqual(sent, action == .mute ? [.mute] : [action, action])
            XCTAssertEqual(repeats, action == .mute ? [false] : [false, true])
        }
    }

    func testPlaybackStillWorksAndOtherEventsPassThrough() throws {
        var router = KeyRouter()
        for (key, action) in [(NX_KEYTYPE_PLAY, Playback.toggle), (NX_KEYTYPE_FAST, .next), (NX_KEYTYPE_REWIND, .previous)] {
            var sent: [Action] = []
            for state in [0x0a00, 0x0a01, 0x0b00] {
                XCTAssertTrue(router.handle(try event(key, state, command: false)) { action, _ in sent.append(action) })
            }
            XCTAssertEqual(sent, [.playback(action)])
        }
        XCTAssertFalse(router.handle(try event(NX_KEYTYPE_SOUND_UP, 0x0a00, subtype: 4)) { _, _ in XCTFail() })
        XCTAssertFalse(router.handle(try event(NX_KEYTYPE_MUTE, 0x0000)) { _, _ in XCTFail() })
        XCTAssertFalse(router.handle(try event(NX_KEYTYPE_BRIGHTNESS_UP, 0x0a00)) { _, _ in XCTFail() })
    }

    func testVolumeCommandsTargetOnlySelectedPlayer() {
        for (action, expected) in [(Action.volume(5), ["volume-up", "5"]), (.mute, ["mute"]), (.volume(-5), ["volume-down", "5"])] {
            let command = Player.spotifast.command(action)
            XCTAssertEqual(command.0, Player.executable)
            XCTAssertEqual(command.1, expected)
            for (player, app) in [(Player.spotify, "Spotify"), (.music, "Music"), (.youtube, "Google Chrome")] {
                let (path, arguments) = player.command(action)
                XCTAssertEqual(path, "/usr/bin/osascript")
                XCTAssertTrue(arguments.last?.contains("tell application \"\(app)\"") == true)
                XCTAssertFalse(arguments.last?.contains("set volume output") == true)
            }
        }
    }

    func testYouTubeMusicVolumeLimitsAndMute() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
            const video = { volume: 0.98, muted: false };
            const slider = { value: 98, dispatchEvent() {} };
            let button = null;
            let clicks = 0;
            const document = {querySelector(selector) {
                if (selector === 'ytmusic-player-bar #volume-icon') return button;
                if (selector === 'video') return video;
                if (selector === 'ytmusic-player-bar #volume-slider') return slider;
                return null;
            }};
            function Event(name) { this.type = name; }
            """)
        func send(_ action: Action) throws {
            let script = try XCTUnwrap(Player.youtube.command(action).1.last)
            let line = try XCTUnwrap(script.components(separatedBy: "\n").first { $0.contains("execute t javascript") })
            let js = try XCTUnwrap(line.components(separatedBy: "\"").dropFirst().first)
            XCTAssertEqual(context.evaluateScript(js)?.toString(), "ok")
        }
        try send(.volume(5))
        XCTAssertEqual(context.evaluateScript("video.volume")?.toDouble(), 1)
        XCTAssertEqual(context.evaluateScript("slider.value")?.toInt32(), 100)
        try send(.mute)
        XCTAssertEqual(context.evaluateScript("video.muted")?.toBool(), true)
        try send(.mute)
        XCTAssertEqual(context.evaluateScript("video.muted")?.toBool(), false)
        context.evaluateScript("button = {click() { clicks++; video.muted = !video.muted; }}")
        try send(.mute)
        XCTAssertEqual(context.evaluateScript("video.muted")?.toBool(), true)
        context.evaluateScript("button = {click() { clicks++; }}")
        try send(.mute)
        XCTAssertEqual(context.evaluateScript("video.muted")?.toBool(), false)
        XCTAssertEqual(context.evaluateScript("clicks")?.toInt32(), 2)
        try send(.volume(-5))
        XCTAssertEqual(context.evaluateScript("video.volume")?.toDouble(), 0.95)
        context.evaluateScript("video.volume = 0.02")
        try send(.volume(-5))
        XCTAssertEqual(context.evaluateScript("video.volume")?.toDouble(), 0)
        XCTAssertEqual(context.evaluateScript("slider.value")?.toInt32(), 0)
    }

    func testSpotifyMuteRestoresRememberedLevelAcrossPlayerChanges() {
        let finished = expectation(description: "Three commands completed")
        finished.expectedFulfillmentCount = 3
        let dispatcher = CommandDispatcher(run: { _, arguments in
            let script = arguments.last ?? ""
            if script.contains("tell application \"Music\"") { return .success("") }
            if script.contains("set sound volume to 50") { return .success("73") }
            XCTAssertTrue(script.contains("set sound volume to 73"))
            return .success("0")
        }, completion: { _, error in
            XCTAssertNil(error)
            finished.fulfill()
        })
        dispatcher.submit(.mute, player: .spotify)
        dispatcher.submit(.mute, player: .music)
        dispatcher.submit(.mute, player: .spotify)
        wait(for: [finished], timeout: 3)
    }

    func testHeldVolumeCoalescesPendingRepeatsWithoutDroppingTaps() {
        let started = DispatchSemaphore(value: 0)
        let unblock = DispatchSemaphore(value: 0)
        let finished = expectation(description: "Ordered commands completed")
        let expected = [["volume-up", "5"], ["volume-up", "100"], ["volume-up", "5"], ["mute"], ["volume-down", "100"]]
        finished.expectedFulfillmentCount = expected.count
        var calls: [[String]] = []
        let dispatcher = CommandDispatcher(run: { _, arguments in
            calls.append(arguments)
            if calls.count == 1 {
                started.signal()
                XCTAssertEqual(unblock.wait(timeout: .now() + 3), .success)
            }
            return .success("")
        }, completion: { _, _ in finished.fulfill() })
        dispatcher.submit(.volume(5), player: .spotifast)
        XCTAssertEqual(started.wait(timeout: .now() + 3), .success)
        for _ in 0..<1_000 { dispatcher.submit(.volume(5), player: .spotifast, isRepeat: true) }
        dispatcher.submit(.volume(5), player: .spotifast)
        dispatcher.submit(.mute, player: .spotifast)
        for _ in 0..<1_000 { dispatcher.submit(.volume(-5), player: .spotifast, isRepeat: true) }
        unblock.signal()
        wait(for: [finished], timeout: 3)
        XCTAssertEqual(calls, expected)
    }

    func testTimedOutCommandReleasesQueue() {
        let finished = expectation(description: "Both volume commands finished")
        finished.expectedFulfillmentCount = 2
        var failures: [String?] = []
        let dispatcher = CommandDispatcher(run: { _, args in
            if args.first == "volume-up" {
                return Player.run(("/bin/sleep", ["6"]), timeout: 0.2)
            }
            return Player.run(("/usr/bin/true", []))
        }, completion: { _, error in
            failures.append(error)
            finished.fulfill()
        })
        dispatcher.submit(.volume(5), player: .spotifast)
        dispatcher.submit(.mute, player: .spotifast)
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(failures, ["Player command timed out", nil])
    }

    func testCommandVolumeEndToEnd() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recording = directory.appendingPathComponent("commands")
        let finished = expectation(description: "Three player commands")
        finished.expectedFulfillmentCount = 3
        finished.assertForOverFulfill = true
        let dispatcher = CommandDispatcher(run: { path, arguments in
            XCTAssertEqual(path, Player.executable)
            return Player.run(("/bin/sh", ["-c", "printf '%s\\n' \"$*\" >> \"$0\"", recording.path] + arguments))
        }, completion: { player, error in
            XCTAssertEqual(player, .spotifast)
            XCTAssertNil(error)
            finished.fulfill()
        })
        var router = KeyRouter()
        var passedToSystem: [Int32] = []
        for command in [false, true] {
            for (key, _) in keys {
                for state in [0x0a00, 0x0b00] {
                    let consumed = router.handle(try event(key, state, command: command)) { action, repeated in
                        dispatcher.submit(action, player: .spotifast, isRepeat: repeated)
                    }
                    if !consumed { passedToSystem.append(key) }
                }
            }
        }
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(passedToSystem, keys.flatMap { [$0.0, $0.0] })
        XCTAssertEqual(try String(contentsOf: recording, encoding: .utf8), "volume-up 5\nmute\nvolume-down 5\n")
    }
}
