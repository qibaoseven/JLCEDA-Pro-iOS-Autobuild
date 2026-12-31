import Foundation

// MARK: - 0.5 模型扩展：丝印文字 / 尺寸标注

/// 丝印或机械文字（0.5）：可自由放置、旋转、镜像，随工程持久化并导出 Gerber 丝印层。
public struct BoardText: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var position: Vec2
    /// 字高（mm）。
    public var size: Double
    /// 旋转角度（度，顺时针为正；与器件旋转约定一致）。
    public var rotation: Double
    /// 所在层：顶层丝印 / 底层丝印。
    public var layer: LayerID

    public init(id: UUID = UUID(), text: String, position: Vec2, size: Double = 1.5, rotation: Double = 0, layer: LayerID = .topSilk) {
        self.id = id
        self.text = text
        self.position = position
        self.size = size
        self.rotation = rotation
        self.layer = layer
    }

    public var isBottom: Bool { layer == .bottomSilk }
}

/// 尺寸标注（0.5）：两点 + 垂直偏移，随工程持久化并渲染/导出。
public struct DimensionAnnotation: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var start: Vec2
    public var end: Vec2
    /// 尺寸线相对测量线的垂直偏移（mm，正负表示两侧）。
    public var offset: Double

    public init(id: UUID = UUID(), start: Vec2, end: Vec2, offset: Double = 3.0) {
        self.id = id
        self.start = start
        self.end = end
        self.offset = offset
    }

    public var distance: Double { start.distance(to: end) }

    /// 尺寸线两端点（已偏移）。
    public var dimensionLine: (Vec2, Vec2) {
        let d = end - start
        let len = d.length
        guard len > 1e-9 else { return (start, end) }
        let n = Vec2(-d.y / len, d.x / len) * offset
        return (start + n, end + n)
    }
}

// MARK: - 自定义 DRC 规则（0.5）

/// 用户自定义 DRC 规则：在默认检查之外追加的检查项，可按网络通配符限定范围。
public struct DRCRule: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case minTrackWidth
        case maxTrackWidth
        case minClearance
        case minViaDiameter
        case minViaDrill
        case minAnnularRing
        case minEdgeClearance
        case minHoleSpacing

        public var title: String {
            switch self {
            case .minTrackWidth: return "最小线宽（mm）"
            case .maxTrackWidth: return "最大线宽（mm）"
            case .minClearance: return "最小间距（mm）"
            case .minViaDiameter: return "最小过孔外径（mm）"
            case .minViaDrill: return "最小过孔钻孔（mm）"
            case .minAnnularRing: return "最小焊环（mm）"
            case .minEdgeClearance: return "最小板边距离（mm）"
            case .minHoleSpacing: return "最小孔壁间距（mm）"
            }
        }
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    public var value: Double
    /// 网络名通配符（如 "VCC*"、"*_D+*"）；nil 表示全部网络。
    public var netPattern: String?
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, kind: Kind, value: Double, netPattern: String? = nil, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.value = value
        self.netPattern = netPattern
        self.enabled = enabled
    }

    public static func presets() -> [DRCRule] {
        [
            DRCRule(name: "电源线 ≥ 0.5mm", kind: .minTrackWidth, value: 0.5, netPattern: "VCC*"),
            DRCRule(name: "电源线 ≥ 0.5mm（+5V）", kind: .minTrackWidth, value: 0.5, netPattern: "+5V*"),
            DRCRule(name: "电源线 ≥ 0.5mm（3V3）", kind: .minTrackWidth, value: 0.5, netPattern: "3V3*"),
            DRCRule(name: "过孔焊环 ≥ 0.15mm", kind: .minAnnularRing, value: 0.15),
            DRCRule(name: "过孔钻孔 ≥ 0.3mm", kind: .minViaDrill, value: 0.3),
            DRCRule(name: "孔壁间距 ≥ 0.5mm", kind: .minHoleSpacing, value: 0.5)
        ]
    }
}

/// ERC 检查项开关（0.5）：可逐项启用/关闭。
public struct ERCRuleSet: Codable, Equatable, Sendable {
    public var checkUnconnectedPins: Bool
    public var checkSinglePinNets: Bool
    public var checkDuplicateReferences: Bool
    public var checkMissingValues: Bool
    public var checkFloatingWires: Bool

    public init(
        checkUnconnectedPins: Bool = true,
        checkSinglePinNets: Bool = true,
        checkDuplicateReferences: Bool = true,
        checkMissingValues: Bool = true,
        checkFloatingWires: Bool = true
    ) {
        self.checkUnconnectedPins = checkUnconnectedPins
        self.checkSinglePinNets = checkSinglePinNets
        self.checkDuplicateReferences = checkDuplicateReferences
        self.checkMissingValues = checkMissingValues
        self.checkFloatingWires = checkFloatingWires
    }

