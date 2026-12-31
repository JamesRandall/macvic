import VicKit
import Foundation

/// The user's own ROMs: files that MacVic keeps a copy of, which the core knows by what's in them.
@MainActor
final class ROMs {
    static let shared = ROMs()
    enum Kind: String, CaseIterable, Identifiable {
        case system, characters, drive
        var id: Self { self }
        var title: String {
            switch self {
            case .system: "BASIC and KERNAL"
            case .characters: "Characters"
            case .drive: "1541 Disc Drive"
            }
        }
    }
    struct ROM: Identifiable, Equatable {
        /// The core's name for what it is: basic, kernal, basic and kernal, characters or drive.
        let url: URL, kind: String, name: String, known: Bool
        var id: String { url.lastPathComponent }
    }
    struct Report {
        struct Found: Identifiable { let id = UUID(); let name: String, origin: String, known: Bool, had: Bool }
        struct Rejected: Identifiable { let id = UUID(); let name: String, why: String }
        var found: [Found] = [], rejected: [Rejected] = []
        var summary: String {
            let new = found.filter { !$0.had }.count
            return new == 0 ? (found.isEmpty ? "No ROMs there" : "Nothing new there") : new == 1 ? "Added a ROM" : "Added \(new) ROMs"
        }
    }
    /// The choice that's MacVic's own.
    static let own = "own"

    var folder: URL { AppSettings.folder("ROMs") }
    private(set) var all: [ROM] = []

    init() { look() }
    func look() {
        all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }.compactMap { u in
            guard let r = try? Vic.command("rom", ["path": u.path]) as? [String: Any], r["valid"] as? Bool == true else { return nil }
            return ROM(url: u, kind: r["kind"] as? String ?? "", name: r["name"] as? String ?? "", known: r["known"] as? Bool ?? false)
        }
    }

    /// (To bring JSON from one thread to another.)
    private struct Answer: @unchecked Sendable { let value: [String: Any] }

    func add(_ urls: [URL]) async -> Report {
        let (paths, to) = (urls.map(\.path), folder.path)
        let r = await Task.detached(priority: .userInitiated) { Result { Answer(value: try Vic.command("add_roms", ["paths": paths, "folder": to]) as? [String: Any] ?? [:]) } }.value
        look()
        AppSettings.shared.romsNumber += 1
        switch r {
        case .failure(let e): return Report(rejected: [.init(name: "ROMs", why: e.localizedDescription)])
        case .success(let b):
            let list = { (n: String) in b.value[n] as? [[String: Any]] ?? [] }
            return Report(found: list("found").map { .init(name: $0["name"] as? String ?? "", origin: $0["origin"] as? String ?? "", known: $0["known"] as? Bool ?? false, had: $0["had"] as? Bool ?? false) },
                          rejected: list("rejected").map { .init(name: $0["name"] as? String ?? "", why: $0["why"] as? String ?? "") })
        }
    }
    func remove(_ r: ROM) throws {
        try Platform.trash(r.url)
        look()
        AppSettings.shared.romsNumber += 1
    }

    private func best(_ kind: String) -> ROM? { let l = all.filter { $0.kind == kind }; return l.first(where: \.known) ?? l.first }

    /// BASIC and the KERNAL lean on each other, so they're chosen as a pair, by the KERNAL.
    var systems: [ROM] { all.filter { $0.kind == "kernal" || $0.kind == "basic and kernal" } }
    func choices(_ k: Kind) -> [ROM] { k == .system ? systems : all.filter { $0.kind == k.rawValue } }
    private func with(_ r: ROM) -> [ROM] { r.kind == "kernal" ? [best("basic"), r].compactMap(\.self) : [r] }
    /// What there'd be of a sort, by its choice.
    func fitted(_ k: Kind) -> [ROM] {
        let choice = AppSettings.shared.roms[k.rawValue] ?? ""
        if choice == Self.own { return [] }
        if let r = choices(k).first(where: { $0.id == choice }) { return k == .system ? with(r) : [r] }
        switch k {
        case .system:
            // (One without the other's worse than neither.)
            if let r = best("kernal"), best("basic") != nil { return with(r) }
            return best("basic and kernal").map { [$0] } ?? []
        default: return best(k.rawValue).map { [$0] } ?? []
        }
    }
    var fitted: [ROM] { Kind.allCases.flatMap(fitted) }
    func summary(_ k: Kind) -> String {
        let l = fitted(k)
        if l.isEmpty { return k == .drive ? "none, so MacVic does the drive’s work" : "MacVic’s own" }
        return l.map(\.name).joined(separator: ", with ")
    }
}
