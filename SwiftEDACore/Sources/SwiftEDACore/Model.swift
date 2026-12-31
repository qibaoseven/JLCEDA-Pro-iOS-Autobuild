import Foundation

// MARK: - Layers

/// 图层。MVP 仅包含 PCB 物理层：铜箔、丝印、板框。
public enum LayerID: String, Codable, CaseIterable, Sendable {
    case boardOutline = "Edge.Cuts"
    case topCopper = "F.Cu"
    case inner1 = "In1.Cu"
    case inner2 = "In2.Cu"
    case inner3 = "In3.Cu"
    case inner4 = "In4.Cu"
    case bottomCopper = "B.Cu"
    case topSilk = "F.Silkscreen"
    case bottomSilk = "B.Silkscreen"

    public var isCopper: Bool {
        switch self {
        case .topCopper, .bottomCopper, .inner1, .inner2, .inner3, .inner4: return true
        default: return false
        }
    }

    /// 是否为内层铜箔。
    public var isInnerCopper: Bool {
        switch self {
        case .inner1, .inner2, .inner3, .inner4: return true
        default: return false
        }
    }

    /// 铜层从顶到底的固定顺序。
    public static let copperLayers: [LayerID] = [.topCopper, .inner1, .inner2, .inner3, .inner4, .bottomCopper]

    /// 铜层序号（F.Cu = 1）。
    public var copperIndex: Int? { LayerID.copperLayers.firstIndex(of: self).map { $0 + 1 } }

    /// 中文名称（用于图层管理面板）。
    public var displayName: String {
        switch self {
        case .topCopper: return "顶层铜箔"
        case .inner1: return "内层1 铜箔"
        case .inner2: return "内层2 铜箔"
        case .inner3: return "内层3 铜箔"
        case .inner4: return "内层4 铜箔"
        case .bottomCopper: return "底层铜箔"
        case .topSilk: return "顶层丝印"
        case .bottomSilk: return "底层丝印"
        case .boardOutline: return "板框"
        }
    }

    public var shortName: String {
        switch self {
        case .topCopper: return "F.Cu"
        case .inner1: return "In1.Cu"
        case .inner2: return "In2.Cu"
        case .inner3: return "In3.Cu"
        case .inner4: return "In4.Cu"
        case .bottomCopper: return "B.Cu"
        case .topSilk: return "F.Silks"
        case .bottomSilk: return "B.Silks"
        case .boardOutline: return "Edge"
        }
    }
}

// MARK: - Pad

public enum PadShape: String, Codable, Sendable {
    case rectangle
    case roundRect
    case circle
    case oval
}