    enum CodingKeys: String, CodingKey {
        case checkUnconnectedPins, checkSinglePinNets, checkDuplicateReferences, checkMissingValues, checkFloatingWires
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checkUnconnectedPins = try c.decodeIfPresent(Bool.self, forKey: .checkUnconnectedPins) ?? true
        checkSinglePinNets = try c.decodeIfPresent(Bool.self, forKey: .checkSinglePinNets) ?? true
        checkDuplicateReferences = try c.decodeIfPresent(Bool.self, forKey: .checkDuplicateReferences) ?? true
        checkMissingValues = try c.decodeIfPresent(Bool.self, forKey: .checkMissingValues) ?? true
        checkFloatingWires = try c.decodeIfPresent(Bool.self, forKey: .checkFloatingWires) ?? true
    }
}

/// 通配符匹配（大小写不敏感，`*` 匹配任意长度）。
public enum Wildcard {
    public static func matches(_ pattern: String, _ string: String) -> Bool {
        let p = Array(pattern.lowercased())
        let s = Array(string.lowercased())
        var dp = Array(repeating: Array(repeating: false, count: s.count + 1), count: p.count + 1)
        dp[0][0] = true
        for i in 1...max(p.count, 1) where i <= p.count {
            if p[i - 1] == "*" { dp[i][0] = dp[i - 1][0] }
        }
        if p.isEmpty { return s.isEmpty }
        for i in 1...p.count {
            for j in 1...max(s.count, 1) where j <= s.count {
                if p[i - 1] == "*" {
                    dp[i][j] = dp[i - 1][j] || dp[i][j - 1]
                } else if p[i - 1] == s[j - 1] {
                    dp[i][j] = dp[i - 1][j - 1]
                }
            }
        }
        return dp[p.count][s.count]
    }
}

/// 扩展 DRC：网络类间距、自定义规则、差分对等长偏差、盲埋孔层跨合法性。
public enum ExtendedDRC {

    /// 两个网络之间的生效间距（默认规则 + 网络类覆盖，取更严格者）。
    public static func clearance(_ design: Design, _ a: UUID?, _ b: UUID?) -> Double {
        var c = design.rules.clearance
        if let a { c = max(c, design.rules.clearance(for: design.netName(for: a))) }
        if let b { c = max(c, design.rules.clearance(for: design.netName(for: b))) }
        return c
    }

