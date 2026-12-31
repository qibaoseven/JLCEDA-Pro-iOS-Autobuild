import Foundation
import Combine
import SwiftEDACore

/// 版本历史：每次保存/关键修改前自动留下的工程快照（Documents/Versions/*.swifteda）。
/// 与 AI 备份（BackupStore，发消息前自动备份、默认保留 7 天）互补：版本历史面向撤销历史与跨天回溯，默认保留 30 天 / 最多 80 份。
@MainActor
final class VersionStore: ObservableObject {
    static let shared = VersionStore()

    struct Snapshot: Identifiable, Equatable {
        let id: String
        let url: URL
        let createdAt: Date
        let projectName: String
        let components: Int
        let tracks: Int
        let sizeBytes: Int
        var displayName: String { projectName }
    }

    @Published private(set) var snapshots: [Snapshot] = []
    @Published private(set) var lastError: String?

    private let fm = FileManager.default
    private let retentionDays = 30
    private let maxCount = 80

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f
    }()

    var directory: URL {
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Versions", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    init() {
        reload()
    }

    private func sanitize(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = s.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "_" }
        let out = String(scalars)
        return out.isEmpty ? "project" : String(out.prefix(40))
    }

    func snapshot(_ design: Design, projectName: String) {
        let stem = sanitize(projectName.isEmpty ? design.name : projectName)
        let name = "\(stem)-\(Self.formatter.string(from: Date())).swifteda"
        let url = directory.appendingPathComponent(name)
        do {
            let data = try DesignCodec.encode(design)
            try data.write(to: url, options: .atomic)
            prune()
            reload()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func reload() {
        let urls = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var list: [Snapshot] = []
        for url in urls where url.pathExtension == DesignCodec.fileExtension {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let date = values?.contentModificationDate ?? Date.distantPast
            let size = values?.fileSize ?? 0
            let stem = url.deletingPathExtension().lastPathComponent
            let parts = stem.split(separator: "-")
            let project = parts.count > 3 ? parts.dropLast(3).joined(separator: "-") : stem
            var comps = 0
            var tracks = 0
            if let data = try? Data(contentsOf: url), let d = try? DesignCodec.decode(data) {
                comps = d.components.count
                tracks = d.tracks.count
            }
            list.append(Snapshot(id: url.lastPathComponent, url: url, createdAt: date, projectName: String(project), components: comps, tracks: tracks, sizeBytes: size))
        }
        snapshots = list.sorted { $0.createdAt > $1.createdAt }
    }

    func load(_ snap: Snapshot) -> Design? {
        guard let data = try? Data(contentsOf: snap.url) else { return nil }
        return try? DesignCodec.decode(data)
    }

    func delete(_ snap: Snapshot) {
        try? fm.removeItem(at: snap.url)
        reload()
    }

    func deleteAll() {
        for s in snapshots { try? fm.removeItem(at: s.url) }
        reload()
    }

    func prune() {
        let cutoff = Date().addingTimeInterval(-Double(retentionDays) * 86_400)
        let urls = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        var items: [(URL, Date)] = []
        for url in urls where url.pathExtension == DesignCodec.fileExtension {
            let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            if d < cutoff {
                try? fm.removeItem(at: url)
            } else {
                items.append((url, d))
            }
        }
        items.sort { $0.1 > $1.1 }
        if items.count > maxCount {
            for (url, _) in items.dropFirst(maxCount) { try? fm.removeItem(at: url) }
        }
    }
}
