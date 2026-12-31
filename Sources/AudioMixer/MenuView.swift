import ServiceManagement
import SwiftUI

@MainActor @Observable
final class MenuOptions {
    var resetConfirmation = false
    private(set) var loginMessage: String?
    private(set) var loginStatus: SMAppService.Status?
    @ObservationIgnored private var loginQuery: Task<Void, Never>?

    func dismiss() {
        if resetConfirmation { resetConfirmation = false }
        if loginMessage != nil { loginMessage = nil }
    }

    func refreshLoginStatus() {
        loginQuery?.cancel()
        loginQuery = Task { [weak self] in
            let status = await Task.detached(priority: .utility) { SMAppService.mainApp.status }.value
            guard !Task.isCancelled else { return }
            self?.loginStatus = status
        }
    }

    func setLogin(_ enable: Bool) {
        loginQuery?.cancel()
        loginMessage = nil
        do {
            if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginMessage = "Couldn’t change Open at Login. Check Login Items in System Settings."
        }
        loginStatus = SMAppService.mainApp.status
        if loginStatus == .requiresApproval {
            loginMessage = "Allow Audio Mixer in Login Items to open it automatically."
        }
    }
}

struct MenuView: View {
    let model: AudioModel
    var availableHeight: CGFloat = 800
    var options = MenuOptions()

    private var deviceHeightLimit: CGFloat {
        // Leave space for the title, separators and Apps heading. The device lists
        // share the remainder, yielding extra space when either list is short.
        let chrome: CGFloat = options.loginMessage == nil ? 92 : 166
        let appRoom = min(290, max(135, availableHeight - 420))
        return max(180, availableHeight - chrome - appRoom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Audio Mixer").font(.headline)
                Spacer()
                optionsMenu
            }
            if let loginMessage = options.loginMessage {
                Text(loginMessage).font(.callout).foregroundStyle(.secondary)
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }.controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 10) {
                DeviceSectionView(title: "Output", section: model.output)
                Divider()
                DeviceSectionView(title: "Input", section: model.input)
            }
            .frame(maxHeight: deviceHeightLimit)
            .layoutPriority(1)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(text: "Apps")
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if options.resetConfirmation { confirmReset }
                        if model.permission != .granted { AccessNotice(model: model) }
                        if model.apps.isEmpty && model.permission == .granted {
                            Text("Apps appear here when they use audio").font(.callout).foregroundStyle(.secondary)
                        }
                        LazyVStack(spacing: 6) {
                            ForEach(model.apps) { AppRow(app: $0, model: model) }
                        }
                        .disabled(model.permission != .granted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(options.resetConfirmation) // Show the prompt even when the list was scrolled down.
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 290)
            }
        }
        .padding(12)
        .frame(width: 320)
        .frame(maxHeight: availableHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.16), lineWidth: 0.5)
            .allowsHitTesting(false))
    }

    private var confirmReset: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Unmute all apps, restore full app volume and use the system output?")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel") { options.resetConfirmation = false }
                Button("Reset Mix", role: .destructive) {
                    model.resetMix()
                    options.resetConfirmation = false
                }
            }
        }
        .controlSize(.small)
        .padding(.bottom, 6)
    }

    private var optionsMenu: some View {
        Menu {
            Toggle("Open at Login", isOn: Binding(get: { options.loginStatus == .enabled }, set: options.setLogin))
                .disabled(options.loginStatus == nil)
            Button("Sound Settings…") { open("x-apple.systempreferences:com.apple.Sound-Settings.extension") }
            Button("Reset Mix…") { options.resetConfirmation = true }.disabled(model.settings.isEmpty)
            Divider()
            Button("Help") { open("https://github.com/BChip/AudioMixer_MacOS/blob/main/docs/SUPPORT.md") }
            Button("Privacy Policy") { open("https://github.com/BChip/AudioMixer_MacOS/blob/main/docs/PRIVACY.md") }
            #if DIRECT_DISTRIBUTION
            Button("View on GitHub") { open("https://github.com/BChip/AudioMixer_MacOS") }
            Button("Buy Me a Coffee") { open("https://buymeacoffee.com/bchip") }
            #endif
            Divider()
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            Text("Audio Mixer \(version)")
            Button("Quit Audio Mixer") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 16))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More options")
        .accessibilityLabel("Audio Mixer options")
    }
}

private struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }
}

private struct DeviceSectionView: View {
    let title: String
    let section: DeviceSection

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(text: title)
            if section.current != nil {
                HStack(spacing: 8) {
                    MuteButton(muted: section.muted ?? false,
                               on: section.direction == .output ? "speaker.wave.2.fill" : "mic.fill",
                               off: section.direction == .output ? "speaker.slash.fill" : "mic.slash.fill",
                               name: title) { section.setMuted(!(section.muted ?? false)) }
                        .disabled(section.muted == nil)
                    if let volume = section.volume {
                        LevelSlider(value: volume, label: "\(title) volume") { section.setVolume($0) }
                            .opacity(section.muted == true ? 0.5 : 1)
                    } else {
                        Text("Volume is set on the device itself").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if section.devices.isEmpty {
                Text("No devices").font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: DeviceRow.spacing) {
                            ForEach(section.devices) { device in
                                DeviceRow(device: device, direction: section.direction, selected: device == section.current) {
                                    section.select(device)
                                }
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: section.current?.id, initial: true) { _, id in
                        if let id { reader.scrollTo(id, anchor: .center) }
                    }
                }
                // A short device list leaves its unused height to the other list.
                .frame(maxHeight: CGFloat(section.devices.count) * (DeviceRow.height + DeviceRow.spacing) - DeviceRow.spacing)
            }
        }
    }
}