    public static func check(_ design: Design) -> [DRCViolation] {
        var out: [DRCViolation] = []
        let rules = design.rules
        let board = design.board

        // 0. 盲埋孔层跨合法性
        let copper = rules.activeCopperLayers
        for v in design.vias where v.hasCustomSpan {
            guard let s = v.spanStart, let e = v.spanEnd else { continue }
            if s == e || !copper.contains(s) || !copper.contains(e) {
                out.append(DRCViolation(kind: .viaSpan, location: v.position, message: "盲埋孔层跨无效（\(s.shortName) ↔ \(e.shortName)）：需为两个不同的有效铜层"))
            }
        }

        // 1. 差分对等长偏差
        if rules.diffPairMaxSkew > 0 {
            for pair in design.diffPairs {
                let la = LengthMatchEngine.trackLength(design: design, netID: pair.netA)
                let lb = LengthMatchEngine.trackLength(design: design, netID: pair.netB)
                let skew = abs(la - lb)
                if skew > rules.diffPairMaxSkew + 1e-9 {
                    let loc = design.tracks.first(where: { $0.netID == (la < lb ? pair.netA : pair.netB) })?.midpoint
                        ?? Vec2(board.width / 2, board.height / 2)
                    out.append(DRCViolation(
                        kind: .diffPairSkew, location: loc,
                        message: "差分对「\(pair.name)」长度偏差 \(String(format: "%.2f", skew)) mm > 允许 \(String(format: "%.2f", rules.diffPairMaxSkew)) mm（\(String(format: "%.2f", la)) / \(String(format: "%.2f", lb)) mm）"
                    ))
                }
            }
        }

        // 2. 自定义规则
        for rule in rules.customRules where rule.enabled {
            let scope: (String) -> Bool = { name in
                guard let p = rule.netPattern, !p.isEmpty else { return true }
                return Wildcard.matches(p, name)
            }
            let v = String(format: "%.2f", rule.value)
            switch rule.kind {
            case .minTrackWidth:
                for t in design.tracks where scope(design.netName(for: t.netID)) && t.width < rule.value - 1e-9 {
                    out.append(DRCViolation(kind: .custom, location: t.midpoint, message: "[\(rule.name)] \(t.layer.shortName) 走线宽 \(DRCEngine.fmt(t.width)) mm < \(v) mm（\(design.netName(for: t.netID))）"))
                }
            case .maxTrackWidth:
                for t in design.tracks where scope(design.netName(for: t.netID)) && t.width > rule.value + 1e-9 {
                    out.append(DRCViolation(kind: .custom, location: t.midpoint, message: "[\(rule.name)] \(t.layer.shortName) 走线宽 \(DRCEngine.fmt(t.width)) mm > \(v) mm（\(design.netName(for: t.netID))）"))
                }
            case .minClearance:
                let tracks = design.tracks
                if tracks.count > 1 {
                    for i in 0..<(tracks.count - 1) {
                        let a = tracks[i]
                        let na = design.netName(for: a.netID)
                        for j in (i + 1)..<tracks.count {
                            let b = tracks[j]
                            if a.layer != b.layer || DRCEngine.sameNet(a.netID, b.netID) { continue }
                            let nb = design.netName(for: b.netID)
                            guard scope(na) || scope(nb) else { continue }
                            let res = Geometry.segmentSegmentDistance(a.start, a.end, b.start, b.end)
                            let gap = res.distance - (a.width + b.width) / 2
                            if gap < rule.value - 1e-9 {
                                out.append(DRCViolation(kind: .custom, location: (res.pointA + res.pointB) / 2, message: "[\(rule.name)] \(a.layer.shortName) \(na) ↔ \(nb) 间距 \(DRCEngine.fmt(max(gap, 0))) mm < \(v) mm"))
                            }
                        }
                    }
                }
            case .minViaDiameter:
                for v0 in design.vias where scope(design.netName(for: v0.netID)) && v0.diameter < rule.value - 1e-9 {
                    out.append(DRCViolation(kind: .custom, location: v0.position, message: "[\(rule.name)] 过孔外径 \(DRCEngine.fmt(v0.diameter)) mm < \(v) mm"))
                }
                for c in design.components {
                    for p in c.pads where p.isThroughHole && scope(design.netName(for: p.netID)) && min(p.size.width, p.size.height) < rule.value - 1e-9 {
                        out.append(DRCViolation(kind: .custom, location: p.position, message: "[\(rule.name)] \(c.reference).\(p.number) 焊盘外径 \(DRCEngine.fmt(min(p.size.width, p.size.height))) mm < \(v) mm"))
                    }
                }
            case .minViaDrill:
                for v0 in design.vias where scope(design.netName(for: v0.netID)) && v0.drill < rule.value - 1e-9 {
                    out.append(DRCViolation(kind: .custom, location: v0.position, message: "[\(rule.name)] 过孔钻孔 \(DRCEngine.fmt(v0.drill)) mm < \(v) mm"))
                }
                for c in design.components {
                    for p in c.pads where p.isThroughHole && p.drill > 0 && scope(design.netName(for: p.netID)) && p.drill < rule.value - 1e-9 {
                        out.append(DRCViolation(kind: .custom, location: p.position, message: "[\(rule.name)] \(c.reference).\(p.number) 钻孔 \(DRCEngine.fmt(p.drill)) mm < \(v) mm"))
                    }
                }
            case .minAnnularRing:
                for v0 in design.vias where scope(design.netName(for: v0.netID)) && v0.annularRing < rule.value - 1e-9 {
                    out.append(DRCViolation(kind: .custom, location: v0.position, message: "[\(rule.name)] 过孔焊环 \(DRCEngine.fmt(v0.annularRing)) mm < \(v) mm"))
                }
            case .minEdgeClearance:
                for t in design.tracks where scope(design.netName(for: t.netID)) {
                    let margin = rule.value + t.width / 2
                    if !board.contains(t.start, margin: margin) || !board.contains(t.end, margin: margin) {
                        out.append(DRCViolation(kind: .custom, location: t.midpoint, message: "[\(rule.name)] \(design.netName(for: t.netID)) 走线距板边 < \(v) mm"))
                    }
                }
                for v0 in design.vias where scope(design.netName(for: v0.netID)) {
                    if !board.contains(v0.position, margin: rule.value + v0.diameter / 2) {
                        out.append(DRCViolation(kind: .custom, location: v0.position, message: "[\(rule.name)] 过孔距板边 < \(v) mm"))
                    }
                }
            case .minHoleSpacing:
                // 汇总所有钻孔（过孔 + 插件焊盘）
                var holes: [(pos: Vec2, drill: Double, label: String, net: UUID?)] = design.vias.map { ($0.position, $0.drill, "过孔", $0.netID) }
                for c in design.components {
                    for p in c.pads where p.isThroughHole && p.drill > 0 { holes.append((p.position, p.drill, "\(c.reference).\(p.number)", p.netID)) }
                }
                if holes.count > 1 {
                    for i in 0..<(holes.count - 1) {
                        let a = holes[i]
                        guard scope(design.netName(for: a.net)) else { continue }
                        for j in (i + 1)..<holes.count {
                            let b = holes[j]
                            guard scope(design.netName(for: b.net)) else { continue }
                            let gap = a.pos.distance(to: b.pos) - (a.drill + b.drill) / 2
                            if gap < rule.value - 1e-9 {
                                out.append(DRCViolation(kind: .custom, location: (a.pos + b.pos) / 2, message: "[\(rule.name)] \(a.label) 与 \(b.label) 孔壁间距 \(DRCEngine.fmt(max(gap, 0))) mm < \(v) mm"))
                            }
                        }
                    }
                }
            }
        }
        return out
    }
}

// MARK: - 拼板 / 面板化（0.5）

public struct PanelLine: Equatable, Sendable {
    public var start: Vec2
    public var end: Vec2
    public init(_ start: Vec2, _ end: Vec2) { self.start = start; self.end = end }
}

