import AppKit
import CoreAudio
import Observation

struct MixSetting: Codable, Equatable {
    var volume: Float = 1
    var muted = false
    /// nil follows the system output.
    var outputUID: String?

    mutating func setVolume(_ value: Float) {
        guard value != volume else { return }
        volume = value
        if value > 0 { muted = false }
    }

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
    /// PIDs in the same order as processes. Core Audio recycles its object IDs.
    var processPIDs: [pid_t] = []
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

/// Read the list and its owners without stalling the menu bar on HAL IPC.
private struct ProcessSnapshot: Sendable {
    let pids: [AudioObjectID: pid_t]
    let activity: [AudioObjectID: Activity]
    let started = ContinuousClock.now

    struct Activity: Sendable {
        let playing: UInt32?
        let recording: UInt32?
        init(_ id: AudioObjectID) {
            playing = HAL.get(id, HAL.address(kAudioProcessPropertyIsRunningOutput), UInt32(0))
            recording = HAL.get(id, HAL.address(kAudioProcessPropertyIsRunningInput), UInt32(0))
        }
    }

    init?(recheck: Bool) {
        guard let ids = HAL.getIDs(HAL.system, HAL.address(kAudioHardwarePropertyProcessObjectList)) else { return nil }
        var owners: [AudioObjectID: pid_t] = [:]
        var states: [AudioObjectID: Activity] = [:]
        for id in ids {
            guard let pid = HAL.get(id, HAL.address(kAudioProcessPropertyPID), pid_t(0)),
                  pid != getpid() else { continue }
            owners[id] = pid
            if recheck { states[id] = Activity(id) }
        }
        pids = owners
        activity = states
    }
}

/// Resolve the owner once. Refresh activity on Core Audio notifications and menu open.
@MainActor
private final class ProcessEntry {
    let id: AudioObjectID
    let app: NSRunningApplication?
    let pid: pid_t
    let identity: ProcessIdentity
    var key: String { identity.key }
    var name: String { identity.name }
    private var lastRead = ContinuousClock.now
    private(set) var playing = false
    private(set) var recording = false
    private var listeners: [PropertyListener] = []

    init?(_ id: AudioObjectID, pid: pid_t, onChange: @escaping @MainActor () -> Void) {
        let halID = HAL.getString(id, HAL.address(kAudioProcessPropertyBundleID))
        let app = AppOwner.resolve(pid: pid, bundleID: halID)
        guard let identity = ProcessIdentity(app: app, halID: halID,
                                            halName: HAL.getString(id, HAL.address(kAudioObjectPropertyName)))
        else { return nil }
        self.id = id
        self.pid = pid
        self.app = app
        self.identity = identity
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
    func readState(from snapshot: ProcessSnapshot? = nil) -> Bool {
        // A notification during an asynchronous scan is newer than its snapshot.
        if let snapshot, snapshot.started < lastRead { return false }
        lastRead = .now
        let state = snapshot?.activity[id] ?? ProcessSnapshot.Activity(id)
        let p = state.playing.map { $0 == 1 } ?? playing
        let r = state.recording.map { $0 == 1 } ?? recording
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

    func refresh(_ list: [AudioDevice]) {
        if list != devices { devices = list }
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
        let level = volumeControls.first.flatMap { HAL.get(current.id, $0, Float(0)) }
        let mute = muteControl.flatMap { HAL.get(current.id, $0, UInt32(0)) }.map { $0 != 0 }
        if volume != level { volume = level }
        if muted != mute { muted = mute }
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
        guard v != volume else { return }
        #if DEBUG
        if isPreview {
            volume = v
            if muted == true && v > 0 { muted = false }
            return
        }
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
    @ObservationIgnored private var deviceScan: Task<Void, Never>?
    @ObservationIgnored private var processScan: Task<Void, Never>?
    @ObservationIgnored private var needsRecheck = false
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
        // A new default can be announced before its device-list change. Keep existing
        // taps until both lists and the current default can be reconciled together.
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            listen(selector) { [weak self] in self?.refreshDevices() }
        }
        listen(kAudioHardwarePropertyProcessObjectList) { [weak self] in self?.refreshApps() }
        listen(kAudioHardwarePropertyServiceRestarted) { [weak self] in self?.restartAudio() }
        refreshDevices()
        refreshApps()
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

    func recheckActivity() {
        #if DEBUG
        if isPreview { return }
        #endif
        refreshDevices()
        refreshApps(recheck: true)
    }

    private func refreshDevices() {
        deviceScan?.cancel()
        deviceScan = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let devices = await Task.detached(priority: .userInitiated) { () -> ([AudioDevice], [AudioDevice])? in
                guard let ids = HAL.getIDs(HAL.system, HAL.address(kAudioHardwarePropertyDevices)) else { return nil }
                return (AudioDevice.all(ids, .output), AudioDevice.all(ids, .input))
            }.value
            guard !Task.isCancelled, let self, let devices else { return }
            self.output.refresh(devices.0)
            self.input.refresh(devices.1)
            self.watchSampleRates()
            self.updateMixer()
        }
    }

    private func watchSampleRates() {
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
        needsRecheck = needsRecheck || recheck
        processScan?.cancel()
        let check = needsRecheck
        processScan = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let snapshot = await Task.detached(priority: .userInitiated) { ProcessSnapshot(recheck: check) }.value
            guard !Task.isCancelled, let self, let snapshot else { return }
            self.needsRecheck = false
            self.apply(snapshot, recheck: check)
        }
    }

    private func apply(_ snapshot: ProcessSnapshot, recheck: Bool) {
        processes = processes.filter { snapshot.pids[$0.key] == $0.value.pid }
        var migrated = false
        for (id, pid) in snapshot.pids {
            if let entry = processes[id] {
                if recheck { _ = entry.readState(from: snapshot) }
            } else if let entry = ProcessEntry(id, pid: pid, onChange: { [weak self] in self?.rebuildApps() }) {
                processes[id] = entry
                if entry.identity.legacyKeys.contains(where: { settings[$0] != nil }),
                   entry.identity.migrateSettings(&settings) { migrated = true }
            }
        }
        if migrated { saveSettings() }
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
            let sorted = group.sorted { $0.id < $1.id }
            new.append(MixerApp(
                id: key, name: sorted[0].name, processes: sorted.map(\.id),
                playing: playing, recording: group.contains(where: \.recording), processPIDs: sorted.map(\.pid)))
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

    func cachedIcon(for app: MixerApp) -> NSImage? { icons[app.id] }

    /// Loading the application icon can involve Launch Services and disk I/O.
    func loadIcon(for app: MixerApp) async -> NSImage? {
        if let cached = icons[app.id] { return cached }
        guard let id = app.processes.first, let entry = processes[id], let owner = entry.app else { return nil }
        let small = await Task.detached(priority: .utility) { Self.smallIcon(owner) }.value
        guard processes[id] === entry else { return nil }
        icons[app.id] = small
        return small
    }

    private nonisolated static func smallIcon(_ app: NSRunningApplication) -> NSImage? {
        guard let full = app.icon,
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
            self.updateMixer(retryFailed: true)
            self.recheckActivity()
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
        deviceScan?.cancel()
        processScan?.cancel()
        checkID = nil
        if let pendingSave {
            pendingSave.cancel()
            saveSettings()
        }
        mixer.shutDown()
    }
}