private struct DeviceRow: View {
    static let height: CGFloat = 32
    static let spacing: CGFloat = 4
    let device: AudioDevice
    let direction: Direction
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: device.symbol(direction))
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? Color.white : .primary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary)))
                Text(device.name).lineLimit(1).truncationMode(.middle).help(device.name)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .frame(height: Self.height)
            .background(RoundedRectangle(cornerRadius: 7).fill(.quaternary.opacity(hovering ? 0.7 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MuteButton: View {
    let muted: Bool
    let on: String
    let off: String
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: muted ? off : on)
                .foregroundStyle(muted ? Color.red : .secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(muted ? "Unmute" : "Mute")
        .accessibilityLabel(muted ? "Unmute \(name)" : "Mute \(name)")
    }
}

private struct LevelSlider: View {
    let value: Float
    let label: String
    let set: (Float) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Slider(value: Binding(get: { value }, set: set), in: 0...1)
                .tint(.accentColor)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel(label)
            Text("\(Int((value * 100).rounded()))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
    }
}

private struct AccessNotice: View {
    let model: AudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.permission {
            case .notAsked:
                Text("To mix apps, play some audio and allow System Audio Recording. Audio stays on this Mac and is never saved.")
                Button("Enable App Mixing…") { model.requestPermission() }
                    .buttonStyle(.borderedProminent)
            case .checking:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Play audio in another app to verify access.")
                }
            case .denied:
                Text("No audio detected. Play audio and try again. Check System Audio Recording in Privacy & Security if needed.")
                HStack {
                    Button("Try Again") { model.requestPermission() }
                    Button("Privacy Settings…") {
                        open("x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")
                    }
                }
            case .granted: EmptyView()
            }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AppIconView: View {
    let app: MixerApp
    let model: AudioModel
    @State private var loaded: NSImage?

    var body: some View {
        Group {
            if let icon = loaded ?? model.cachedIcon(for: app) {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "gearshape.fill").foregroundStyle(.secondary)
            }
        }
        .frame(width: 26, height: 26)
        .task(id: app.processPIDs) {
            guard let icon = await model.loadIcon(for: app), !Task.isCancelled else { return }
            loaded = icon
        }
    }
}

private struct AppRow: View {
    let app: MixerApp
    let model: AudioModel

    var body: some View {
        let setting = model.setting(app.id)
        HStack(spacing: 8) {
            AppIconView(app: app, model: model)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Text(app.name).font(.callout).lineLimit(1).help(app.name)
                    if app.playing {
                        Image(systemName: "waveform").font(.caption2).foregroundStyle(.green).help("Playing")
                    }
                    if app.recording {
                        Image(systemName: "mic.fill").font(.caption2).foregroundStyle(.orange).help("Using the microphone")
                    }
                    Spacer(minLength: 4)
                    outputMenu(setting)
                }
                HStack(spacing: 4) {
                    MuteButton(muted: setting.muted, on: "speaker.wave.2.fill", off: "speaker.slash.fill", name: app.name) {
                        model.update(app.id) { $0.muted.toggle() }
                    }
                    LevelSlider(value: setting.volume, label: "\(app.name) volume") { v in
                        model.update(app.id) { $0.setVolume(v) }
                    }
                    .opacity(setting.muted ? 0.5 : 1)
                }
                if let error = model.errors[app.id] {
                    Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.trailing, 4)
    }

    private func outputMenu(_ setting: MixSetting) -> some View {
        let routed = model.output.devices.first { $0.uid == setting.outputUID }
        let fallback = setting.outputUID != nil && routed == nil
        let title = routed?.name ?? "System Output"
        return Menu {
            Picker("Output", selection: Binding(
                get: { setting.outputUID },
                set: { uid in model.update(app.id) { $0.outputUID = uid } })) {
                Text("System Output").tag(String?.none)
                if let uid = setting.outputUID, fallback {
                    Text("Saved output disconnected").tag(String?.some(uid)).disabled(true)
                }
                Divider()
                ForEach(model.output.devices) { Text($0.name).tag(String?.some($0.uid)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if fallback {
                Label(title, systemImage: "exclamationmark.triangle")
            } else {
                Text(title).lineLimit(1).truncationMode(.middle)
            }
        }
        .modifier(RouteMenu())
        .frame(maxWidth: 130, alignment: .trailing)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Output for \(app.name)")
        .accessibilityValue(title)
        .help(fallback ? "Saved output disconnected. Using system output." : "Choose output for \(app.name)")
    }
}

private struct RouteMenu: ViewModifier {
    func body(content: Content) -> some View {
        ViewThatFits(in: .horizontal) {
            content.fixedSize()
            content
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
    }
}

@MainActor private func open(_ address: String) {
    if let url = URL(string: address) { NSWorkspace.shared.open(url) }
}
