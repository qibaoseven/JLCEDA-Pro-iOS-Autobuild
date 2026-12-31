import Foundation

/// 剪贴板中保存的器件集合（复制/粘贴用，粘贴时自动分配新位号与新 ID）。
public struct ComponentClipboard: Codable, Equatable, Sendable {
    public var components: [Component]
    public init(components: [Component] = []) { self.components = components }
    public var isEmpty: Bool { components.isEmpty }
}

public enum AlignMode: String, Sendable, CaseIterable {
    case left, right, top, bottom, centerX, centerY

    public var title: String {
        switch self {
        case .left: return "左对齐"
        case .right: return "右对齐"
        case .top: return "顶对齐"
        case .bottom: return "底对齐"
        case .centerX: return "水平居中"
        case .centerY: return "垂直居中"
        }
    }
}

public enum DistributeAxis: String, Sendable {
    case horizontal, vertical
}

extension Design {

    /// 位号前缀：R1 → R，U12 → U，LED1 → LED。
    public static func referencePrefix(of reference: String) -> String {
        let prefix = String(reference.prefix(while: { !$0.isNumber }))
        return prefix.isEmpty ? "U" : prefix
    }

    /// 取出指定 ID 的器件副本（用于复制）。
    public func copyComponents(_ ids: [UUID]) -> [Component] {
        let set = Set(ids)
        return components.filter { set.contains($0.id) }
    }

    /// 粘贴一组器件：生成新 ID、新位号、按 offset 平移；返回新器件 ID。
    @discardableResult
    public mutating func pasteComponents(_ copied: [Component], offset: Vec2 = Vec2(0, 0)) -> [UUID] {
        var newIDs: [UUID] = []
        for c in copied {
            let prefix = Design.referencePrefix(of: c.reference)
            var copy = c
            copy.id = UUID()
            copy.reference = nextReference(prefix: prefix)
            copy.position = c.position + offset
            copy.pads = c.pads.map { p in
                var q = p
                q.id = UUID()
                q.position = p.position + offset
                return q
            }
            addComponent(copy)
            newIDs.append(copy.id)
        }
        return newIDs
    }

    /// 复制并偏移粘贴（Ctrl/⌘+D 直接复制）。
    @discardableResult
    public mutating func duplicateComponents(_ ids: [UUID], offset: Vec2) -> [UUID] {
        pasteComponents(copyComponents(ids), offset: offset)
    }

    /// 阵列复制：以选中器件为单元，按 rows × cols 网格重复（含原位置）。
    @discardableResult
    public mutating func arrayComponents(_ ids: [UUID], columns: Int, rows: Int, dx: Double, dy: Double) -> [UUID] {
        guard columns >= 1, rows >= 1, dx != 0 || dy != 0 else { return [] }
        let originals = copyComponents(ids)
        guard !originals.isEmpty else { return [] }
        var newIDs: [UUID] = []
        for r in 0..<rows {
            for c in 0..<columns {
                if r == 0 && c == 0 { continue }
                let offset = Vec2(Double(c) * dx, Double(r) * dy)
                newIDs.append(contentsOf: pasteComponents(originals, offset: offset))
            }
        }
        return newIDs
    }

    /// 对齐（≥2 个器件生效）：以选中器件的位置为基准点。
    public mutating func alignComponents(_ ids: [UUID], mode: AlignMode) {
        let targets = components.filter { ids.contains($0.id) }
        guard targets.count >= 2 else { return }
        let anchors = targets.map { $0.position }
        let minX = anchors.map { $0.x }.min() ?? 0
        let maxX = anchors.map { $0.x }.max() ?? 0
        let minY = anchors.map { $0.y }.min() ?? 0
        let maxY = anchors.map { $0.y }.max() ?? 0
        let midX = (minX + maxX) / 2
        let midY = (minY + maxY) / 2
        for i in components.indices where ids.contains(components[i].id) {
            switch mode {
            case .left: setComponentPosition(components[i].id, to: Vec2(minX, components[i].position.y))
            case .right: setComponentPosition(components[i].id, to: Vec2(maxX, components[i].position.y))
            case .top: setComponentPosition(components[i].id, to: Vec2(components[i].position.x, minY))
            case .bottom: setComponentPosition(components[i].id, to: Vec2(components[i].position.x, maxY))
            case .centerX: setComponentPosition(components[i].id, to: Vec2(midX, components[i].position.y))
            case .centerY: setComponentPosition(components[i].id, to: Vec2(components[i].position.x, midY))
            }
        }
    }

