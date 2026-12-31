import Accelerate
import CoreAudio
import Foundation
import os
import Synchronization

let log = Logger(subsystem: "com.bchip.AudioMixer", category: "mixer")

/// What the mixer should do with one app's audio.
struct TapSpec: Equatable {
    var processes: [AudioObjectID]
    var device: AudioDevice
    var gain: Float
    /// Whether the app is currently producing sound.
    var playing: Bool
    var processPIDs: [pid_t] = []

    /// Reusing a tap across a process relaunch can leave it attached to a dead client.
    func canUpdateProcesses(from old: TapSpec) -> Bool {
        guard !old.processPIDs.isEmpty, !processPIDs.isEmpty else { return true }
        var shared = false
        for (id, pid) in zip(processes, processPIDs) {
            guard let index = old.processes.firstIndex(of: id) else { continue }
            guard old.processPIDs.indices.contains(index), old.processPIDs[index] == pid else { return false }
            shared = true
        }
        return shared
    }

    /// Even a silent mix needs a running IOProc to consume the tap. Muting at 100%
    /// on the default device starts from passthrough, with no existing IOProc.
    var activeOutputUID: String? { playing ? device.uid : nil }

    static func plan(apps: [MixerApp], settings: [String: MixSetting], outputs: [AudioDevice],
                     current: AudioDevice?, permission: CapturePermission.Status) -> [String: TapSpec] {
        // An empty plan also releases any existing muted taps if access was revoked.
        guard permission == .granted else { return [:] }
        var specs: [String: TapSpec] = [:]
        for app in apps {
            guard let setting = settings[app.id] else { continue }
            // Keep a disconnected route in preferences and follow the default until it returns.
            let routed = outputs.first { $0.uid == setting.outputUID }
            guard let device = routed ?? current, setting.gain != 1 || device != current else { continue }
            specs[app.id] = TapSpec(processes: app.processes, device: device,
                                    gain: setting.gain, playing: app.playing, processPIDs: app.processPIDs)
        }
        return specs
    }
}

/// State shared with the real-time audio thread. No locks, no allocation.
final class RenderState: Sendable {
    let gainBits = Atomic<UInt32>(0)
}

/// Takes over one app's audio: a tap silences the app's normal output, and a private aggregate
/// device replays the tapped audio at the chosen gain on the chosen device.
///
/// Once access is verified, keep the tap between tracks to avoid bursts at full volume.
/// Playback only runs while the app makes sound, so an idle app does not keep the Mac awake.
/// If Audio Mixer quits or crashes, macOS drops the tap and the app plays normally again.
/// Confined to the mixer queue.
final class AppTap {
    static let uidPrefix = "com.bchip.AudioMixer.tap."

    private let key: String
    private let queue: DispatchQueue
    private let render = RenderState()
    private var spec: TapSpec?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var tapUUID = ""
    private var tapDescription: CATapDescription?
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var stopWork: DispatchWorkItem?

    init(key: String, queue: DispatchQueue) {
        self.key = key
        self.queue = queue
    }

    /// Returns an error message, or nil on success.
    func apply(_ new: TapSpec, rebuildOutput: Bool) -> String? {
        render.gainBits.store(new.gain.bitPattern, ordering: .relaxed)
        let old = spec
        spec = new

        // Helpers come and go; editing the live tap avoids a gap in playback.
        let covered = tapID != kAudioObjectUnknown && old.map {
            new.canUpdateProcesses(from: $0) && ($0.processes == new.processes || updateProcesses(new.processes))
        } == true
        if !covered {
            // Create the replacement before dropping the old tap so the app stays covered.
            let desc = CATapDescription(stereoMixdownOfProcesses: new.processes)
            desc.name = "Audio Mixer"
            desc.isPrivate = true
            desc.muteBehavior = .muted
            var newTap = AudioObjectID(kAudioObjectUnknown)
            let err = AudioHardwareCreateProcessTap(desc, &newTap)
            guard err == noErr else { return fail("create tap", err) }
            destroyOutput()
            if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
            tapID = newTap
            tapUUID = desc.uuid.uuidString
            tapDescription = desc
        } else if old?.device.id != new.device.id || old?.device.uid != new.device.uid || rebuildOutput {
            destroyOutput()
        }

        if let deviceUID = new.activeOutputUID {
            stopWork?.cancel()
            stopWork = nil
            if procID == nil { return startOutput(deviceUID: deviceUID) }
        } else if procID != nil && stopWork == nil {
            // Let the tail play out before stopping.
            let work = DispatchWorkItem { [weak self] in self?.destroyOutput() }
            stopWork = work
            queue.asyncAfter(deadline: .now() + 1, execute: work)
        }
        return nil
    }