/// 焊盘。position 为绝对坐标（mm）。
public struct Pad: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var number: String
    public var position: Vec2
    public var size: Size2
    public var shape: PadShape
    public var isThroughHole: Bool
    /// 钻孔直径（mm），贴片焊盘为 0。
    public var drill: Double
    /// 圆角矩形焊盘的圆角半径（mm）。
    public var cornerRadius: Double
    public var netID: UUID?
    /// 贴片焊盘是否位于底层（底层器件；通孔焊盘忽略此字段）。
    public var isBottomSide: Bool

    public init(
        id: UUID = UUID(),
        number: String,
        position: Vec2,
        size: Size2,
        shape: PadShape = .rectangle,
        isThroughHole: Bool = false,
        drill: Double = 0,
        cornerRadius: Double = 0,
        netID: UUID? = nil,
        isBottomSide: Bool = false
    ) {
        self.id = id
        self.number = number
        self.position = position
        self.size = size
        self.shape = shape
        self.isThroughHole = isThroughHole
        self.drill = drill
        self.cornerRadius = cornerRadius
        self.netID = netID
        self.isBottomSide = isBottomSide
    }

    enum CodingKeys: String, CodingKey {
        case id, number, position, size, shape, isThroughHole, drill, cornerRadius, netID, isBottomSide
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        number = try c.decodeIfPresent(String.self, forKey: .number) ?? ""
        position = try c.decodeIfPresent(Vec2.self, forKey: .position) ?? Vec2(0, 0)
        size = try c.decodeIfPresent(Size2.self, forKey: .size) ?? Size2(1, 1)
        shape = try c.decodeIfPresent(PadShape.self, forKey: .shape) ?? .rectangle
        isThroughHole = try c.decodeIfPresent(Bool.self, forKey: .isThroughHole) ?? false
        drill = try c.decodeIfPresent(Double.self, forKey: .drill) ?? 0
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0
        netID = try c.decodeIfPresent(UUID.self, forKey: .netID)
        isBottomSide = try c.decodeIfPresent(Bool.self, forKey: .isBottomSide) ?? false
    }

    public var boundingBox: Box { Box(center: position, size: size) }

    /// 焊盘出现在哪些铜层上。
    public func copperLayers() -> [LayerID] {
        if isThroughHole { return LayerID.copperLayers }
        return [isBottomSide ? .bottomCopper : .topCopper]
    }

    public func sits(on layer: LayerID) -> Bool {
        guard layer.isCopper else { return false }
        if isThroughHole { return true }
        return layer == (isBottomSide ? .bottomCopper : .topCopper)
    }

    /// 命中测试：点是否落在焊盘形状内（tolerance 为外扩容差，mm）。
    public func contains(_ p: Vec2, tolerance: Double = 0) -> Bool {
        let hw = size.width / 2
        let hh = size.height / 2
        let dx = abs(p.x - position.x)
        let dy = abs(p.y - position.y)

        switch shape {
        case .circle:
            let r = min(hw, hh) + tolerance
            return dx * dx + dy * dy <= r * r

        case .oval:
            let r = min(hw, hh) + tolerance
            if size.width >= size.height {
                let half = max(0, hw - size.height / 2)
                let cx = min(dx, half)
                let ex = dx - cx
                return ex * ex + dy * dy <= r * r
            } else {
                let half = max(0, hh - size.width / 2)
                let cy = min(dy, half)
                let ey = dy - cy
                return dx * dx + ey * ey <= r * r
            }

        case .roundRect:
            let r = min(cornerRadius, min(hw, hh))
            let qx = dx - (hw - r)
            let qy = dy - (hh - r)
            let outside = Vec2(max(qx, 0), max(qy, 0)).length
            let inside = min(max(qx, qy), 0)
            let signedDistance = outside + inside - r
            return signedDistance <= tolerance

        case .rectangle:
            return dx <= hw + tolerance && dy <= hh + tolerance
        }
    }
}

// MARK: - Component

/// 元器件（封装实例）。pads 使用绝对坐标，旋转与移动会同步更新焊盘位置。
public struct Component: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var reference: String
    public var value: String
    public var footprint: String
    /// 器件原点（本体中心）的绝对坐标。
    public var position: Vec2
    /// 旋转角度（度），MVP 约定为 0 / 90 / 180 / 270。
    public var rotation: Double
    /// 丝印本体外框尺寸（已按当前旋转方向换算）。
    public var body: Size2
    public var pads: [Pad]

    public init(
        id: UUID = UUID(),
        reference: String,
        value: String,
        footprint: String,
        position: Vec2,
        rotation: Double = 0,
        body: Size2,
        pads: [Pad]
    ) {
        self.id = id
        self.reference = reference
        self.value = value
        self.footprint = footprint
        self.position = position
        self.rotation = rotation
        self.body = body
        self.pads = pads
    }

    public var isThroughHole: Bool { pads.contains { $0.isThroughHole } }
    public var typeLabel: String { isThroughHole ? "插件 THT" : "贴片 SMD" }

    public var bodyBox: Box { Box(center: position, size: body) }

    public var boundingBox: Box {
        var b = bodyBox
        for p in pads { b = b.union(p.boundingBox) }
        return b
    }

    public func pad(withID id: UUID) -> Pad? { pads.first { $0.id == id } }
    public func pad(number: String) -> Pad? { pads.first { $0.number == number } }
}

// MARK: - Track

/// 铜箔走线（一段直线）。
public struct Track: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var layer: LayerID
    public var start: Vec2
    public var end: Vec2
    public var width: Double
    public var netID: UUID?

    public init(
        id: UUID = UUID(),
        layer: LayerID = .topCopper,
        start: Vec2,
        end: Vec2,
        width: Double,
        netID: UUID? = nil
    ) {
        self.id = id
        self.layer = layer
        self.start = start
        self.end = end
        self.width = width
        self.netID = netID
    }

    public var length: Double { start.distance(to: end) }
    public var midpoint: Vec2 { (start + end) / 2 }
    public var boundingBox: Box { Box(start, end).expanded(by: width / 2) }

    /// 点到走线中心线的距离。
    public func centerlineDistance(to p: Vec2) -> Double {
        Geometry.pointSegmentDistance(p, start, end).distance
    }

    /// 点到走线铜箔边缘的距离（在铜箔内部为负）。
    public func distance(to p: Vec2) -> Double {
        centerlineDistance(to: p) - width / 2
    }
}

