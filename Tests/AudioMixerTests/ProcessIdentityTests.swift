import Foundation
import Testing
@testable import AudioMixer

struct ProcessIdentityTests {
    private let godot = "org.godotengine.godot"
    private let saved = MixSetting(volume: 0.35, muted: true, outputUID: "headset")

    @Test func godotKeepsTheSameKeyBeforeAndAfterAppRegistration() throws {
        let instances = [
            ProcessIdentity(bundleID: nil, halID: godot, label: nil, isRegular: false),
            ProcessIdentity(bundleID: "", halID: godot, label: "Godot", isRegular: false),
            ProcessIdentity(bundleID: godot, halID: godot, label: "Godot", isRegular: true),
            ProcessIdentity(bundleID: nil, halID: "", label: "Godot", isRegular: true)
        ]
        for instance in instances {
            let identity = try #require(instance)
            #expect(identity.key == godot)
            #expect(identity.name == "Godot")
        }
        #expect(ProcessIdentity(bundleID: "", halID: nil, label: "", isRegular: false) == nil)
    }

    @Test func exportedGamesDoNotShareTheEditorMix() throws {
        for bundleID in ["com.example.Flight", "com.example.Flight2", "org.godotengine.godot.Flight"] {
            let game = try #require(ProcessIdentity(bundleID: bundleID, halID: godot,
                                                    label: "Godot", isRegular: true))
            #expect(game.key == bundleID)
            var settings = [godot: saved, "Godot": saved]
            #expect(!game.migrateSettings(&settings))
            #expect(settings[game.key] == nil)
        }
    }

    @Test func migratesVolumeMuteAndRoutingOnce() throws {
        let identity = try #require(ProcessIdentity(bundleID: godot, halID: nil,
                                                    label: "Godot", isRegular: true))
        var settings = ["Godot": saved]
        #expect(identity.migrateSettings(&settings))
        #expect(settings == [godot: saved])
        settings[godot] = nil
        #expect(!identity.migrateSettings(&settings))
        #expect(settings.isEmpty)
    }

    @Test func relaunchAndConcurrentGamesKeepGainButReplaceStaleTaps() throws {
        let device = AudioDevice(id: 1, uid: "headset", name: "Headset", transport: 0)
        let settings = [godot: MixSetting(volume: 0.5, outputUID: device.uid)]
        func plan(_ ids: [UInt32], _ pids: [pid_t]) throws -> TapSpec {
            let app = MixerApp(id: godot, name: "Godot", processes: ids, playing: true,
                               recording: false, processPIDs: pids)
            let specs = TapSpec.plan(apps: [app], settings: settings, outputs: [device],
                                     current: device, permission: .granted)
            let spec = try #require(specs[godot])
            #expect(spec.processPIDs == pids)
            #expect(spec.gain == 0.25)
            return spec
        }

        let first = try plan([157], [100])
        let second = try plan([157], [101])
        let both = try plan([157, 158], [101, 102])
        let remaining = try plan([158], [102])
        let replaced = try plan([157, 158], [103, 102])
        #expect(first != second)
        #expect(!second.canUpdateProcesses(from: first))
        #expect(both.canUpdateProcesses(from: second))
        #expect(remaining.canUpdateProcesses(from: both))
        #expect(!remaining.canUpdateProcesses(from: second))
        #expect(!replaced.canUpdateProcesses(from: both))
        // A helper can join the surviving process under a new audio object.
        #expect(replaced.canUpdateProcesses(from: remaining))
        // The same PID alone is insufficient if the old HAL object is gone.
        let reconnected = try plan([159], [102])
        #expect(!reconnected.canUpdateProcesses(from: remaining))
    }

    @Test func helperLaunchOrderDoesNotReplaceANewerHostSetting() throws {
        let host = "com.example.App"
        let helper = host + ".helper.Audio"
        let early = try #require(ProcessIdentity(bundleID: nil, halID: helper,
                                                 label: nil, isRegular: false))
        let resolved = try #require(ProcessIdentity(bundleID: host, halID: helper,
                                                    label: "App", isRegular: true))
        let standalone = try #require(ProcessIdentity(bundleID: helper, halID: helper,
                                                      label: "App Helper", isRegular: true))
        #expect(standalone.key == helper)
        for identity in [early, resolved] {
            #expect(identity.key == host)
            let latest = MixSetting(volume: 0.6)
            var settings = [helper: saved, host: latest]
            #expect(identity.migrateSettings(&settings))
            #expect(settings == [host: latest])
        }
    }
}
