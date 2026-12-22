import Foundation

// MARK: - Layers

/// 图层。MVP 仅包含 PCB 物理层：铜箔、丝印、板框。
public enum LayerID: String, Codable, CaseIterable, Sendable {
    case boardOutline = "Edge.Cuts"
    case topCopper = "F.Cu"
    case bottomCopper = "B.Cu"
    case topSilk = "F.Silkscreen"
    case bottomSilk = "B.Silkscreen"

    public var isCopper: Bool { self == .topCopper || self == .bottomCopper }

    /// 中文名称（用于图层管理面板）。
    public var displayName: String {
        switch self {
        case .topCopper: return "顶层铜箔"
        case .bottomCopper: return "底层铜箔"
        case .topSilk: return "顶层丝印"
        case .bottomSilk: return "底层丝印"
        case .boardOutline: return "板框"
        }
    }

    public var shortName: String {
        switch self {
        case .topCopper: return "F.Cu"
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

    public init(
        id: UUID = UUID(),
        number: String,
        position: Vec2,
        size: Size2,
        shape: PadShape = .rectangle,
        isThroughHole: Bool = false,
        drill: Double = 0,
        cornerRadius: Double = 0,
        netID: UUID? = nil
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
    }

    public var boundingBox: Box { Box(center: position, size: size) }

    /// 焊盘出现在哪些铜层上。
    public func copperLayers() -> [LayerID] {
        isThroughHole ? [.topCopper, .bottomCopper] : [.topCopper]
    }

    public func sits(on layer: LayerID) -> Bool {
        guard layer.isCopper else { return false }
        return isThroughHole || layer == .topCopper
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

    public init(id: UUID = UUID(), position: Vec2, diameter: Double = 0.6, drill: Double = 0.3, netID: UUID? = nil) {
        self.id = id
        self.position = position
        self.diameter = diameter
        self.drill = drill
        self.netID = netID
    }

    public var annularRing: Double { max(0, (diameter - drill) / 2) }
    public var boundingBox: Box { Box(center: position, size: Size2(diameter, diameter)) }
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

/// 板框：圆角矩形（MVP 仅支持矩形板）。
public struct BoardShape: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double
    public var cornerRadius: Double

    public init(width: Double = 60, height: Double = 40, cornerRadius: Double = 2) {
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
    }

    public var box: Box { Box(minX: 0, minY: 0, maxX: width, maxY: height) }

    /// 圆角矩形轮廓的近似折线（顺时针，首尾不重复）。
    public func outlinePoints(cornerSegments: Int = 10) -> [Vec2] {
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

    public init(
        trackWidth: Double = 0.3,
        clearance: Double = 0.2,
        edgeClearance: Double = 0.25,
        viaDiameter: Double = 0.7,
        viaDrill: Double = 0.35,
        grid: Double = 0.5,
        minTrackWidth: Double = 0.15,
        minDrill: Double = 0.2
    ) {
        self.trackWidth = trackWidth
        self.clearance = clearance
        self.edgeClearance = edgeClearance
        self.viaDiameter = viaDiameter
        self.viaDrill = viaDrill
        self.grid = grid
        self.minTrackWidth = minTrackWidth
        self.minDrill = minDrill
    }
}

// MARK: - Design document

/// 一份 PCB 工程文档（值类型，可直接用于撤销/重做的快照）。
public struct Design: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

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

    public init(
        name: String = "未命名工程",
        board: BoardShape = BoardShape(),
        rules: DesignRules = DesignRules(),
        nets: [Net] = [],
        components: [Component] = [],
        tracks: [Track] = [],
        vias: [Via] = [],
        annotationData: Data? = nil,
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
    }

    enum CodingKeys: String, CodingKey {
        case formatVersion, name, createdAt, modifiedAt, board, rules, nets, components, tracks, vias, annotationData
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