    private func updateProcesses(_ processes: [AudioObjectID]) -> Bool {
        guard var desc = tapDescription else { return false }
        desc.processes = processes
        var addr = HAL.address(kAudioTapPropertyDescription)
        let err = withUnsafePointer(to: &desc) {
            AudioObjectSetPropertyData(tapID, &addr, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), $0)
        }
        log.info("\(self.key, privacy: .private): now \(processes.count) processes (\(err))")
        return err == noErr
    }

    func tearDown() {
        destroyOutput()
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        tapDescription = nil
        spec = nil
    }

    private func fail(_ step: String, _ err: OSStatus) -> String {
        log.error("\(self.key, privacy: .private): \(step, privacy: .public) failed (\(err))")
        tearDown() // hand the app's audio back rather than leaving it silent
        return "Could not \(step) (error \(err))"
    }

    private func startOutput(deviceUID: String) -> String? {
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Audio Mixer",
            kAudioAggregateDeviceUIDKey: Self.uidPrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: deviceUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: deviceUID]],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: tapUUID, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        var err = AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregateID)
        guard err == noErr else { return fail("open output device", err) }

        // The preferred stereo pair, 1-based. Matters for multichannel interfaces and displays.
        let pair = HAL.get(
            aggregateID,
            HAL.address(kAudioDevicePropertyPreferredChannelsForStereo, kAudioObjectPropertyScopeOutput),
            (UInt32(1), UInt32(2))) ?? (1, 2)
        let proc = makeRenderProc(render, left: max(Int(pair.0) - 1, 0), right: max(Int(pair.1) - 1, 0))
        err = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil, proc)
        guard err == noErr, let procID else { return fail("create audio callback", err) }

        err = disableHardwareInputs(procID)
        guard err == noErr else { return fail("isolate app audio", err) }
        err = AudioDeviceStart(aggregateID, procID)
        guard err == noErr else { return fail("start playback", err) }
        log.info("\(self.key, privacy: .private): playing on \(deviceUID, privacy: .private), channels \(pair.0)/\(pair.1)")
        return nil
    }

    /// An audio interface has inputs on the same device. Only the tap (the last input stream) is
    /// wanted; switching the rest off keeps the microphone out of it.
    private func disableHardwareInputs(_ procID: AudioDeviceIOProcID) -> OSStatus {
        guard HAL.getIDs(aggregateID, HAL.address(kAudioAggregateDevicePropertySubTapList))?.count == 1,
              let streams = HAL.getIDs(
                aggregateID, HAL.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput))?.count,
              streams > 0 else { return kAudioHardwareBadDeviceError }
        guard streams > 1 else { return noErr }
        let header = MemoryLayout<UnsafeRawPointer>.size
        let size = header + 4 + streams * 4
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(procID, to: UnsafeRawPointer.self), as: UnsafeRawPointer.self)
        raw.storeBytes(of: UInt32(streams), toByteOffset: header, as: UInt32.self)
        for i in 0..<streams {
            raw.storeBytes(of: i == streams - 1 ? 1 : 0, toByteOffset: header + 4 + i * 4, as: UInt32.self)
        }
        var addr = HAL.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        return AudioObjectSetPropertyData(aggregateID, &addr, 0, nil, UInt32(size), raw)
    }

    private func destroyOutput() {
        stopWork?.cancel()
        stopWork = nil
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
    }
}

/// Built outside any actor or queue context: this block runs on the real-time audio thread.
func makeRenderProc(_ state: RenderState, left: Int, right: Int) -> AudioDeviceIOBlock {
    // Only this IOProc accesses the previous gain. Each new output fades in from zero.
    nonisolated(unsafe) var previous: Float = 0
    return { _, input, _, output, _ in
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let tap = inputs.last, let raw = tap.mData, tap.mNumberChannels > 0 else { return }
        let src = raw.assumingMemoryBound(to: Float.self)
        let srcStride = Int(tap.mNumberChannels)
        let frames = Int(tap.mDataByteSize) / (MemoryLayout<Float>.size * srcStride)
        guard frames > 0 else { return }

        let start = previous
        var target = Float(bitPattern: state.gainBits.load(ordering: .relaxed))
        previous = target
        // Core Audio supplies zeroed output buffers, including unused channels.
        if start == 0 && target == 0 { return }
        let out = UnsafeMutableAudioBufferListPointer(output)
        if start == target, srcStride == 2, left == 0, right == 1,
           out.count == 1, out[0].mNumberChannels == 2, let data = out[0].mData {
            let n = min(frames, Int(out[0].mDataByteSize) / (2 * MemoryLayout<Float>.size))
            vDSP_vsmul(src, 1, &target, data.assumingMemoryBound(to: Float.self), 1, vDSP_Length(n * 2))
            return
        }

        let channels = out.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard channels > 0 else { return }
        let validPair = left != right && (0..<channels).contains(left) && (0..<channels).contains(right)
        let step = (target - start) / Float(frames)
        for side in 0..<2 {
            var channel = validPair ? (side == 0 ? left : right) : min(side, channels - 1)
            for b in out {
                let stride = Int(b.mNumberChannels)
                if channel >= stride { channel -= stride; continue }
                guard let data = b.mData else { break }
                let dst = data.assumingMemoryBound(to: Float.self)
                let n = min(frames, Int(b.mDataByteSize) / (MemoryLayout<Float>.size * stride))
                let srcChannel = min(side, srcStride - 1)
                var gain = start
                for f in 0..<n {
                    gain += step
                    dst[f * stride + channel] += src[f * srcStride + srcChannel] * gain * (channels == 1 ? 0.5 : 1)
                }
                break
            }
        }
    }
}