public struct PanelConfig: Codable, Equatable, Sendable {
    public var columns: Int
    public var rows: Int
    /// 相邻单板间距（mm）。
    public var gap: Double
    /// 生成 V-Cut 分板线。
    public var vCut: Bool
    /// 生成邮票孔。
    public var stampHoles: Bool
    public var stampHoleDiameter: Double
    public var stampHolePitch: Double
    /// 分板线两端的工艺边（邮票孔不打的长度，mm）。
    public var tabWidth: Double

    public init(columns: Int = 2, rows: Int = 2, gap: Double = 2, vCut: Bool = true, stampHoles: Bool = false,
                stampHoleDiameter: Double = 0.8, stampHolePitch: Double = 1.5, tabWidth: Double = 5) {
        self.columns = columns
        self.rows = rows
        self.gap = gap
        self.vCut = vCut
        self.stampHoles = stampHoles
        self.stampHoleDiameter = stampHoleDiameter
        self.stampHolePitch = stampHolePitch
        self.tabWidth = tabWidth
    }
}

public struct PanelResult: Equatable, Sendable {
    public var design: Design
    /// V-Cut 分板线（面板坐标）。
    public var vCuts: [PanelLine]
    /// 邮票孔位置（面板坐标）。
    public var stampHoles: [Vec2]
    public var columns: Int
    public var rows: Int
}

/// 拼板引擎：把单板按 N×M 阵列复制成面板，支持 V-Cut 与邮票孔两种分板方式。
public enum PanelEngine {

    /// 单板在面板中的偏移（第 col 列、第 row 行）。
    public static func offset(ofColumn col: Int, row: Int, boardWidth w: Double, boardHeight h: Double, gap: Double) -> Vec2 {
        Vec2(Double(col) * (w + gap), Double(row) * (h + gap))
    }

    public static func panelize(_ source: Design, config: PanelConfig) -> PanelResult {
        let cols = max(1, config.columns)
        let rows = max(1, config.rows)
        let gap = max(0, config.gap)
        let box = source.board.box
        let w = source.board.isCustomOutline ? (box.maxX - box.minX) : source.board.width
        let h = source.board.isCustomOutline ? (box.maxY - box.minY) : source.board.height
        let originShift = source.board.isCustomOutline ? Vec2(box.minX, box.minY) : .zero

        let panelW = w * Double(cols) + gap * Double(cols - 1)
        let panelH = h * Double(rows) + gap * Double(rows - 1)

        var panel = source
        panel.name = "\(source.name)-面板\(cols)x\(rows)"
        panel.board = BoardShape(width: panelW, height: panelH, cornerRadius: source.board.cornerRadius, outline: nil)
        panel.components = []
        panel.tracks = []
        panel.vias = []
        panel.pours = []
        panel.keepouts = []
        panel.texts = []
        panel.dimensions = []
        panel.diffPairs = source.diffPairs

        for r in 0..<rows {
            for c in 0..<cols {
                let offset = offset(ofColumn: c, row: r, boardWidth: w, boardHeight: h, gap: gap) - originShift
                let isFirst = (r == 0 && c == 0)
                let suffix = isFirst ? "" : "_\(r + 1)\(c + 1)"

                for var comp in source.components {
                    let newID = UUID()
                    let padIDs = comp.pads.map { _ in UUID() }
                    comp.id = newID
                    comp.reference += suffix
                    comp.position = comp.position + offset
                    for i in comp.pads.indices {
                        comp.pads[i].id = padIDs[i]
                        comp.pads[i].position = comp.pads[i].position + offset
                    }
                    panel.components.append(comp)
                }
                for t in source.tracks {
                    panel.tracks.append(Track(layer: t.layer, start: t.start + offset, end: t.end + offset, width: t.width, netID: t.netID))
                }
                for v in source.vias {
                    panel.vias.append(Via(position: v.position + offset, diameter: v.diameter, drill: v.drill, netID: v.netID,
                                          spanStart: v.spanStart, spanEnd: v.spanEnd))
                }
                for p in source.pours {
                    var np = p
                    np.id = UUID()
                    np.outline = p.outline.map { $0 + offset }
                    np.cutouts = p.cutouts.map { $0.map { $0 + offset } }
                    panel.pours.append(np)
                }
                for k in source.keepouts {
                    var nk = k
                    nk.id = UUID()
                    nk.outline = k.outline.map { $0 + offset }
                    panel.keepouts.append(nk)
                }
                for tx in source.texts {
                    var nt = tx
                    nt.id = UUID()
                    nt.position = tx.position + offset
                    panel.texts.append(nt)
                }
                for dm in source.dimensions {
                    var nd = dm
                    nd.id = UUID()
                    nd.start = dm.start + offset
                    nd.end = dm.end + offset
                    panel.dimensions.append(nd)
                }
            }
        }

        // V-Cut 分板线
        var vCuts: [PanelLine] = []
        if config.vCut {
            for c in 1..<max(cols, 1) where cols > 1 {
                let x = Double(c) * (w + gap) - (gap > 0 ? gap / 2 : 0)
                vCuts.append(PanelLine(Vec2(x, 0), Vec2(x, panelH)))
            }
            for r in 1..<max(rows, 1) where rows > 1 {
                let y = Double(r) * (h + gap) - (gap > 0 ? gap / 2 : 0)
                vCuts.append(PanelLine(Vec2(0, y), Vec2(panelW, y)))
            }
        }

        // 邮票孔（沿分板线，避开两端工艺边）
        var stamp: [Vec2] = []
        if config.stampHoles {
            let pitch = max(0.5, config.stampHolePitch)
            let tab = max(0, config.tabWidth)
            let dia = max(0.3, config.stampHoleDiameter)
            for line in vCuts {
                let len = line.start.distance(to: line.end)
                guard len > tab * 2 + pitch else { continue }
                let dir = (line.end - line.start) / len
                var p = tab
                while p <= len - tab + 1e-6 {
                    let pos = line.start + dir * p
                    stamp.append(pos)
                    panel.vias.append(Via(position: pos, diameter: dia + 0.3, drill: dia, netID: nil))
                    p += pitch
                }
            }
        }

        return PanelResult(design: panel, vCuts: vCuts, stampHoles: stamp, columns: cols, rows: rows)
    }
}

