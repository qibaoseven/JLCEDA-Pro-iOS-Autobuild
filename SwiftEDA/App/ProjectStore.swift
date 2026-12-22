import Foundation
import Combine
import SwiftEDACore

/// 工程列表条目。
struct ProjectItem: Identifiable, Equatable {
    let id: String
    let url: URL
    let name: String
    let modifiedAt: Date
    let componentCount: Int
    let trackCount: Int
    let boardSummary: String
}

/// 本地工程仓库：Documents/Projects/*.swifteda。
@MainActor
final class ProjectStore: ObservableObject {
    @Published var projects: [ProjectItem] = []
    @Published var lastError: String?

    private let fm = FileManager.default

    var directory: URL {
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Projects", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    init() {
        reload()
    }

    func reload() {
        var items: [ProjectItem] = []
        let urls = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        for url in urls where url.pathExtension == DesignCodec.fileExtension {
            guard let data = try? Data(contentsOf: url), let design = try? DesignCodec.decode(data) else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            items.append(ProjectItem(
                id: url.lastPathComponent,
                url: url,
                name: design.name,
                modifiedAt: values?.contentModificationDate ?? design.modifiedAt,
                componentCount: design.components.count,
                trackCount: design.tracks.count,
                boardSummary: "\(Int(design.board.width.rounded()))×\(Int(design.board.height.rounded())) mm"
            ))
        }
        projects = items.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    /// 用给定设计新建工程文件，返回保存后的 URL。
    func create(from design: Design) -> URL? {
        var d = design
        let now = Date()
        d.createdAt = now
        d.modifiedAt = now
        let url = uniqueURL(for: d.name)
        do {
            try DesignCodec.encode(d).write(to: url, options: .atomic)
            reload()
            return url
        } catch {
            lastError = "保存失败：\(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func save(_ design: Design, to url: URL) -> Bool {
        var d = design
        d.modifiedAt = Date()
        do {
            try DesignCodec.encode(d).write(to: url, options: .atomic)
            return true
        } catch {
            lastError = "保存失败：\(error.localizedDescription)"
            return false
        }
    }

    func delete(_ item: ProjectItem) {
        do {
            try fm.removeItem(at: item.url)
            reload()
        } catch {
            lastError = "删除失败：\(error.localizedDescription)"
        }
    }

    func rename(_ item: ProjectItem, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let data = try? Data(contentsOf: item.url), var design = try? DesignCodec.decode(data) else { return }
        design.name = trimmed
        design.modifiedAt = Date()
        do {
            try DesignCodec.encode(design).write(to: item.url, options: .atomic)
            reload()
        } catch {
            lastError = "重命名失败：\(error.localizedDescription)"
        }
    }

    private func uniqueURL(for name: String) -> URL {
        let fileName = DesignCodec.fileName(for: name)
        var url = directory.appendingPathComponent(fileName)
        var index = 2
        let ns = fileName as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        while fm.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(base)-\(index).\(ext)")
            index += 1
        }
        return url
    }
}