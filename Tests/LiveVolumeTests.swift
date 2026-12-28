import AppKit
import AudioToolbox
import CoreAudio
import IOKit.hidsystem
import XCTest
@testable import KeyPlay

final class LiveVolumeTests: XCTestCase {
    private struct Output: Equatable {
        let device: AudioDeviceID
        let volume: Float32
        let mute: UInt32
    }

    private func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         _ scope: AudioObjectPropertyScope, _ initial: T) throws -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        let result = withUnsafeMutableBytes(of: &value) { buffer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer.baseAddress!)
        }
        guard result == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
        return value
    }

    private func output() throws -> Output {
        let device = try read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                              kAudioObjectPropertyScopeGlobal, AudioDeviceID(0))
        let volume = try read(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                              kAudioObjectPropertyScopeOutput, Float32(0))
        let mute = try read(device, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, UInt32(0))
        return Output(device: device, volume: volume, mute: mute)
    }

    private func spotifastVolume() throws -> Int {
        let data = try Player.run((Player.executable, ["now-playing", "--raw"])).get()
        let fields = data.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count > 6, let volume = Int(fields[6]) else {
            throw XCTSkip("Start Spotifast and load a track before testing")
        }
        return volume
    }

    private func waitForVolume(_ expected: Int) throws {
        for _ in 0..<20 {
            if try spotifastVolume() == expected { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(try spotifastVolume(), expected)
    }

    func testSpotifastAndSpeakerIsolation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KEYPLAY_LIVE_VOLUME_TESTS"] == "1",
                          "Opt in to temporary volume changes with KEYPLAY_LIVE_VOLUME_TESTS=1")
        let initial = try spotifastVolume()
        try XCTSkipUnless((1...95).contains(initial), "Use an unmuted level from 1 through 95")
        let speaker = try output()
        let done = DispatchGroup()
        let dispatcher = CommandDispatcher(completion: { player, error in
            XCTAssertEqual(player, .spotifast)
            XCTAssertNil(error)
            done.leave()
        })
        var router = KeyRouter()
        defer {
            // A failed or delayed command must finish before we restore the player's state.
            done.wait()
            if (try? spotifastVolume()) != initial {
                XCTAssertNoThrow(try Player.run((Player.executable, ["volume", String(initial)])).get())
                XCTAssertNoThrow(try waitForVolume(initial))
            }
            XCTAssertEqual(try output(), speaker)
        }
        for (key, expected) in [(NX_KEYTYPE_SOUND_UP, initial + 5), (NX_KEYTYPE_MUTE, 0),
                                (NX_KEYTYPE_MUTE, initial + 5), (NX_KEYTYPE_SOUND_DOWN, initial)] {
            for state in [0x0a00, 0x0b00] {
                let event = try XCTUnwrap(NSEvent.otherEvent(
                    with: .systemDefined, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: 0, context: nil, subtype: 8, data1: Int(key) << 16 | state, data2: 0
                ))
                let consumed = router.handle(event) { action, isRepeat in
                    done.enter()
                    dispatcher.submit(action, player: .spotifast, isRepeat: isRepeat)
                }
                XCTAssertTrue(consumed)
            }
            guard done.wait(timeout: .now() + 5) == .success else { return XCTFail("Volume command timed out") }
            try waitForVolume(expected)
            XCTAssertEqual(try output(), speaker)
            print("Volume key", key, "Spotifast", expected, "system output unchanged")
        }
    }
}