// MARK: - 层次化原理图 / 多图纸（0.5）

/// 图纸端口：子图纸对外连接的引脚（名字 + 在本图纸内的坐标）。
public struct SheetPort: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var position: Vec2
    public init(name: String, position: Vec2) { self.name = name; self.position = position }
}

/// 父图纸中放置的子图符号（实例）：包含子图 ID、名称与每个端口在父图纸中的坐标。
public struct SheetInstance: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var sheetID: UUID
    public var name: String
    public var position: Vec2
    public var ports: [SheetPort]

    public init(id: UUID = UUID(), sheetID: UUID, name: String, position: Vec2, ports: [SheetPort]) {
        self.id = id
        self.sheetID = sheetID
        self.name = name
        self.position = position
        self.ports = ports
    }
}

/// 一张图纸：自身的原理图内容 + 对外端口 + 子图实例。
public struct SheetDoc: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var schematic: Schematic
    public var ports: [SheetPort]
    public var instances: [SheetInstance]

    public init(id: UUID = UUID(), name: String, schematic: Schematic = Schematic(), ports: [SheetPort] = [], instances: [SheetInstance] = []) {
        self.id = id
        self.name = name
        self.schematic = schematic
        self.ports = ports
        self.instances = instances
    }
}

/// 层次化工程：`sheets[0]` 为顶层图纸，子图纸通过 `SheetInstance` 被引用。
public struct Hierarchy: Codable, Equatable, Sendable {
    public var sheets: [SheetDoc]

    public init(sheets: [SheetDoc]) {
        self.sheets = sheets
    }

    public var rootSheet: SheetDoc? { sheets.first }
    public func sheet(withID id: UUID) -> SheetDoc? { sheets.first { $0.id == id } }
}

/// 层次化展开后的一个引脚：sheetPath 如 "顶层/电源"，net 为展开后的网络名。
public struct HierFlatPin: Equatable, Sendable {
    public var sheetPath: String
    public var reference: String
    public var pin: String
    public var net: String
}

public struct HierNet: Equatable, Sendable {
    public var name: String
    public var pins: [SchematicPinRef]
}

public struct HierarchyFlattenReport: Equatable, Sendable {
    public var pins: [HierFlatPin]
    public var nets: [HierNet]
    public var warnings: [String]
}

/// 层次化引擎：把多图纸层次结构展开为全局网络表。
/// 连接规则：子图端口名 = 子图内同名网络（端口名匹配网络标签）；在父图中，若实例的该端口坐标上放有网络标签，则使用父图标签名作为全局网络名，否则沿用端口名。
public enum HierarchyEngine {

    public static func addSheet(_ hierarchy: inout Hierarchy, name: String, schematic: Schematic = Schematic()) -> UUID {
        let doc = SheetDoc(name: name, schematic: schematic)
        hierarchy.sheets.append(doc)
        return doc.id
    }

    /// 为子图添加一个对外端口（端口名对应子图内同名网络标签）。
    public static func addPort(to hierarchy: inout Hierarchy, sheetID: UUID, name: String, at position: Vec2) {
        guard let i = hierarchy.sheets.firstIndex(where: { $0.id == sheetID }) else { return }
        if let pi = hierarchy.sheets[i].ports.firstIndex(where: { $0.name == name }) {
            hierarchy.sheets[i].ports[pi].position = position
        } else {
            hierarchy.sheets[i].ports.append(SheetPort(name: name, position: position))
        }
    }

