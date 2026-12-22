import Foundation
import Combine
import SwiftEDACore

/// 一份 PCB 备份。
struct BackupItem: Identifiable, Equatable {
    let id: String          // 文件名
    let url: URL
    let createdAt: Date
    let reason: String      // ai / manual / ...
    let designName: String
    let componentCount: Int
    let trackCount: Int
    let sizeBytes: Int
}

/// 本地备份仓库：Documents/Backups/*.swifteda
/// - AI 每次发消息前自动备份（防止误操作 / AI 改坏）
/// - 按保留天数自动清理（默认 7 天）
@MainActor
final class BackupStore: ObservableObject {
    static let shared = BackupStore()

    @Published private(set) var backups: [BackupItem] = []
    @Published private(set) var lastError: String?

    private let fm = FileManager.default
    private static let stampFormat = "yyyyMMdd-HHmmss"

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = stampFormat
        return f
    }()

    var directory: URL {
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Backups", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    init() {
        reload()
    }

    func reload() {
        let urls = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var items: [BackupItem] = []
        for url in urls where url.pathExtension == DesignCodec.fileExtension {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let created = Self.dateFromStamp(name) ?? values?.contentModificationDate ?? Date.distantPast
            let reason = Self.reasonFromName(name)
            let (designName, comps, tracks) = Self.peek(url) ?? (name, 0, 0)
            items.append(BackupItem(
                id: name,
                url: url,
                createdAt: created,
                reason: reason,
                designName: designName,
                componentCount: comps,
                trackCount: tracks,
                sizeBytes: values?.fileSize ?? 0
            ))
        }
        backups = items.sorted { $0.createdAt > $1.createdAt }
    }

    /// 新建一份备份，返回生成的条目（失败返回 nil）。
    @discardableResult
    func createBackup(of design: Design, reason: String = "manual") -> BackupItem? {
        let stamp = Self.formatter.string(from: Date())
        let safeReason = reason.isEmpty ? "manual" : reason
        let fileName = "\(stamp)-\(safeReason)-\(DesignCodec.fileName(for: design.name))"
        let url = directory.appendingPathComponent(fileName)
        do {
            let data = try DesignCodec.encode(design)
            try data.write(to: url, options: .atomic)
            reload()
            return backups.first { $0.id == fileName }
        } catch {
            lastError = "备份失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// 清理超过保留天数的备份，返回删除数量。
    @discardableResult
    func prune(retentionDays: Int = 7) -> Int {
        let days = max(1, retentionDays)
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        var removed = 0
        for item in backups where item.createdAt < cutoff {
            do {
                try fm.removeItem(at: item.url)
                removed += 1
            } catch {
                lastError = "清理备份失败：\(error.localizedDescription)"
            }
        }
        if removed > 0 { reload() }
        return removed
    }

    func delete(_ item: BackupItem) {
        do {
            try fm.removeItem(at: item.url)
            reload()
        } catch {
            lastError = "删除备份失败：\(error.localizedDescription)"
        }
    }

    func removeAll() {
        for item in backups {
            try? fm.removeItem(at: item.url)
        }
        reload()
    }

    /// 读取备份里的工程（不改变文件）。
    func load(_ item: BackupItem) -> Design? {
        guard let data = try? Data(contentsOf: item.url) else { return nil }
        return try? DesignCodec.decode(data)
    }

    // MARK: Parsing helpers

    private static func dateFromStamp(_ fileName: String) -> Date? {
        guard fileName.count >= 15 else { return nil }
        let stamp = String(fileName.prefix(15))
        return formatter.date(from: stamp)
    }

    private static func reasonFromName(_ fileName: String) -> String {
        // 格式: yyyyMMdd-HHmmss-reason-name.swifteda
        guard fileName.count > 16 else { return "manual" }
        let rest = fileName.dropFirst(16)
        if let dash = rest.firstIndex(of: "-") {
            return String(rest[rest.startIndex..<dash])
        }
        return String(rest.replacingOccurrences(of: "." + DesignCodec.fileExtension, with: ""))
    }

    /// 只解码出列表展示需要的少量字段。
    private static func peek(_ url: URL) -> (String, Int, Int)? {
        guard let data = try? Data(contentsOf: url), let design = try? DesignCodec.decode(data) else { return nil }
        return (design.name, design.components.count, design.tracks.count)
    }
}