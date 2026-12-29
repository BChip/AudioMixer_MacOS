#if DEBUG
import CoreAudio
import SwiftUI
import UniformTypeIdentifiers

/// Capture the real menu with fixtures. Never query running apps, audio devices or saved routes.
@MainActor
enum Snapshot {
    private final class PreviewWindow: NSPanel {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    static var requested: Bool { CommandLine.arguments.contains("--snapshots") }

    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshots"), i + 1 < args.count else { return false }
        let folder = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        Task {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await render(in: folder, dark: false, animate: args.contains("--gif"))
                try await render(in: folder, dark: true, animate: false)
                if args.contains("--check-layout") {
                    try await render(in: folder, dark: true, animate: false, height: 720)
                    try await render(in: folder, dark: false, animate: false, height: 480)
                    for height: CGFloat in [480, 720, 1080] {
                        try await render(in: folder, dark: height == 720, animate: false, height: height, counts: (64, 64))
                        try await render(in: folder, dark: height == 720, animate: false, height: height, counts: (1, 40))
                    }
                }
                NSApp.terminate(nil)
            } catch {
                fatalError("Snapshot failed: \(error)")
            }
        }
        return true
    }

    private static func render(in folder: URL, dark: Bool, animate: Bool, height: CGFloat? = nil,
                               counts: (outputs: Int, inputs: Int)? = nil) async throws {
        let model = AudioModel(preview: true)
        let speakers = AudioDevice(id: 1, uid: "mac", name: "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn)
        let phones = AudioDevice(id: 2, uid: "usb", name: "USB Headphones", transport: kAudioDeviceTransportTypeUSB)
        let mic = AudioDevice(id: 3, uid: "mic", name: "MacBook Pro Microphone", transport: kAudioDeviceTransportTypeBuiltIn)
        let interface = AudioDevice(id: 4, uid: "interface", name: "M4", transport: kAudioDeviceTransportTypeUSB)
        let display = AudioDevice(id: 5, uid: "display", name: "Studio Display", transport: kAudioDeviceTransportTypeDisplayPort)
        model.output.previewData(devices: [speakers, display, phones], current: speakers, volume: 0.64, muted: false)
        model.input.previewData(devices: [interface, mic], current: mic, volume: 0.78, muted: false)
        let names = ["Music", "Safari", "FaceTime", "Podcasts"]
        let apps = names.enumerated().map { index, name in
            MixerApp(id: name, name: name, processes: [], playing: index < 2, recording: false)
        }
        let icons = Dictionary(uniqueKeysWithValues: names.map { name in
            let path = (name == "Safari" ? "/Applications/" : "/System/Applications/") + name + ".app"
            return (name, NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path))
        })
        model.previewData(apps: apps, settings: [
            "Music": MixSetting(volume: 0.36, outputUID: dark ? phones.uid : nil),
            "Safari": MixSetting(volume: 0.82),
            "FaceTime": MixSetting(outputUID: phones.uid),
            "Podcasts": MixSetting(volume: 0.5, muted: true)
        ], icons: icons, permission: .granted)
        if let counts {
            func devices(_ kind: String, count: Int, offset: UInt32) -> [AudioDevice] {
                (1...count).map { i in
                    AudioDevice(id: offset + UInt32(i), uid: "\(kind)-\(i)", name: "Studio \(kind) \(i)",
                                transport: kAudioDeviceTransportTypeUSB)
                }
            }
            let outputs = devices("Output", count: counts.outputs, offset: 100)
            let inputs = devices("Input", count: counts.inputs, offset: 200)
            model.output.previewData(devices: outputs, current: outputs[0], volume: 0.64, muted: false)
            model.input.previewData(devices: inputs, current: inputs[inputs.count - 1], volume: 0.78, muted: false)
            let manyApps = (1...100).map { i in
                MixerApp(id: "app-\(i)", name: "App \(i)", processes: [], playing: false, recording: false)
            }
            model.previewData(apps: manyApps, settings: [:], icons: [:], permission: .granted)
        } else if let height {
            let headset = AudioDevice(id: 6, uid: "headset", name: "USB Headset", transport: kAudioDeviceTransportTypeUSB)
            model.output.previewData(devices: [phones, speakers, display], current: phones, volume: nil, muted: nil)
            model.input.previewData(devices: [headset, mic, display], current: headset, volume: 1, muted: false)
            let more = (1...30).map { i in
                MixerApp(id: "app-\(i)", name: "App \(i)", processes: [], playing: false, recording: false)
            }
            model.previewData(apps: apps + more, settings: model.settings, icons: icons,
                              permission: height < 600 ? .notAsked : .granted)
        }

        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        let host = NSHostingView(rootView: MenuView(model: model, availableHeight: height ?? 800)
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.controlActiveState, .key))
        let window = PreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 620),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = appearance
        window.contentView = host
        window.setContentSize(host.fittingSize)
        try await Task.sleep(for: .milliseconds(300))
        func capture(scale: CGFloat = 2) -> NSBitmapImageRep {
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let size = host.bounds.size
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.size = size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return bitmap
        }
        func save(_ name: String) throws {
            try capture(scale: 3).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
        }
        if let height {
            let prefix = (counts.map { "stress-\($0.outputs)-\($0.inputs)" } ?? "check") + "-\(Int(height))"
            try save("\(prefix).png")
            precondition(host.bounds.width == 320 && host.bounds.height <= height, "Panel exceeds available space")
            if counts != nil {
                func scrollViews(in view: NSView) -> [NSScrollView] {
                    if let scroll = view as? NSScrollView { return [scroll] }
                    return view.subviews.flatMap(scrollViews)
                }
                let panes = scrollViews(in: host).sorted {
                    host.convert($0.bounds, from: $0).minY < host.convert($1.bounds, from: $1).minY
                }
                precondition(panes.count == 3, "Each list should scroll independently")
                print(prefix, host.bounds.size, panes.map { $0.documentVisibleRect.height })
                precondition(panes[1].documentVisibleRect.maxY >= panes[1].documentView!.bounds.maxY - 1, "Current input hidden")
                precondition(panes[2].documentVisibleRect.height >= (height < 720 ? 125 : 280), "Apps lost space")
                for i in panes.indices {
                    let pane = panes[i]
                    guard let document = pane.documentView else { continue }
                    if pane.documentVisibleRect.height >= document.bounds.height { continue }
                    let before = panes.map(\.documentVisibleRect)
                    // Lazy stacks refine their estimated content size when the last items first appear.
                    for end in [false, true, true] {
                        let y = end ? document.bounds.height - pane.documentVisibleRect.height : 0
                        document.scroll(NSPoint(x: 0, y: y))
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    precondition(abs(pane.documentVisibleRect.maxY - document.bounds.maxY) <= 1, "Cannot reach last row")
                    for j in panes.indices where i != j {
                        precondition(before[j] == panes[j].documentVisibleRect, "Scrolling moved another list")
                    }
                }
                try save("\(prefix)-end.png")
            }
        } else {
            try save(dark ? "dark.png" : "light.png")
        }
        if animate {
            let ramp: [Double] = (0...16).map { 0.36 + 0.0275 * Double($0) }
            let frames = ramp + [0.8, 0.8, 0.8] + ramp.dropLast().reversed()
            let gif = CGImageDestinationCreateWithURL(folder.appendingPathComponent("mix.gif") as CFURL,
                UTType.gif.identifier as CFString, frames.count, nil)!
            CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for (i, level) in frames.enumerated() {
                model.update("Music") { $0.volume = Float(level) }
                model.update("Safari") { $0.muted = (17...18).contains(i) }
                if i == 18 { model.update("Music") { $0.outputUID = phones.uid } }
                if i == frames.count - 1 { model.update("Music") { $0.outputUID = nil } }
                try await Task.sleep(for: .milliseconds(40))
                let delay = [0, 16, 17, 18, 19, frames.count - 2].contains(i) ? 1.1 : 0.07
                CGImageDestinationAddImage(gif, capture().cgImage!, [
                    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]
                ] as CFDictionary)
            }
            precondition(CGImageDestinationFinalize(gif))
        }
        window.contentView = nil
    }
}
#endif