// MARK: - Via

/// 贯通顶层与底层的过孔。
public struct Via: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var position: Vec2
    public var diameter: Double
    public var drill: Double
    public var netID: UUID?
    /// 盲埋孔起止层（0.5）：nil 表示贯通孔（顶层 ↔ 底层）。仅当 `spanStart` / `spanEnd` 同时非 nil 且不相邻于整板时才为盲孔/埋孔。
    public var spanStart: LayerID?
    public var spanEnd: LayerID?

    public init(id: UUID = UUID(), position: Vec2, diameter: Double = 0.6, drill: Double = 0.3, netID: UUID? = nil,
                spanStart: LayerID? = nil, spanEnd: LayerID? = nil) {
        self.id = id
        self.position = position
        self.diameter = diameter
        self.drill = drill
        self.netID = netID
        self.spanStart = spanStart
        self.spanEnd = spanEnd
    }

    public var annularRing: Double { max(0, (diameter - drill) / 2) }
    public var boundingBox: Box { Box(center: position, size: Size2(diameter, diameter)) }

    /// 是否有自定义层跨（盲孔 / 埋孔）。
    public var hasCustomSpan: Bool { spanStart != nil && spanEnd != nil }

    /// 起止层的铜层序号（顶层=0，内层 1…，底层最大）。
    public var spanCopperRange: (start: LayerID, end: LayerID) {
        guard let s = spanStart, let e = spanEnd else { return (.topCopper, .bottomCopper) }
        return (s, e)
    }

    /// 该过孔是否跨接 `layer` 这一铜层（用于 DRC / 渲染 / 连接性）。
    public func spans(_ layer: LayerID) -> Bool {
        guard let s = spanStart, let e = spanEnd else { return true }
        let order = LayerID.copperLayers
        guard let a = order.firstIndex(of: s), let b = order.firstIndex(of: e), let l = order.firstIndex(of: layer) else { return true }
        return l >= min(a, b) && l <= max(a, b)
    }

    /// 类型描述：通孔 / 盲孔（顶层→In1） / 埋孔（In1→In2）。
    public var spanLabel: String {
        guard let s = spanStart, let e = spanEnd else { return "贯通孔" }
        let top = s == .topCopper || e == .topCopper
        let bottom = s == .bottomCopper || e == .bottomCopper
        let kind = (top || bottom) ? "盲孔" : "埋孔"
        return "\(kind)（\(s.shortName) ↔ \(e.shortName)）"
    }
}

// MARK: - Net

public struct Net: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

// MARK: - Board shape

