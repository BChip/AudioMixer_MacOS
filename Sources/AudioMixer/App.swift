import ServiceManagement
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private lazy var model = AudioModel()
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var panel = MenuPanel()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if Snapshot.runIfRequested() { return }
        #endif
        #if LOCAL_INSTALL
        importLegacySettings()
        #endif
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(toggleMenu)
        button.sendAction(on: .leftMouseDown)
        button.image = NSImage(systemSymbolName: "slider.vertical.3", accessibilityDescription: "Audio Mixer")
        button.toolTip = "Audio Mixer"
        _ = model // Restore existing routes even when launched as a login item.
        if !UserDefaults.standard.bool(forKey: "hasOpenedMixer") {
            UserDefaults.standard.set(true, forKey: "hasOpenedMixer")
            DispatchQueue.main.async { [weak self] in self?.showMixer() }
        } else {
            // Pay the initial SwiftUI layout cost once, outside the status-item click.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.panel.isVisible, let button = self.item.button else { return }
                self.panel.prepare(self.model, below: button)
            }
        }
    }

    // Opening the app in Finder again should reveal a menu bar app, even without a Dock icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMixer()
        return true
    }

    private func showMixer() {
        guard let button = item.button, !panel.isVisible else { return }
        panel.show(model, below: button)
    }

    @objc private func toggleMenu(_ button: NSStatusBarButton) {
        if panel.isVisible { panel.orderOut(nil) } else { showMixer() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        #if DEBUG
        if Snapshot.requested { return }
        #endif
        model.shutDown()
    }

    #if LOCAL_INSTALL
    // The local installer can hand off the old mix through stdin without giving the
    // sandbox access to another bundle's preferences or exposing values in argv.
    private func importLegacySettings() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "hasOpenedMixer") else { return }
        if CommandLine.arguments.contains("--restore-login") {
            do { try SMAppService.mainApp.register() }
            catch { NSLog("Couldn't restore Open at Login: \(error)") }
        }
        guard CommandLine.arguments.contains("--restore-mix"),
              defaults.data(forKey: "mixSettings") == nil,
              let data = try? FileHandle.standardInput.read(upToCount: 1_048_576),
              let mix = try? JSONDecoder().decode([String: MixSetting].self, from: data),
              mix.values.allSatisfy({ (0...1).contains($0.volume) }) else { return }
        defaults.set(data, forKey: "mixSettings")
    }
    #endif
}

private final class MenuPanel: NSPanel {
    private weak var button: NSStatusBarButton?
    private var bounds = NSRect.zero
    private var top: CGFloat = 0
    private var center: CGFloat = 0
    private var heightLimit: CGFloat?
    private let options = MenuOptions()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        level = .popUpMenu
        animationBehavior = .none
        collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }

    override func orderOut(_ sender: Any?) {
        button?.highlight(false)
        options.dismiss()
        super.orderOut(sender)
    }

    // The status item can move between screens and spaces while the panel is hidden.
    @discardableResult
    func prepare(_ model: AudioModel, below button: NSStatusBarButton) -> Bool {
        guard let anchor = button.window, let screen = anchor.screen ?? NSScreen.main else { return false }
        self.button = button
        bounds = screen.visibleFrame.insetBy(dx: 6, dy: 4)
        top = min(bounds.maxY, anchor.frame.minY - 4)
        center = anchor.frame.midX
        let limit = top - bounds.minY
        guard limit > 0 else { return false }
        if heightLimit != limit {
            heightLimit = limit
            let host = NSHostingView(rootView: MenuView(model: model, availableHeight: limit, options: options)
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak self] in self?.fit($0) })
            host.sizingOptions = [.intrinsicContentSize]
            fit(host.fittingSize)
            contentView = host
        } else {
            fit(frame.size)
        }
        return true
    }

    private func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let left = min(max(bounds.minX, center - size.width / 2), bounds.maxX - size.width)
        let rect = NSRect(x: left, y: top - size.height, width: size.width, height: size.height)
        if frame != rect { setFrame(rect, display: isVisible) }
    }

    func show(_ model: AudioModel, below button: NSStatusBarButton) {
        guard prepare(model, below: button) else { return }
        button.highlight(true)
        makeKeyAndOrderFront(nil)
        options.refreshLoginStatus()
        model.recheckActivity()
    }
}
