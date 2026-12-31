import Foundation
import Testing
@testable import AudioMixer

struct RoutingTests {
    private let speakers = AudioDevice(id: 1, uid: "speakers", name: "Speakers", transport: 0)
    private let headset = AudioDevice(id: 2, uid: "headset", name: "Headset", transport: 0)

    private func plan(_ setting: MixSetting, connected: Bool = true, playing: Bool = true,
                      permission: CapturePermission.Status = .granted) -> TapSpec? {
        let app = MixerApp(id: "test", name: "Test", processes: [10, 11], playing: playing, recording: false)
        return TapSpec.plan(apps: [app], settings: [app.id: setting],
                            outputs: connected ? [speakers, headset] : [speakers],
                            current: speakers, permission: permission)[app.id]
    }

    @Test func skipsUnnecessaryTaps() {
        #expect(plan(MixSetting()) == nil)
        #expect(plan(MixSetting(outputUID: speakers.uid)) == nil)
        #expect(plan(MixSetting(outputUID: headset.uid))?.device == headset)
        #expect(plan(MixSetting(outputUID: headset.uid), connected: false) == nil)
    }

    @Test func keepsGainAndFollowsReconnectedDevice() {
        let saved = MixSetting(volume: 0.5, outputUID: headset.uid)
        #expect(plan(saved, connected: false) == TapSpec(processes: [10, 11], device: speakers,
                                                        gain: 0.25, playing: true))
        #expect(plan(saved)?.device == headset)
    }

    @Test func keepsIdleAppsMutedOnlyWithPermission() {
        let muted = MixSetting(muted: true)
        #expect(plan(muted, playing: false) == TapSpec(processes: [10, 11], device: speakers,
                                                     gain: 0, playing: false))
        #expect(plan(muted, permission: .denied) == nil)
        #expect(plan(muted, permission: .notAsked) == nil)
        #expect(plan(muted, permission: .checking) == nil)
    }

    @Test func recognizesOnlyNestedHelpers() {
        let bundle = URL(fileURLWithPath: "/Applications/Browser.app")
        let helper = bundle.appendingPathComponent("Contents/Frameworks/Helper.app")
        #expect(AppOwner.containsHelper(bundle: bundle, helper: helper))
        let other = URL(fileURLWithPath: "/Applications/Browser.app.beta/Contents/Helper.app")
        #expect(!AppOwner.containsHelper(bundle: bundle, helper: other))
        #expect(!AppOwner.containsHelper(bundle: bundle, helper: bundle))
    }

    @Test func matchesHelperComponentsWithoutGuessingSharedServices() {
        #expect(AppOwner.hostIdentifier(for: "com.example.Browser.helper.Renderer") == "com.example.Browser")
        #expect(AppOwner.hostIdentifier(for: "org.example.App.Helper") == "org.example.App")
        #expect(AppOwner.hostIdentifier(for: "org.example.App.HelperTools") == nil)
        #expect(AppOwner.hostIdentifier(for: "com.apple.WebKit.GPU") == nil)
    }

    #if DEBUG
    @MainActor @Test(arguments: [Float(1), 0.99, 0.35, 0])
    func muteRestoresTheSavedLevelAndRoute(volume: Float) throws {
        let model = AudioModel(preview: true)
        let app = MixerApp(id: "game", name: "Game", processes: [7], playing: true, recording: false)
        model.previewData(apps: [app], settings: [:], icons: [:], permission: .granted)
        for route in [nil, headset.uid] {
            model.update(app.id) { $0 = MixSetting(volume: volume, outputUID: route) }
            let original = model.setting(app.id)
            model.update(app.id) { $0.muted.toggle() }
            model.update(app.id) { $0.setVolume(volume) }
            let data = try JSONEncoder().encode(model.settings)
            let restored = try JSONDecoder().decode([String: MixSetting].self, from: data)
            #expect(restored[app.id] == MixSetting(volume: volume, muted: true, outputUID: route))
            #expect(restored[app.id]?.gain == 0)
            model.update(app.id) { $0.muted.toggle() }
            #expect(model.setting(app.id) == original)
            #expect(model.settings.isEmpty == original.isDefault)
            model.update(app.id) { $0.muted = true; $0.setVolume(0.47) }
            #expect(model.setting(app.id) == MixSetting(volume: 0.47, outputUID: route))
        }
    }

    @MainActor @Test func deviceMuteAtFullLevelSurvivesAnUnchangedSliderWrite() {
        for direction in [Direction.output, .input] {
            let section = DeviceSection(direction)
            section.previewData(devices: [speakers, headset], current: speakers, volume: 1, muted: false)
            section.setMuted(true)
            section.setVolume(1)
            #expect(section.muted == true)
            section.setMuted(false)
            #expect(section.volume == 1)
            section.setMuted(true)
            section.setVolume(0.99)
            #expect(section.muted == false)
            #expect(section.volume == 0.99)
            section.select(headset)
            #expect(section.current == headset)
        }
    }

    @MainActor @Test func menuDismissalCancelsReset() {
        let options = MenuOptions()
        options.resetConfirmation = true
        options.dismiss()
        #expect(!options.resetConfirmation)
    }

    @MainActor @Test func resetClearsRunningAndOfflineSettings() {
        let model = AudioModel(preview: true)
        let app = MixerApp(id: "live", name: "Live", processes: [1], playing: true, recording: false)
        model.previewData(apps: [app], settings: ["live": MixSetting(muted: true),
                                                 "offline": MixSetting(outputUID: headset.uid)],
                          icons: [:], permission: .granted)
        model.resetMix()
        #expect(model.settings.isEmpty)
        #expect(model.setting("live").isDefault)
        #expect(model.apps == [app])
        #expect(model.permission == .granted)
    }
    #endif
}