/// 板框：圆角矩形，或任意多边形轮廓（`outline` 非空时优先使用多边形）。
public struct BoardShape: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double
    public var cornerRadius: Double
    /// 任意板框轮廓（顺时针或逆时针折线，mm，首尾不重复）。为 nil 表示圆角矩形。
    public var outline: [Vec2]?

    public init(width: Double = 60, height: Double = 40, cornerRadius: Double = 2, outline: [Vec2]? = nil) {
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
        self.outline = outline
    }

    enum CodingKeys: String, CodingKey { case width, height, cornerRadius, outline }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 60
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 40
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 2
        outline = try c.decodeIfPresent([Vec2].self, forKey: .outline)
    }

    public var isCustomOutline: Bool { (outline?.count ?? 0) >= 3 }

    public var box: Box {
        if let outline, outline.count >= 3 {
            var minX = outline[0].x, maxX = outline[0].x, minY = outline[0].y, maxY = outline[0].y
            for p in outline.dropFirst() {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return Box(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
        }
        return Box(minX: 0, minY: 0, maxX: width, maxY: height)
    }

    /// 轮廓折线（多边形板返回自定义轮廓，否则为圆角矩形近似折线；顺时针，首尾不重复）。
    public func outlinePoints(cornerSegments: Int = 10) -> [Vec2] {
        if let outline, outline.count >= 3 {
            return outline
        }
        let r = min(max(cornerRadius, 0), min(width, height) / 2)
        if r <= 0.0001 {
            return [Vec2(0, 0), Vec2(width, 0), Vec2(width, height), Vec2(0, height)]
        }
        let centers = [
            Vec2(width - r, r),
            Vec2(width - r, height - r),
            Vec2(r, height - r),
            Vec2(r, r)
        ]
        let startAngles: [Double] = [-90, 0, 90, 180]
        var points: [Vec2] = []
        let segments = max(1, cornerSegments)
        for (i, c) in centers.enumerated() {
            for k in 0...segments {
                let angle = (startAngles[i] + 90 * Double(k) / Double(segments)) * .pi / 180
                points.append(Vec2(c.x + r * cos(angle), c.y + r * sin(angle)))
            }
        }
        return points
    }

    /// 点是否在板内（多边形板按射线法判断，边界算在内）。
    public func contains(_ p: Vec2) -> Bool {
        if let outline, outline.count >= 3 {
            return Geometry.pointInPolygon(p, outline) || Geometry.pointOnPolygonBoundary(p, outline)
        }
        return box.contains(p)
    }

    /// 点是否在板内且距板边至少 `margin`（mm）。
    public func contains(_ p: Vec2, margin: Double) -> Bool {
        if let outline, outline.count >= 3 {
            guard Geometry.pointInPolygon(p, outline) else { return false }
            return Geometry.polygonBoundaryDistance(p, outline) >= margin - 1e-9
        }
        return box.inset(by: margin).contains(p)
    }

    /// 多边形板框面积（mm²）。
    public var area: Double {
        if let outline, outline.count >= 3 {
            return Geometry.polygonArea(outline)
        }
        return width * height
    }
}

// MARK: - Design rules

public struct DesignRules: Codable, Equatable, Sendable {
    /// 当前走线宽度（mm）
    public var trackWidth: Double
    /// 铜与铜之间的最小安全间距（mm）
    public var clearance: Double
    /// 铜到板边的安全距离（mm）
    public var edgeClearance: Double
    /// 默认过孔外径 / 钻孔（mm）
    public var viaDiameter: Double
    public var viaDrill: Double
    /// 栅格尺寸（mm）
    public var grid: Double
    /// 允许的最小线宽 / 最小孔（mm）
    public var minTrackWidth: Double
    public var minDrill: Double
    /// 铜层数量（2 / 4 / 6），决定使用多少个内层。
    public var copperLayerCount: Int
    /// 导出与绘图时是否为走线端点自动生成泪滴。
    public var teardropsEnabled: Bool
    /// 走线完成时是否启用推挤（推开挡路的不同网络走线）。
    public var pushShoveEnabled: Bool
    /// 层叠结构（0.4：铜厚/介质厚度/介电常数，用于阻抗估算）。nil 时使用默认 1.6mm 双面板。
    public var stackup: Stackup?
    /// 网络类（0.4）：按名称通配符匹配网络，覆盖线宽/间距规则。
    public var netClasses: [NetClass]
    /// 差分对最大允许长度偏差（mm，0.5）；DRC 检查，skew 超过即报错。设为 0 关闭该检查。
    public var diffPairMaxSkew: Double
    /// 自定义 DRC 规则（0.5）。
    public var customRules: [DRCRule]
    /// ERC 规则开关（0.5）。
    public var ercRules: ERCRuleSet
    /// 交互式走线遇阻挡时自动打孔换层（0.5）。
    public var autoViaEnabled: Bool

    public init(
        trackWidth: Double = 0.3,
        clearance: Double = 0.2,
        edgeClearance: Double = 0.25,
        viaDiameter: Double = 0.7,
        viaDrill: Double = 0.35,
        grid: Double = 0.5,
        minTrackWidth: Double = 0.15,
        minDrill: Double = 0.2,
        copperLayerCount: Int = 2,
        teardropsEnabled: Bool = false,
        pushShoveEnabled: Bool = true,
        stackup: Stackup? = nil,
        netClasses: [NetClass] = [],
        diffPairMaxSkew: Double = 0.5,
        customRules: [DRCRule] = [],
        ercRules: ERCRuleSet = ERCRuleSet(),
        autoViaEnabled: Bool = true
    ) {
        self.trackWidth = trackWidth
        self.clearance = clearance
        self.edgeClearance = edgeClearance
        self.viaDiameter = viaDiameter
        self.viaDrill = viaDrill
        self.grid = grid
        self.minTrackWidth = minTrackWidth
        self.minDrill = minDrill
        self.copperLayerCount = copperLayerCount
        self.teardropsEnabled = teardropsEnabled
        self.pushShoveEnabled = pushShoveEnabled
        self.stackup = stackup
        self.netClasses = netClasses
        self.diffPairMaxSkew = diffPairMaxSkew
        self.customRules = customRules
        self.ercRules = ercRules
        self.autoViaEnabled = autoViaEnabled
    }

    enum CodingKeys: String, CodingKey {
        case trackWidth, clearance, edgeClearance, viaDiameter, viaDrill, grid, minTrackWidth, minDrill
        case copperLayerCount, teardropsEnabled, pushShoveEnabled
        case stackup, netClasses
        case diffPairMaxSkew, customRules, ercRules, autoViaEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackWidth = try c.decodeIfPresent(Double.self, forKey: .trackWidth) ?? 0.3
        clearance = try c.decodeIfPresent(Double.self, forKey: .clearance) ?? 0.2
        edgeClearance = try c.decodeIfPresent(Double.self, forKey: .edgeClearance) ?? 0.25
        viaDiameter = try c.decodeIfPresent(Double.self, forKey: .viaDiameter) ?? 0.7
        viaDrill = try c.decodeIfPresent(Double.self, forKey: .viaDrill) ?? 0.35
        grid = try c.decodeIfPresent(Double.self, forKey: .grid) ?? 0.5
        minTrackWidth = try c.decodeIfPresent(Double.self, forKey: .minTrackWidth) ?? 0.15
        minDrill = try c.decodeIfPresent(Double.self, forKey: .minDrill) ?? 0.2
        let count = try c.decodeIfPresent(Int.self, forKey: .copperLayerCount) ?? 2
        copperLayerCount = (count == 4 || count == 6) ? count : 2
        teardropsEnabled = try c.decodeIfPresent(Bool.self, forKey: .teardropsEnabled) ?? false
        pushShoveEnabled = try c.decodeIfPresent(Bool.self, forKey: .pushShoveEnabled) ?? true
        stackup = try c.decodeIfPresent(Stackup.self, forKey: .stackup)
        netClasses = try c.decodeIfPresent([NetClass].self, forKey: .netClasses) ?? []
        diffPairMaxSkew = try c.decodeIfPresent(Double.self, forKey: .diffPairMaxSkew) ?? 0.5
        customRules = try c.decodeIfPresent([DRCRule].self, forKey: .customRules) ?? []
        ercRules = try c.decodeIfPresent(ERCRuleSet.self, forKey: .ercRules) ?? ERCRuleSet()
        autoViaEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoViaEnabled) ?? true
    }

    /// 按网络名匹配网络类（先精确/最长模式优先，后者覆盖）。
    public func netClass(for netName: String) -> NetClass? {
        var best: NetClass?
        var bestScore = -1
        for nc in netClasses where nc.matches(netName) {
            let score = nc.patterns.map(\.count).max() ?? 0
            if score > bestScore { bestScore = score; best = nc }
        }
        return best
    }

    /// 指定网络的走线宽度（网络类优先，否则规则默认）。
    public func trackWidth(for netName: String) -> Double {
        netClass(for: netName)?.trackWidth ?? trackWidth
    }

    /// 指定网络的间距（网络类优先，否则规则默认）。
    public func clearance(for netName: String) -> Double {
        max(clearance, netClass(for: netName)?.clearance ?? clearance)
    }

    /// 当前生效的层叠（未显式设置时按铜层数生成默认叠层）。
    public var effectiveStackup: Stackup {
        stackup ?? Stackup.defaultStackup(copperLayers: copperLayerCount)
    }

    /// 当前板子实际使用的铜层（按顶到底顺序）。
    public var activeCopperLayers: [LayerID] {
        switch copperLayerCount {
        case 4: return [.topCopper, .inner1, .inner2, .bottomCopper]
        case 6: return LayerID.copperLayers
        default: return [.topCopper, .bottomCopper]
        }
    }
}

