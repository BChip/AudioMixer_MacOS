import AudioToolbox
import CoreAudio
import Foundation

/// Thin typed wrappers over the Core Audio property API.
enum HAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func get<T: BitwiseCopyable>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var addr = addr
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// Lists can change between the size and data calls. A failed read isn't an empty list.
    static func getIDs(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> [AudioObjectID]? {
        var addr = addr
        let stride = UInt32(MemoryLayout<AudioObjectID>.stride)
        for _ in 0..<2 {
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr,
                  size.isMultiple(of: stride) else { continue }
            if size == 0 { return [] }
            var ids = [AudioObjectID](repeating: 0, count: Int(size / stride))
            if AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &ids) == noErr,
               size.isMultiple(of: stride), size / stride <= ids.count {
                ids.removeLast(ids.count - Int(size / stride))
                return ids
            }
        }
        return nil
    }

    static func getString(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> String? {
        var addr = addr
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    @discardableResult
    static func set<T: BitwiseCopyable>(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var addr = addr
        var value = value
        return AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    static func isSettable(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
        var addr = addr
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(id, &addr)
            && AudioObjectIsPropertySettable(id, &addr, &settable) == noErr
            && settable.boolValue
    }
}

/// Listens to one property on the main queue until released.
final class PropertyListener {
    private let id: AudioObjectID
    private var addr: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock

    init(_ id: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ handler: @escaping @MainActor () -> Void) {
        self.id = id
        self.addr = addr
        self.block = { _, _ in MainActor.assumeIsolated { handler() } }
        AudioObjectAddPropertyListenerBlock(id, &self.addr, .main, block)
    }

    deinit { AudioObjectRemovePropertyListenerBlock(id, &addr, .main, block) }
}

enum Direction {
    case output, input

    var scope: AudioObjectPropertyScope {
        self == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
    }
    var defaultSelector: AudioObjectPropertySelector {
        self == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
    }
}

struct AudioDevice: Identifiable, Hashable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transport: UInt32

    /// Devices the user can pick as the system default for this direction.
    static func all(_ ids: [AudioObjectID], _ direction: Direction) -> [AudioDevice] {
        ids.compactMap { id in
            guard HAL.getIDs(id, HAL.address(kAudioDevicePropertyStreams, direction.scope))?.isEmpty == false,
                  HAL.get(id, HAL.address(kAudioDevicePropertyDeviceCanBeDefaultDevice, direction.scope), UInt32(0)) == 1,
                  HAL.get(id, HAL.address(kAudioDevicePropertyIsHidden), UInt32(0)) != 1,
                  let uid = HAL.getString(id, HAL.address(kAudioDevicePropertyDeviceUID)),
                  !uid.hasPrefix(AppTap.uidPrefix)
            else { return nil }
            return AudioDevice(
                id: id, uid: uid,
                name: HAL.getString(id, HAL.address(kAudioObjectPropertyName)) ?? uid,
                transport: HAL.get(id, HAL.address(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func symbol(_ direction: Direction) -> String {
        let n = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if n.contains("airpods") { return "airpods" }
        if ["headphone", "headset", "arctis", "buds"].contains(where: n.contains) {
            return direction == .input ? "headset" : "headphones"
        }
        if n.contains("display") || n.contains("xdr") { return "display" }
        if n.contains("macbook") { return "laptopcomputer" }
        // MOTU's interface can advertise itself simply as "M4" in either direction.
        let words = n.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.first == "m4" || (words.contains("motu") && words.contains("m4")) {
            return "hifireceiver"
        }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplay.audio"
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual: return "square.stack.3d.up"
        default: return direction == .input ? "mic" : "hifispeaker"
        }
    }

    func volumeAddresses(_ d: Direction) -> [AudioObjectPropertyAddress] {
        let main = HAL.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, d.scope)
        if HAL.isSettable(id, main) { return [main] }
        return (0...2).map { HAL.address(kAudioDevicePropertyVolumeScalar, d.scope, $0) }
            .filter { HAL.isSettable(id, $0) }
    }
}
