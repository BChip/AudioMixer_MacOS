import AppKit
import CoreAudio
import Observation

struct MixSetting: Codable, Equatable {
    var volume: Float = 1
    var muted = false
    /// nil follows the system output.
    var outputUID: String?

    var isDefault: Bool { self == MixSetting() }
    /// Squared so the slider feels even across its range.
    var gain: Float { muted ? 0 : volume * volume }
}

/// An app that uses audio, including helpers that can be identified as belonging to it.
struct MixerApp: Identifiable, Equatable {
    let id: String
    let name: String
    var processes: [AudioObjectID]
    var playing: Bool
    var recording: Bool
}

/// Match nested helpers (for example, Chromium’s audio service) without inspecting
/// other processes’ memory or inferring ownership from unrelated bundle ID prefixes.
enum AppOwner {
    static func containsHelper(bundle: URL, helper: URL) -> Bool {
        helper.standardizedFileURL.path.hasPrefix(bundle.standardizedFileURL.path + "/Contents/")
    }

    /// Some Chromium and Electron helpers appear only in Core Audio's process list.
    static func hostIdentifier(for identifier: String) -> String? {
        let parts = identifier.split(separator: ".")
        guard let index = parts.lastIndex(where: { $0.lowercased() == "helper" }), index >= 2
        else { return nil }
        return parts[..<index].joined(separator: ".")
    }

    static func resolve(pid: pid_t, bundleID: String?) -> NSRunningApplication? {
        let direct = NSRunningApplication(processIdentifier: pid)
        if direct?.activationPolicy == .regular { return direct }
        if let path = direct?.bundleURL ?? direct?.executableURL,
           let host = NSWorkspace.shared.runningApplications.first(where: { app in
               guard app.activationPolicy == .regular, let bundle = app.bundleURL else { return false }
               return containsHelper(bundle: bundle, helper: path)
           }) { return host }
        if let bundleID, !bundleID.isEmpty {
            for id in [bundleID, hostIdentifier(for: bundleID)].compactMap({ $0 }) {
                if let host = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                    .first(where: { $0.activationPolicy == .regular }) { return host }
            }
        }
        return direct
    }
}

/// Resolve the owner once. Refresh activity on Core Audio notifications and menu open.
@MainActor
private final class ProcessEntry {
    let id: AudioObjectID
    let app: NSRunningApplication?
    let key: String
    let name: String
    private(set) var playing = false
    private(set) var recording = false
    private var listeners: [PropertyListener] = []

    init?(_ id: AudioObjectID, onChange: @escaping @MainActor () -> Void) {
        guard let pid = HAL.get(id, HAL.address(kAudioProcessPropertyPID), pid_t(0)), pid != getpid() else { return nil }
        let halID = HAL.getString(id, HAL.address(kAudioProcessPropertyBundleID))
        let app = AppOwner.resolve(pid: pid, bundleID: halID)
        let bundleID = app?.bundleIdentifier ?? halID
        let label = app?.localizedName ?? HAL.getString(id, HAL.address(kAudioObjectPropertyName))
        guard let key = bundleID.flatMap({ $0.isEmpty ? nil : $0 }) ?? label else { return nil }
        self.id = id
        self.app = app
        self.key = key
        name = label ?? key
        // IsRunning looks redundant but is required: macOS does not reliably notify for the other two.
        listeners = [kAudioProcessPropertyIsRunning, kAudioProcessPropertyIsRunningOutput,
                     kAudioProcessPropertyIsRunningInput].map {
            PropertyListener(id, HAL.address($0)) { [weak self] in
                if self?.readState() == true { onChange() }
            }
        }
        _ = readState()
    }

    /// Returns whether anything changed.
    func readState() -> Bool {
        let p = HAL.get(id, HAL.address(kAudioProcessPropertyIsRunningOutput), UInt32(0)).map { $0 == 1 } ?? playing
        let r = HAL.get(id, HAL.address(kAudioProcessPropertyIsRunningInput), UInt32(0)).map { $0 == 1 } ?? recording
        defer { (playing, recording) = (p, r) }
        return p != playing || r != recording
    }
}

@MainActor @Observable
final class DeviceSection {
    let direction: Direction
    fileprivate(set) var devices: [AudioDevice] = []
    fileprivate(set) var current: AudioDevice?
    fileprivate(set) var volume: Float?
    fileprivate(set) var muted: Bool?
    @ObservationIgnored fileprivate var listeners: [PropertyListener] = []
    @ObservationIgnored private var volumeControls: [AudioObjectPropertyAddress] = []
    @ObservationIgnored private var muteControl: AudioObjectPropertyAddress?

    init(_ direction: Direction) { self.direction = direction }

    #if DEBUG
    @ObservationIgnored private var isPreview = false

    func previewData(devices: [AudioDevice], current: AudioDevice, volume: Float?, muted: Bool?) {
        isPreview = true
        self.devices = devices
        self.current = current
        self.volume = volume
        self.muted = muted
    }
    #endif

