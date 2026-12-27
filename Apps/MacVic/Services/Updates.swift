import Sparkle

/// Sparkle's updates. Only release builds carry the public key
/// (scripts/release.sh adds it); others don't check.
@MainActor
final class Updates {
    static let shared = Updates()
    private let controller: SPUStandardUpdaterController?

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        let set = info["SUFeedURL"] != nil && info["SUPublicEDKey"] != nil && !AppSettings.isSelfTest
        controller = set ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil) : nil
    }
    var isAvailable: Bool { controller != nil }
    func check() { controller?.checkForUpdates(nil) }
}