    /// 在父图纸放置一个子图实例；实例端口坐标 = 父图实例位置 + 子图端口相对偏移（相对子图端口包围盒中心），
    /// 或直接传入手动端口坐标。
    public static func addInstance(_ hierarchy: inout Hierarchy, parentID: UUID, childID: UUID, name: String, at position: Vec2, portPositions: [SheetPort]? = nil) {
        guard let pi = hierarchy.sheets.firstIndex(where: { $0.id == parentID }),
              let child = hierarchy.sheet(withID: childID) else { return }
        let ports: [SheetPort]
        if let portPositions {
            ports = portPositions
        } else {
            let cx = child.ports.map { $0.position.x }.reduce(0, +) / Double(max(child.ports.count, 1))
            let cy = child.ports.map { $0.position.y }.reduce(0, +) / Double(max(child.ports.count, 1))
            ports = child.ports.map { SheetPort(name: $0.name, position: position + ($0.position - Vec2(cx, cy))) }
        }
        hierarchy.sheets[pi].instances.append(SheetInstance(sheetID: childID, name: name, position: position, ports: ports))
    }

    /// 原理图某坐标处的网络名：坐标上的标签 → 包含该坐标的导线端点的标签（或落在该导线上的标签）。
    static func netNameAt(_ point: Vec2, in schematic: Schematic) -> String? {
        if let l = schematic.labels.first(where: { $0.position.distance(to: point) < 1e-4 }) { return l.name }
        for w in schematic.wires where Geometry.pointSegmentDistance(point, w.start, w.end).distance < 0.02 {
            if let l = schematic.labels.first(where: { $0.position.distance(to: w.start) < 1e-4 || $0.position.distance(to: w.end) < 1e-4 || Geometry.pointSegmentDistance($0.position, w.start, w.end).distance < 0.02 }) {
                return l.name
            }
        }
        return nil
    }

    /// 展开为全局引脚表与网络表。
    public static func flatten(_ hierarchy: Hierarchy, rootID: UUID? = nil) -> HierarchyFlattenReport {
        var flat: [HierFlatPin] = []
        var warnings: [String] = []
        var visited = Set<UUID>()

        func walk(_ sheetID: UUID, path: String, rename: [String: String]) {
            guard let doc = hierarchy.sheet(withID: sheetID) else {
                warnings.append("找不到子图 \(sheetID.uuidString.prefix(8))")
                return
            }
            if visited.contains(sheetID) {
                warnings.append("检测到循环引用：\(path) → \(doc.name)")
                return
            }
            visited.insert(sheetID)
            let nets = SchematicEngine.netlist(doc.schematic)
            var generatedIndex = 0
            for net in nets {
                let local: String
                if let l = net.label {
                    local = rename[l] ?? l
                } else {
                    generatedIndex += 1
                    local = "\(path)/N\(generatedIndex)"
                }
                for p in net.pins {
                    flat.append(HierFlatPin(sheetPath: path, reference: p.reference, pin: p.pinNumber, net: local))
                }
            }
            for inst in doc.instances {
                guard let child = hierarchy.sheet(withID: inst.sheetID) else {
                    warnings.append("\(doc.name) 中的实例「\(inst.name)」引用了不存在的子图")
                    continue
                }
                var childRename: [String: String] = [:]
                for port in inst.ports {
                    // 父图侧网络名：端口坐标上的网络标签，或端口落在导线上时该导线端点的网络标签；没有则沿用端口名
                    let parentName = netNameAt(port.position, in: doc.schematic) ?? port.name
                    // 子图侧端口必须存在
                    if !child.ports.contains(where: { $0.name == port.name }) {
                        warnings.append("子图「\(child.name)」缺少端口 \(port.name)")
                    }
                    childRename[port.name] = parentName
                }
                walk(inst.sheetID, path: "\(path)/\(inst.name)", rename: childRename)
            }
            visited.remove(sheetID)
        }

        if let rootID, let r = hierarchy.sheet(withID: rootID) {
            walk(r.id, path: r.name, rename: [:])
        } else if let r = hierarchy.rootSheet {
            walk(r.id, path: r.name, rename: [:])
        }

        // 汇总网络
        var groups: [String: [SchematicPinRef]] = [:]
        var order: [String] = []
        for p in flat {
            let key = "\(p.net)@\(p.sheetPath)"
            // 同名网络跨图纸合并：按 net 名归组
            _ = key
            if groups[p.net] == nil { order.append(p.net) }
            groups[p.net, default: []].append(SchematicPinRef(symbolID: UUID(), reference: "\(p.sheetPath)/\(p.reference)", pinNumber: p.pin))
        }
        let nets = order.sorted().map { HierNet(name: $0, pins: groups[$0] ?? []) }
        return HierarchyFlattenReport(pins: flat, nets: nets, warnings: warnings)
    }
}

// MARK: - 用户封装库（0.5）

/// 封装库用户模板：JSON 导入/导出 + 运行时注册（App 层负责持久化到 Documents/Footprints.json）。
public enum FootprintJSON {