    func refresh(_ ids: [AudioObjectID]) {
        devices = AudioDevice.all(ids, direction)
        refreshDefault()
    }

    private func refreshDefault() {
        let id = HAL.get(HAL.system, HAL.address(direction.defaultSelector), AudioObjectID(0))
        let new = devices.first { $0.id == id }
        if new != current || listeners.isEmpty {
            current = new
            listeners = []
            volumeControls = new?.volumeAddresses(direction) ?? []
            let mute = HAL.address(kAudioDevicePropertyMute, direction.scope)
            muteControl = new.map { HAL.isSettable($0.id, mute) } == true ? mute : nil
            if let new {
                let controls = volumeControls + [muteControl].compactMap { $0 }
                listeners = controls.map { PropertyListener(new.id, $0) { [weak self] in self?.refreshLevel() } }
            }
        }
        refreshLevel()
    }

    private func refreshLevel() {
        guard let current else {
            volume = nil
            muted = nil
            return
        }
        volume = volumeControls.first.flatMap { HAL.get(current.id, $0, Float(0)) }
        muted = muteControl.flatMap { HAL.get(current.id, $0, UInt32(0)) }.map { $0 != 0 }
    }

    func select(_ device: AudioDevice) {
        #if DEBUG
        if isPreview { current = device; return }
        #endif
        guard HAL.set(HAL.system, HAL.address(direction.defaultSelector), device.id) else { return }
        if direction == .output { // alerts and UI sounds follow along
            HAL.set(HAL.system, HAL.address(kAudioHardwarePropertyDefaultSystemOutputDevice), device.id)
        }
        refreshDefault()
    }

    func setVolume(_ v: Float) {
        #if DEBUG
        if isPreview { volume = v; return }
        #endif
        guard let current, !volumeControls.isEmpty else { return }
        for control in volumeControls {
            guard HAL.set(current.id, control, v) else { refreshLevel(); return }
        }
        volume = v
        if muted == true && v > 0 { setMuted(false) }
    }

    func setMuted(_ m: Bool) {
        #if DEBUG
        if isPreview { muted = m; return }
        #endif
        guard let current, let muteControl, HAL.set(current.id, muteControl, UInt32(m ? 1 : 0))
        else { refreshLevel(); return }
        muted = m
    }
}

@MainActor @Observable
final class AudioModel {
    let output = DeviceSection(.output)
    let input = DeviceSection(.input)
    private(set) var apps: [MixerApp] = []
    private(set) var settings: [String: MixSetting] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var permission = CapturePermission.Status.notAsked

    @ObservationIgnored private let mixer = Mixer()
    @ObservationIgnored private var systemListeners: [PropertyListener] = []
    @ObservationIgnored private var processes: [AudioObjectID: ProcessEntry] = [:]
    @ObservationIgnored private var restoreMix = false
    @ObservationIgnored private var checkID: UUID?
    @ObservationIgnored private var pendingSave: DispatchWorkItem?
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    @ObservationIgnored private var rateListeners: [AudioObjectID: PropertyListener] = [:]
    private static let settingsKey = "mixSettings"
    private static let enabledKey = "mixingEnabled"

    #if DEBUG
    @ObservationIgnored private let isPreview: Bool

    init(preview: Bool = false) {
        isPreview = preview
        if !preview { load() }
    }

    func previewData(apps: [MixerApp], settings: [String: MixSetting],
                     icons: [String: NSImage], permission: CapturePermission.Status) {
        precondition(isPreview)
        self.apps = apps
        self.settings = settings
        self.icons = icons
        self.permission = permission
    }
    #else
    init() { load() }
    #endif

    private func load() {
        restoreMix = UserDefaults.standard.bool(forKey: Self.enabledKey)

        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode([String: MixSetting].self, from: data) {
            settings = saved
        }
        startListening()
    }