// MARK: - Design document

/// 一份 PCB 工程文档（值类型，可直接用于撤销/重做的快照）。
public struct Design: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 3

    public var formatVersion: Int
    public var name: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var board: BoardShape
    public var rules: DesignRules
    public var nets: [Net]
    public var components: [Component]
    public var tracks: [Track]
    public var vias: [Via]
    /// 手写批注（PKDrawing 序列化后的数据），仅 iOS 端读写。
    public var annotationData: Data?
    /// 覆铜 / 铺铜区域（0.3）。
    public var pours: [CopperPour]
    /// 禁止区域（Keepout，0.3）。
    public var keepouts: [KeepoutZone]
    /// 差分对定义（0.3）。
    public var diffPairs: [DifferentialPair]
    /// 原理图（0.3，可选）。
    public var schematic: Schematic?
    /// 丝印/机械文字（0.5）。
    public var texts: [BoardText]
    /// 尺寸标注（0.5，随工程持久化）。
    public var dimensions: [DimensionAnnotation]
    /// 层次化原理图（0.5，多图纸，可选）。
    public var hierarchy: Hierarchy?

    public init(
        name: String = "未命名工程",
        board: BoardShape = BoardShape(),
        rules: DesignRules = DesignRules(),
        nets: [Net] = [],
        components: [Component] = [],
        tracks: [Track] = [],
        vias: [Via] = [],
        annotationData: Data? = nil,
        pours: [CopperPour] = [],
        keepouts: [KeepoutZone] = [],
        diffPairs: [DifferentialPair] = [],
        schematic: Schematic? = nil,
        texts: [BoardText] = [],
        dimensions: [DimensionAnnotation] = [],
        hierarchy: Hierarchy? = nil,
        formatVersion: Int = Design.currentFormatVersion,
        createdAt: Date = Date(),
        modifiedAt: Date = Date()
    ) {
        self.formatVersion = formatVersion
        self.name = name
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.board = board
        self.rules = rules
        self.nets = nets
        self.components = components
        self.tracks = tracks
        self.vias = vias
        self.annotationData = annotationData
        self.pours = pours
        self.keepouts = keepouts
        self.diffPairs = diffPairs
        self.schematic = schematic
        self.texts = texts
        self.dimensions = dimensions
        self.hierarchy = hierarchy
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion, name, createdAt, modifiedAt, board, rules, nets, components, tracks, vias, annotationData
        case pours, keepouts, diffPairs, schematic, texts, dimensions, hierarchy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? Design.currentFormatVersion
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "未命名工程"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Date()
        board = try c.decodeIfPresent(BoardShape.self, forKey: .board) ?? BoardShape()
        rules = try c.decodeIfPresent(DesignRules.self, forKey: .rules) ?? DesignRules()
        nets = try c.decodeIfPresent([Net].self, forKey: .nets) ?? []
        components = try c.decodeIfPresent([Component].self, forKey: .components) ?? []
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
        vias = try c.decodeIfPresent([Via].self, forKey: .vias) ?? []
        annotationData = try c.decodeIfPresent(Data.self, forKey: .annotationData)
        pours = try c.decodeIfPresent([CopperPour].self, forKey: .pours) ?? []
        keepouts = try c.decodeIfPresent([KeepoutZone].self, forKey: .keepouts) ?? []
        diffPairs = try c.decodeIfPresent([DifferentialPair].self, forKey: .diffPairs) ?? []
        schematic = try c.decodeIfPresent(Schematic.self, forKey: .schematic)
        texts = try c.decodeIfPresent([BoardText].self, forKey: .texts) ?? []
        dimensions = try c.decodeIfPresent([DimensionAnnotation].self, forKey: .dimensions) ?? []
        hierarchy = try c.decodeIfPresent(Hierarchy.self, forKey: .hierarchy)
    }
}