    public static func encode(_ t: PartTemplate) -> [String: Any] {
        [
            "id": t.id, "name": t.name, "category": t.category, "referencePrefix": t.referencePrefix,
            "defaultValue": t.defaultValue, "footprint": t.footprint,
            "body": ["width": t.body.width, "height": t.body.height],
            "pads": t.pads.map { p in
                [
                    "number": p.number, "x": p.offset.x, "y": p.offset.y,
                    "width": p.size.width, "height": p.size.height,
                    "shape": p.shape.rawValue, "throughHole": p.isThroughHole, "drill": p.drill, "cornerRadius": p.cornerRadius
                ] as [String: Any]
            }
        ]
    }

    public static func decode(_ obj: [String: Any]) -> PartTemplate? {
        guard let name = obj["name"] as? String, !name.isEmpty || obj["id"] is String else { return nil }
        let id = (obj["id"] as? String) ?? "user-\(name.lowercased().replacingOccurrences(of: " ", with: "-"))"
        let nm = (obj["name"] as? String) ?? id
        let bodyObj = obj["body"] as? [String: Any] ?? [:]
        let bw = (bodyObj["width"] as? Double) ?? (bodyObj["width"] as? NSNumber)?.doubleValue ?? 4
        let bh = (bodyObj["height"] as? Double) ?? (bodyObj["height"] as? NSNumber)?.doubleValue ?? 2
        let rawPads = obj["pads"] as? [[String: Any]] ?? []
        var pads: [PadTemplate] = []
        for (i, p) in rawPads.enumerated() {
            let num = (p["number"] as? String) ?? "\(i + 1)"
            func d(_ k: String, _ def: Double = 0) -> Double {
                if let v = p[k] as? Double { return v }
                if let v = p[k] as? NSNumber { return v.doubleValue }
                return def
            }
            let shape = PadShape(rawValue: (p["shape"] as? String) ?? "rectangle") ?? .rectangle
            pads.append(PadTemplate(
                number: num, offset: Vec2(d("x"), d("y")), size: Size2(d("width", 1), d("height", 1)),
                shape: shape, isThroughHole: (p["throughHole"] as? Bool) ?? false, drill: d("drill"), cornerRadius: d("cornerRadius")
            ))
        }
        guard !pads.isEmpty else { return nil }
        return PartTemplate(
            id: id, name: nm,
            category: (obj["category"] as? String) ?? "用户封装",
            referencePrefix: (obj["referencePrefix"] as? String) ?? "U",
            defaultValue: (obj["defaultValue"] as? String) ?? "",
            footprint: (obj["footprint"] as? String) ?? nm,
            body: Size2(bw, bh), pads: pads
        )
    }

    public static func encodeList(_ templates: [PartTemplate]) -> Data {
        let arr = templates.map { encode($0) }
        return (try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted, .sortedKeys])) ?? Data("[]".utf8)
    }

    public static func decodeList(_ data: Data) -> [PartTemplate] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.compactMap { decode($0) }
    }
}

// MARK: - 走线中自动打孔换层（0.5）

/// 交互式走线辅助：当前层被阻挡时自动打过孔换到另一铜层。
public enum AutoViaRouter {

    /// 走线起点到终点若在当前层与既有异网络铜箔安全间距不足，则改走 `otherLayer`：
    /// 起点短线 → 过孔 → 另一层长线 → 过孔 → 终点短线。返回是否成功以及新增对象数。
    @discardableResult
    public static func route(design: inout Design, from start: Vec2, to end: Vec2, width: Double, netID: UUID?,
                             startLayer: LayerID, otherLayer: LayerID? = nil, viaDiameter: Double? = nil, viaDrill: Double? = nil) -> Bool {
        let target = otherLayer ?? (startLayer == .bottomCopper ? .topCopper : .bottomCopper)
        guard target != startLayer, design.rules.activeCopperLayers.contains(target) else { return false }

        func blocked(_ layer: LayerID, _ a: Vec2, _ b: Vec2) -> Bool {
            let half = width / 2
            for t in design.tracks where t.layer == layer {
                if DRCEngine.sameNet(t.netID, netID) { continue }
                let res = Geometry.segmentSegmentDistance(a, b, t.start, t.end)
                let need = ExtendedDRC.clearance(design, netID, t.netID)
                if res.distance - half - t.width / 2 < need - 1e-9 { return true }
            }
            for via in design.vias where via.spans(layer) {
                if DRCEngine.sameNet(via.netID, netID) { continue }
                let res = Geometry.pointSegmentDistance(via.position, a, b)
                let need = ExtendedDRC.clearance(design, netID, via.netID)
                if res.distance - half - via.diameter / 2 < need - 1e-9 { return true }
            }
            for c in design.components {
                for p in c.pads where p.sits(on: layer) {
                    if DRCEngine.sameNet(p.netID, netID) { continue }
                    let res = DRCEngine.padSegmentDistance(p, a, b)
                    let need = ExtendedDRC.clearance(design, netID, p.netID)
                    if res.distance - half < need - 1e-9 { return true }
                }
            }
            return false
        }

        guard blocked(startLayer, start, end) else { return false }
        guard !blocked(target, start, end) else { return false }

        let d = end - start
        let len = d.length
        guard len > 1e-6 else { return false }
        let dir = d / len
        let stub = min(1.0, len / 4)
        let p1 = start + dir * stub
        let p2 = end - dir * stub
        let vd = viaDiameter ?? design.rules.viaDiameter
        let vdrill = viaDrill ?? design.rules.viaDrill

        design.addTrack(from: start, to: p1, layer: startLayer, width: width, netID: netID)
        design.vias.append(Via(position: p1, diameter: vd, drill: vdrill, netID: netID))
        design.addTrack(from: p1, to: p2, layer: target, width: width, netID: netID)
        design.vias.append(Via(position: p2, diameter: vd, drill: vdrill, netID: netID))
        design.addTrack(from: p2, to: end, layer: startLayer, width: width, netID: netID)
        return true
    }
}