    private func startListening() {
        func listen(_ selector: AudioObjectPropertySelector, _ handler: @escaping @MainActor () -> Void) {
            systemListeners.append(PropertyListener(HAL.system, HAL.address(selector), handler))
        }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            listen(selector) { [weak self] in
                self?.refreshDevices()
                self?.updateMixer()
            }
        }
        listen(kAudioHardwarePropertyProcessObjectList) { [weak self] in self?.refreshApps() }
        listen(kAudioHardwarePropertyServiceRestarted) { [weak self] in self?.restartAudio() }
        refreshAll()
    }

    // Core Audio invalidates object IDs and listener registrations on a service restart.
    private func restartAudio() {
        mixer.shutDown()
        checkID = nil
        permission = .notAsked
        errors = [:]
        systemListeners = []
        rateListeners = [:]
        output.listeners = []
        input.listeners = []
        processes = [:]
        apps = []
        startListening()
    }

    func refreshAll() {
        #if DEBUG
        if isPreview { return }
        #endif
        refreshDevices()
        refreshApps(recheck: true)
    }

    private func refreshDevices() {
        guard let devices = HAL.getIDs(HAL.system, HAL.address(kAudioHardwarePropertyDevices)) else { return }
        output.refresh(devices)
        input.refresh(devices)
        let ids = Set(output.devices.map(\.id))
        rateListeners = rateListeners.filter { ids.contains($0.key) }
        for id in ids where rateListeners[id] == nil {
            rateListeners[id] = PropertyListener(id, HAL.address(kAudioDevicePropertyNominalSampleRate)) {
                [weak self] in self?.updateMixer(rateChanged: id)
            }
        }
    }

    // MARK: Apps

    private func refreshApps(recheck: Bool = false) {
        if let ids = HAL.getIDs(HAL.system, HAL.address(kAudioHardwarePropertyProcessObjectList)) {
            let live = Set(ids)
            processes = processes.filter { live.contains($0.key) }
            for id in ids {
                if let entry = processes[id] {
                    if recheck { _ = entry.readState() }
                } else {
                    processes[id] = ProcessEntry(id) { [weak self] in self?.rebuildApps() }
                }
            }
        }
        rebuildApps(recheck: recheck)
    }

    private func rebuildApps(recheck: Bool = false) {
        let groups = Dictionary(grouping: processes.values, by: \.key)
        var new: [MixerApp] = []
        for (key, group) in groups {
            let playing = group.contains(where: \.playing)
            // Background daemons only show up while they are actually making sound.
            guard playing || settings[key] != nil || group.contains(where: { $0.app?.activationPolicy == .regular })
            else { continue }
            let first = group.min { $0.id < $1.id }!
            new.append(MixerApp(
                id: key, name: first.name, processes: group.map(\.id).sorted(),
                playing: playing, recording: group.contains(where: \.recording)))
        }
        new.sort {
            $0.playing != $1.playing ? $0.playing : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        icons = icons.filter { groups[$0.key] != nil }
        if new != apps {
            apps = new
        } else if !recheck {
            return
        }
        updateMixer(retryFailed: recheck)
    }

    /// A small copy, so full-size app icons are not kept in memory.
    func icon(for app: MixerApp) -> NSImage? {
        if let cached = icons[app.id] { return cached }
        guard let id = app.processes.first, let full = processes[id]?.app?.icon,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 52, pixelsHigh: 52, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        full.draw(in: NSRect(x: 0, y: 0, width: 52, height: 52))
        NSGraphicsContext.restoreGraphicsState()
        let small = NSImage(size: NSSize(width: 26, height: 26))
        small.addRepresentation(rep)
        icons[app.id] = small
        return small
    }

    // MARK: Mixing

    func setting(_ id: String) -> MixSetting { settings[id] ?? MixSetting() }

    func resetMix() {
        settings = [:]
        #if DEBUG
        if isPreview { return }
        #endif
        pendingSave?.cancel()
        saveSettings()
        rebuildApps(recheck: true)
    }

    func update(_ id: String, _ change: (inout MixSetting) -> Void) {
        let original = setting(id)
        var setting = original
        change(&setting)
        guard setting != original else { return }
        settings[id] = setting.isDefault ? nil : setting
        #if DEBUG
        if isPreview { return }
        #endif
        if permission == .notAsked { requestPermission() }
        updateMixer()

        // Apply every gain change immediately, but persist only after the drag settles.
        pendingSave?.cancel()
        let save = DispatchWorkItem { [weak self] in self?.saveSettings() }
        pendingSave = save
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: save)
    }

    private func saveSettings() {
        pendingSave = nil
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
    }

    func requestPermission() {
        #if DEBUG
        if isPreview { return }
        #endif
        guard checkID == nil, permission != .granted else { return }
        let id = UUID()
        checkID = id
        permission = .checking
        CapturePermission.request { [weak self] result in
            guard let self, self.checkID == id else { return }
            self.checkID = nil
            self.permission = result
            if result == .granted, !self.restoreMix {
                self.restoreMix = true
                UserDefaults.standard.set(true, forKey: Self.enabledKey)
            }
            self.refreshAll()
        }
    }

    private func updateMixer(rateChanged: AudioObjectID? = nil, retryFailed: Bool = false) {
        // An earlier successful check permits an automatic retry, never a muted tap.
        if permission == .notAsked, restoreMix,
           apps.contains(where: { $0.playing && settings[$0.id] != nil }) {
            requestPermission()
        }
        let specs = TapSpec.plan(apps: apps, settings: settings, outputs: output.devices,
                                 current: output.current, permission: permission)
        mixer.apply(specs, rateChanged: rateChanged, retryFailed: retryFailed) { [weak self] in
            self?.errors = $0
        }
    }

    func shutDown() {
        checkID = nil
        if let pendingSave {
            pendingSave.cancel()
            saveSettings()
        }
        mixer.shutDown()
    }
}
