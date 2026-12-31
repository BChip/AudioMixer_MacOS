import AppKit

/// Preferences follow the app, while each live tap tracks its own process IDs.
struct ProcessIdentity {
    let key: String
    let name: String
    let legacyKeys: [String]

    init?(app: NSRunningApplication?, halID: String?, halName: @autoclosure () -> String?) {
        self.init(bundleID: app?.bundleIdentifier, halID: halID,
                  label: Self.nonempty(app?.localizedName) ?? halName(),
                  isRegular: app?.activationPolicy == .regular)
    }

    init?(bundleID: String?, halID: String?, label: String?, isRegular: Bool) {
        let label = Self.nonempty(label)
        let id = Self.nonempty(bundleID) ?? Self.nonempty(halID)
        guard let original = id ?? label else { return nil }

        // The host may not yet be registered with AppKit when a helper starts.
        // Never strip a component from a standalone, regular app's identifier.
        let host = isRegular ? nil : id.flatMap(AppOwner.hostIdentifier)
        let godot = "org.godotengine.godot"
        // Keep distinct bundle IDs for exported games, even those named Godot.
        let key = host ?? (original == "Godot" ? godot : original)
        self.key = key
        name = label ?? (key == godot ? "Godot" : key)

        var aliases = key == godot ? ["Godot"] : []
        if let id, host != nil { aliases.append(id) }
        if let halID, halID != id, AppOwner.hostIdentifier(for: halID) == key {
            aliases.append(halID)
        }
        legacyKeys = aliases
    }

    /// Retire old aliases even if a newer setting wins. Otherwise setting the
    /// app back to 100% could resurrect a stale mix on the next launch.
    func migrateSettings(_ settings: inout [String: MixSetting]) -> Bool {
        var changed = false
        for alias in legacyKeys {
            guard let old = settings.removeValue(forKey: alias) else { continue }
            if settings[key] == nil { settings[key] = old }
            changed = true
        }
        return changed
    }

    private static func nonempty(_ value: String?) -> String? {
        value.flatMap { $0.isEmpty ? nil : $0 }
    }
}