    /// 等间距分布（≥3 个器件生效）：两端保持不动，中间器件均匀分布。
    public mutating func distributeComponents(_ ids: [UUID], axis: DistributeAxis) {
        var targets = components.filter { ids.contains($0.id) }
        guard targets.count >= 3 else { return }
        let key: (Component) -> Double = { axis == .horizontal ? $0.position.x : $0.position.y }
        targets.sort { key($0) < key($1) }
        let first = key(targets[0])
        let last = key(targets[targets.count - 1])
        let step = (last - first) / Double(targets.count - 1)
        for (i, t) in targets.enumerated() where i > 0 && i < targets.count - 1 {
            let v = first + step * Double(i)
            if axis == .horizontal {
                setComponentPosition(t.id, to: Vec2(v, t.position.y))
            } else {
                setComponentPosition(t.id, to: Vec2(t.position.x, v))
            }
        }
    }

    /// 沿某轴翻转选中器件的位置（保持整体中心不变），角度不变。
    public mutating func flipComponents(_ ids: [UUID], horizontal: Bool) {
        let targets = components.filter { ids.contains($0.id) }
        guard targets.count >= 1 else { return }
        let centers = targets.map { $0.position }
        let midX = (centers.map { $0.x }.min()! + centers.map { $0.x }.max()!) / 2
        let midY = (centers.map { $0.y }.min()! + centers.map { $0.y }.max()!) / 2
        for t in targets {
            let newPos = horizontal ? Vec2(2 * midX - t.position.x, t.position.y) : Vec2(t.position.x, 2 * midY - t.position.y)
            setComponentPosition(t.id, to: newPos)
        }
    }
}

// MARK: - 推挤布线

/// 简化推挤（shove）引擎：新走线完成后，把挡路的不同网络走线沿垂直方向推开到满足间距。
public enum PushShoveEngine {

    /// 对 `movedTrackIDs` 这些新走线执行推挤；返回被推动的走线段数。
    @discardableResult
    public static func shove(design: inout Design, movedTrackIDs: [UUID], passes: Int = 12) -> Int {
        let movedSet = Set(movedTrackIDs)
        guard passes > 0 else { return 0 }
        let clearance = design.rules.clearance
        var shifted = Set<UUID>()
        var totalMoved = 0
        let margin = design.rules.edgeClearance

        for _ in 0..<passes {
            var anyMoved = false
            for m in design.tracks where movedSet.contains(m.id) || shifted.contains(m.id) {
                for i in design.tracks.indices {
                    let o = design.tracks[i]
                    if o.id == m.id || movedSet.contains(o.id) { continue }
                    guard o.layer == m.layer else { continue }
                    if DRCEngine.sameNet(o.netID, m.netID) { continue }
                    let res = Geometry.segmentSegmentDistance(m.start, m.end, o.start, o.end)
                    let gap = res.distance - (m.width + o.width) / 2
                    let need = ExtendedDRC.clearance(design, m.netID, o.netID)
                    if gap >= need - 1e-9 { continue }
                    // 推挤方向：垂直于 o 的走向，从 m 指向 o 的反方向
                    let d = o.end - o.start
                    let len = d.length
                    guard len > 1e-9 else { continue }
                    var normal = Vec2(-d.y / len, d.x / len)
                    let mCenter = m.midpoint
                    if (mCenter - o.midpoint).dot(normal) > 0 { normal = -normal }
                    let deficit = need - gap + 0.02
                    let na = o.start + normal * deficit
                    let nb = o.end + normal * deficit
                    guard design.board.contains(na, margin: margin + o.width / 2),
                          design.board.contains(nb, margin: margin + o.width / 2) else { continue }
                    design.tracks[i].start = na
                    design.tracks[i].end = nb
                    shifted.insert(o.id)
                    totalMoved += 1
                    anyMoved = true
                }
            }
            if !anyMoved { break }
        }
        return totalMoved
    }
}