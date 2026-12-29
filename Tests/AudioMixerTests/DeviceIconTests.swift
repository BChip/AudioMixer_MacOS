import AppKit
import CoreAudio
import Testing
@testable import AudioMixer

struct DeviceIconTests {
    @Test(arguments: [
        ("Arctis Nova Elite", "headphones", "headset"),
        ("MacBook Pro Speakers", "laptopcomputer", "laptopcomputer"),
        ("MacBook Pro Microphone", "laptopcomputer", "laptopcomputer"),
        ("Studio Display XDR Speakers", "display", "display"),
        ("Studio Display Microphone", "display", "display"),
        ("M4", "hifireceiver", "hifireceiver"),
        ("MOTU M4", "hifireceiver", "hifireceiver"),
        ("M4 (USB)", "hifireceiver", "hifireceiver"),
        ("M40", "hifispeaker", "mic"),
        ("MacBook Pro M4", "laptopcomputer", "laptopcomputer")
    ])
    func deviceSymbols(name: String, output: String, input: String) {
        let device = AudioDevice(id: 1, uid: "test", name: name, transport: kAudioDeviceTransportTypeUSB)
        #expect(device.symbol(.output) == output)
        #expect(device.symbol(.input) == input)
    }

    @MainActor @Test func mixerSymbolsAreAvailable() {
        for name in ["slider.vertical.3", "headphones", "headset", "laptopcomputer", "display", "hifireceiver"] {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil)
        }
    }
}