/// Reconciles the set of running taps with what the UI asks for. Work happens off the main thread
/// because opening audio devices can block.
final class Mixer {
    private let queue = DispatchQueue(label: "com.bchip.AudioMixer.mixer", qos: .userInitiated)
    private var taps: [String: AppTap] = [:]
    private var last: [String: TapSpec] = [:]
    private var errors: [String: String] = [:]

    func apply(_ specs: [String: TapSpec], rateChanged: AudioObjectID? = nil, retryFailed: Bool = false,
               completion: @escaping @MainActor ([String: String]) -> Void) {
        queue.async { [self] in
            guard rateChanged != nil || specs != last || (retryFailed && !errors.isEmpty) else { return }
            let previousErrors = errors
            for (key, tap) in taps where specs[key] == nil {
                tap.tearDown()
                taps[key] = nil
                errors[key] = nil
            }
            for (key, spec) in specs {
                let rebuild = spec.device.id == rateChanged
                // Creating aggregates also posts device-list changes. Only retry failures on
                // an explicit refresh or a change that affects this app.
                guard rebuild || spec != last[key] || (retryFailed && errors[key] != nil) else { continue }
                let tap = taps[key] ?? AppTap(key: key, queue: queue)
                taps[key] = tap
                errors[key] = tap.apply(spec, rebuildOutput: rebuild)
            }
            last = specs
            if previousErrors != errors {
                DispatchQueue.main.async { [errors] in completion(errors) }
            }
        }
    }

    func shutDown() {
        queue.sync {
            taps.values.forEach { $0.tearDown() }
            taps = [:]
            last = [:]
            errors = [:]
        }
    }
}

/// Core Audio prompts on first use. Even a denied tap may start successfully and return
/// zeroes. A short, unmuted check confirms signal before handing playback to the mixer.
/// There is no public preflight, so a quiet source is indistinguishable from a denial.
enum CapturePermission {
    enum Status { case granted, denied, notAsked, checking }

    private static let queue = DispatchQueue(label: "com.bchip.AudioMixer.access", qos: .userInitiated)

    static func request(_ done: @escaping @MainActor (Status) -> Void) {
        // Creating the IO proc can block until the user answers. Never block the UI
        // or the mixer's shutdown queue on this system dialog.
        queue.async {
            let result: Status = receivesAudio() ? .granted : .denied
            DispatchQueue.main.async { done(result) }
        }
    }

    private static func receivesAudio() -> Bool {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.name = "Audio Mixer Access Check"
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return false }
        defer { AudioHardwareDestroyProcessTap(tap) }

        // Tap only. No hardware inputs, microphone, or output device.
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: description.name,
            kAudioAggregateDeviceUIDKey: AppTap.uidPrefix + description.uuid.uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate) == noErr else { return false }
        defer { AudioHardwareDestroyAggregateDevice(aggregate) }

        let signal = SignalCheck()
        var id: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcIDWithBlock(&id, aggregate, nil, signal.callback) == noErr,
              let id else { return false }
        defer { AudioDeviceDestroyIOProcID(aggregate, id) }
        guard AudioDeviceStart(aggregate, id) == noErr else { return false }
        defer { AudioDeviceStop(aggregate, id) }

        for _ in 0..<200 {
            if signal.detected { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return signal.detected
    }
}

/// The real-time callback keeps only a single flag, never any audio samples.
final class SignalCheck: Sendable {
    private let heard = Atomic<Bool>(false)
    var detected: Bool { heard.load(ordering: .relaxed) }

    var callback: AudioDeviceIOBlock {
        { [self] _, input, _, _, _ in
            guard !detected else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let samples = data.assumingMemoryBound(to: Float.self)
                for i in 0..<(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size) {
                    if samples[i].isFinite && samples[i] != 0 {
                        heard.store(true, ordering: .relaxed)
                        return
                    }
                }
            }
        }
    }
}