// MARK: - Lookup helpers

extension Design {
    public func net(withID id: UUID?) -> Net? {
        guard let id else { return nil }
        return nets.first { $0.id == id }
    }

    public func netName(for id: UUID?) -> String {
        guard let id else { return "未分配网络" }
        return nets.first { $0.id == id }?.name ?? "未知网络"
    }

    public func net(withName name: String) -> Net? {
        nets.first { $0.name == name }
    }

    public var allPads: [Pad] {
        components.flatMap { $0.pads }
    }

    public var stats: DesignStats {
        DesignStats(
            componentCount: components.count,
            padCount: components.reduce(0) { $0 + $1.pads.count },
            trackCount: tracks.count,
            viaCount: vias.count,
            netCount: nets.count,
            totalTrackLength: tracks.reduce(0) { $0 + $1.length }
        )
    }
}

public struct DesignStats: Equatable, Sendable {
    public var componentCount: Int
    public var padCount: Int
    public var trackCount: Int
    public var viaCount: Int
    public var netCount: Int
    /// 走线总长（mm）
    public var totalTrackLength: Double

    public init(componentCount: Int = 0, padCount: Int = 0, trackCount: Int = 0, viaCount: Int = 0, netCount: Int = 0, totalTrackLength: Double = 0) {
        self.componentCount = componentCount
        self.padCount = padCount
        self.trackCount = trackCount
        self.viaCount = viaCount
        self.netCount = netCount
        self.totalTrackLength = totalTrackLength
    }
}