// MARK: - 自动布线 Agent 编排（0.5）

public struct AutoFlowOptions: Equatable, Sendable {
    public var maxPasses: Int
    public var tuneLengths: Bool
    public var applyNetClassPresetsIfEmpty: Bool
    public var tolerance: Double
    public var maxConnections: Int

    public init(maxPasses: Int = 3, tuneLengths: Bool = true, applyNetClassPresetsIfEmpty: Bool = true, tolerance: Double = 0.1, maxConnections: Int = 300) {
        self.maxPasses = maxPasses
        self.tuneLengths = tuneLengths
        self.applyNetClassPresetsIfEmpty = applyNetClassPresetsIfEmpty
        self.tolerance = tolerance
        self.maxConnections = maxConnections
    }
}

public struct AutoFlowReport: Equatable, Sendable {
    public var presetNetClassesAdded: Int = 0
    public var autoroute = AutorouteReport()
    public var meandersAdded: Int = 0
    public var drcCount: Int = 0
    public var dfmCount: Int = 0
    public var unroutedAfter: Int = 0
    public var steps: [String] = []

    public init() {}

    public var summary: String {
        var s = "自动流程："
        if presetNetClassesAdded > 0 { s += "载入 \(presetNetClassesAdded) 个网络类预设；" }
        s += "布通 \(autoroute.routed)/\(autoroute.connections) 条，剩 \(unroutedAfter) 条飞线；"
        if meandersAdded > 0 { s += "蛇形等长 \(meandersAdded) 段；" }
        s += "DRC \(drcCount) 项，DFM \(dfmCount) 项"
        return s
    }
}

/// 一键自动流程（0.5）：网络类预设 → 差分对自动识别 → OpenRouting 多轮布线 → 蛇形等长 → DRC/DFM 统计。
public enum AutoFlowEngine {

    public static func run(_ design: inout Design, options: AutoFlowOptions = AutoFlowOptions(),
                           progress: ((OpenRoutingProgressEvent) -> Void)? = nil) -> AutoFlowReport {
        var report = AutoFlowReport()

        // 1. 网络类预设
        if options.applyNetClassPresetsIfEmpty && design.rules.netClasses.isEmpty {
            let presets = NetClass.presets()
            design.rules.netClasses = presets
            report.presetNetClassesAdded = presets.count
            report.steps.append("载入网络类预设 \(presets.count) 个")
        }

        // 2. 差分对自动识别并登记（已登记的网络不重复）
        let nameByID = Dictionary(uniqueKeysWithValues: design.nets.map { ($0.id, $0.name) })
        let existing = Set(design.diffPairs.flatMap { [$0.netA, $0.netB] })
        for n in design.nets {
            guard !existing.contains(n.id) else { continue }
            let name = n.name
            for (sufA, sufB) in [("_P", "_N"), ("_DP", "_DM"), ("+", "-")] {
                if name.hasSuffix(sufA) {
                    let base = String(name.dropLast(sufA.count))
                    if let other = design.nets.first(where: { $0.name == base + sufB }), !existing.contains(other.id) {
                        let w = design.rules.netClass(for: name)?.trackWidth ?? design.rules.trackWidth
                        design.diffPairs.append(DifferentialPair(name: base, netA: n.id, netB: other.id, width: w, gap: design.rules.clearance, layer: .topCopper))
                        report.steps.append("登记差分对 \(base)")
                    }
                }
            }
        }

        // 3. OpenRouting 多轮布线
        let ro = OpenRoutingEngine.route(&design, options: OpenRoutingEngine.Options(maxPasses: options.maxPasses, maxConnections: options.maxConnections), progress: progress)
        report.autoroute = ro
        report.steps.append("自动布线 \(ro.routed)/\(ro.connections)")

        // 4. 蛇形等长
        if options.tuneLengths && !design.diffPairs.isEmpty {
            var added = 0
            added = LengthMatchEngine.tuneAll(design: &design, tolerance: options.tolerance)
            report.meandersAdded = added
            report.steps.append("蛇形等长 +\(added)")
        }

        // 5. 检查
        report.unroutedAfter = design.airwires().count
        report.drcCount = DRCEngine.check(design).count
        report.dfmCount = DFMEngine.check(design).count
        report.steps.append("DRC \(report.drcCount) / DFM \(report.dfmCount)")
        return report
    }
}
