import Foundation

// MARK: - 覆铜 / 铺铜

/// 覆铜（铺铜）区域：在指定铜层上按填充线生成同网络铜皮。
public struct CopperPour: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var netID: UUID?
    public var layer: LayerID
    /// 多边形轮廓（mm，首尾不重复）。
    public var outline: [Vec2]
    /// 与不同网络铜箔的安全间距（mm）。
    public var clearance: Double
    /// 填充线间距（mm）；<= 0 表示实心填充（线距 = 线宽）。
    public var hatchSpacing: Double
    /// 填充线宽（mm）。
    public var hatchWidth: Double
    /// 优先级（数字大者先填充；暂用于排序显示）。
    public var priority: Int
    /// 挖空多边形（覆铜内的孔洞，0.4）。
    public var cutouts: [[Vec2]]
    /// 热焊盘（同网络通孔焊盘/过孔用十字连接代替全连接，0.4）。
    public var thermalRelief: Bool
    /// 孤岛移除（不与任何同网络焊盘/过孔相连的填充块会被丢弃，0.4）。
    public var islandRemoval: Bool

    public init(
        id: UUID = UUID(),
        netID: UUID? = nil,
        layer: LayerID = .topCopper,
        outline: [Vec2],
        clearance: Double = 0.3,
        hatchSpacing: Double = 0,
        hatchWidth: Double = 0.3,
        priority: Int = 0,
        cutouts: [[Vec2]] = [],
        thermalRelief: Bool = false,
        islandRemoval: Bool = true
    ) {
        self.id = id
        self.netID = netID
        self.layer = layer
        self.outline = outline
        self.clearance = clearance
        self.hatchSpacing = hatchSpacing
        self.hatchWidth = hatchWidth
        self.priority = priority
        self.cutouts = cutouts
        self.thermalRelief = thermalRelief
        self.islandRemoval = islandRemoval
    }

    enum CodingKeys: String, CodingKey {
        case id, netID, layer, outline, clearance, hatchSpacing, hatchWidth, priority
        case cutouts, thermalRelief, islandRemoval
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        netID = try c.decodeIfPresent(UUID.self, forKey: .netID)
        layer = try c.decodeIfPresent(LayerID.self, forKey: .layer) ?? .topCopper
        outline = try c.decodeIfPresent([Vec2].self, forKey: .outline) ?? []
        clearance = try c.decodeIfPresent(Double.self, forKey: .clearance) ?? 0.3
        hatchSpacing = try c.decodeIfPresent(Double.self, forKey: .hatchSpacing) ?? 0
        hatchWidth = try c.decodeIfPresent(Double.self, forKey: .hatchWidth) ?? 0.3
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        cutouts = try c.decodeIfPresent([[Vec2]].self, forKey: .cutouts) ?? []
        thermalRelief = try c.decodeIfPresent(Bool.self, forKey: .thermalRelief) ?? false
        islandRemoval = try c.decodeIfPresent(Bool.self, forKey: .islandRemoval) ?? true
    }

    public var isSolid: Bool { hatchSpacing <= 0 }
    public var area: Double { Geometry.polygonArea(outline) }
    public var centroid: Vec2 { Geometry.polygonCentroid(outline) }
}

/// 铺铜生成的一段填充铜线。
public struct PourStroke: Equatable, Sendable {
    public var start: Vec2
    public var end: Vec2
    public var width: Double
    public var layer: LayerID
    public var pourID: UUID
    public var netID: UUID?

    public init(start: Vec2, end: Vec2, width: Double, layer: LayerID, pourID: UUID, netID: UUID?) {
        self.start = start
        self.end = end
        self.width = width
        self.layer = layer
        self.pourID = pourID
        self.netID = netID
    }
}

/// 铺铜填充算法：水平扫描线裁剪到多边形，再扣除不同网络的焊盘/过孔/走线障碍。
public enum CopperPourEngine {

    /// 生成某个铺铜的全部填充线（纯水平线段，带线宽）。
    public static func fillStrokes(design: Design, pour: CopperPour, spacing step: Double? = nil) -> [PourStroke] {
        guard pour.outline.count >= 3, pour.layer.isCopper else { return [] }
        let w = max(pour.hatchWidth, 0.05)
        let spacing = step ?? (pour.hatchSpacing > 0 ? max(pour.hatchSpacing, w * 0.5) : w)
        let bounds = boundingBox(of: pour.outline)
        let clearance = pour.clearance + w / 2

        // 禁止区域标记为 noPours 时，铺铜不生成
        for k in design.keepouts where k.noPours && k.applies(to: pour.layer) {
            if Geometry.polygonContains(pour.centroid, k.outline) { return [] }
            if Geometry.segmentIntersectsPolygon(pour.outline[0], pour.outline[pour.outline.count / 2], k.outline) {
                // 轮廓与禁止区相交：逐条扫描线裁剪掉禁止区内部即可，不整体取消
                break
            }
        }

        // 热焊盘：同网络通孔焊盘 / 过孔外圈留出间隙，再用十字辐条连接
        var thermals: [(center: Vec2, padRadius: Double, gapRadius: Double)] = []
        if pour.thermalRelief, let net = pour.netID {
            for v in design.vias where v.netID == net {
                let padR = v.diameter / 2
                thermals.append((v.position, padR, padR + max(pour.clearance, 0.2) + w))
            }
            for c in design.components {
                for p in c.pads where p.isThroughHole && p.netID == net && p.sits(on: pour.layer) {
                    let padR = min(p.size.width, p.size.height) / 2
                    thermals.append((p.position, padR, padR + max(pour.clearance, 0.2) + w))
                }
            }
        }

        var strokes: [PourStroke] = []
        var y = bounds.minY + spacing / 2
        var guardCount = 0
        while y <= bounds.maxY && guardCount < 20000 {
            guardCount += 1
            defer { y += spacing }
            var spans = polygonSpans(pour.outline, atY: y)
            guard !spans.isEmpty else { continue }

            // 挖空多边形
            for hole in pour.cutouts where hole.count >= 3 {
                for cut in polygonSpans(hole, atY: y) {
                    spans = subtract(spans, cut)
                    if spans.isEmpty { break }
                }
                if spans.isEmpty { break }
            }
            if spans.isEmpty { continue }

            // 扣除障碍（不同网络铜箔 + 禁止区）
            let obstacles = blockedIntervals(design: design, pour: pour, y: y, clearance: clearance)
            for ob in obstacles {
                spans = subtract(spans, ob)
                if spans.isEmpty { break }
            }
            // 热焊盘间隙
            if !spans.isEmpty {
                for th in thermals {
                    let dy = abs(y - th.center.y)
                    guard dy < th.gapRadius else { continue }
                    let dx = (th.gapRadius * th.gapRadius - dy * dy).squareRoot()
                    spans = subtract(spans, (th.center.x - dx, th.center.x + dx))
                    if spans.isEmpty { break }
                }
            }
            for (a, b) in spans where b - a > 0.05 {
                strokes.append(PourStroke(start: Vec2(a, y), end: Vec2(b, y), width: w, layer: pour.layer, pourID: pour.id, netID: pour.netID))
            }
        }

        // 热焊盘十字辐条
        if !thermals.isEmpty {
            let spokeW = max(w * 1.2, 0.2)
            for th in thermals {
                let c = th.center
                let r0 = th.padRadius, r1 = th.gapRadius
                strokes.append(PourStroke(start: Vec2(c.x + r0, c.y), end: Vec2(c.x + r1, c.y), width: spokeW, layer: pour.layer, pourID: pour.id, netID: pour.netID))
                strokes.append(PourStroke(start: Vec2(c.x - r0, c.y), end: Vec2(c.x - r1, c.y), width: spokeW, layer: pour.layer, pourID: pour.id, netID: pour.netID))
                strokes.append(PourStroke(start: Vec2(c.x, c.y + r0), end: Vec2(c.x, c.y + r1), width: spokeW, layer: pour.layer, pourID: pour.id, netID: pour.netID))
                strokes.append(PourStroke(start: Vec2(c.x, c.y - r0), end: Vec2(c.x, c.y - r1), width: spokeW, layer: pour.layer, pourID: pour.id, netID: pour.netID))
            }
        }

        // 孤岛移除
        if pour.islandRemoval {
            strokes = removeIslands(design: design, pour: pour, strokes: strokes, spacing: spacing, width: w)
        }
        return strokes
    }

    /// 孤岛移除：把填充线按「相邻 + 有重叠」并查集成块，只保留能碰到同网络焊盘/过孔的块。
    static func removeIslands(design: Design, pour: CopperPour, strokes: [PourStroke], spacing: Double, width: Double) -> [PourStroke] {
        let n = strokes.count
        guard n > 0, n <= 2500 else { return strokes }
        guard let net = pour.netID else { return strokes }

        var anchors: [Vec2] = []
        for v in design.vias where v.netID == net && v.position.x >= 0 { anchors.append(v.position) }
        for c in design.components {
            for p in c.pads where p.netID == net && p.sits(on: pour.layer) { anchors.append(p.position) }
        }
        guard !anchors.isEmpty else { return strokes }

        var parent = Array(0..<n)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r { r = parent[r] }
            var c = x
            while parent[c] != c { let nx = parent[c]; parent[c] = r; c = nx }
            return r
        }
        let order = (0..<n).sorted { strokes[$0].start.y < strokes[$1].start.y }
        let rowTol = spacing * 1.5 + width
        for ii in 0..<n {
            let i = order[ii]
            let si = strokes[i]
            var jj = ii + 1
            while jj < n {
                let j = order[jj]
                let sj = strokes[j]
                if sj.start.y - si.start.y > rowTol { break }
                if sj.start.x <= si.end.x + width && sj.end.x >= si.start.x - width {
                    let ra = find(i), rb = find(j)
                    if ra != rb { parent[ra] = rb }
                }
                jj += 1
            }
        }
        // 每条锚点找最近的填充线（水平线段点距）
        let tol = rowTol
        var anchoredRoots = Set<Int>()
        for a in anchors {
            var best = -1
            var bestD = tol
            for i in 0..<n {
                let s = strokes[i]
                let dy = abs(a.y - s.start.y)
                if dy > bestD { continue }
                let dx = max(s.start.x - a.x, 0, a.x - s.end.x)
                let d = hypot(dx, dy)
                if d <= bestD { bestD = d; best = i }
            }
            if best >= 0 { anchoredRoots.insert(find(best)) }
        }
        if anchoredRoots.isEmpty { return [] }
        var out: [PourStroke] = []
        out.reserveCapacity(n)
        for i in 0..<n where anchoredRoots.contains(find(i)) { out.append(strokes[i]) }
        return out
    }

    /// 整块板子所有铺铜的填充线。
    public static func allStrokes(design: Design) -> [PourStroke] {
        var result: [PourStroke] = []
        for p in design.pours.sorted(by: { $0.priority > $1.priority }) {
            result.append(contentsOf: fillStrokes(design: design, pour: p))
        }
        return result
    }

    // MARK: 扫描线

    static func boundingBox(of poly: [Vec2]) -> Box {
        var minX = poly[0].x, maxX = poly[0].x, minY = poly[0].y, maxY = poly[0].y
        for p in poly.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return Box(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    /// 水平线 y 与多边形相交得到的若干 x 区间（奇偶规则）。
    static func polygonSpans(_ poly: [Vec2], atY y: Double) -> [(Double, Double)] {
        var xs: [Double] = []
        let n = poly.count
        for i in 0..<n {
            let a = poly[i]
            let b = poly[(i + 1) % n]
            // 半开区间避免顶点重复计数
            let lo = min(a.y, b.y), hi = max(a.y, b.y)
            if y < lo - 1e-12 || y >= hi + 1e-12 { continue }
            if abs(b.y - a.y) < 1e-12 { continue }
            let t = (y - a.y) / (b.y - a.y)
            xs.append(a.x + (b.x - a.x) * t)
        }
        xs.sort()
        var spans: [(Double, Double)] = []
        var i = 0
        while i + 1 < xs.count {
            spans.append((xs[i], xs[i + 1]))
            i += 2
        }
        return spans
    }

    /// 某条扫描线上被障碍挡住的 x 区间。
    static func blockedIntervals(design: Design, pour: CopperPour, y: Double, clearance: Double) -> [(Double, Double)] {
        var out: [(Double, Double)] = []

        // 过孔（所有层都是贯通孔）
        for v in design.vias where !DRCEngine.sameNet(v.netID, pour.netID) {
            let r = v.diameter / 2 + clearance
            let dy = abs(y - v.position.y)
            if dy < r {
                let dx = (r * r - dy * dy).squareRoot()
                out.append((v.position.x - dx, v.position.x + dx))
            }
        }
        // 焊盘（位于该层的焊盘）
        for c in design.components {
            for p in c.pads where p.sits(on: pour.layer) && !DRCEngine.sameNet(p.netID, pour.netID) {
                if p.shape == .circle {
                    let r = min(p.size.width, p.size.height) / 2 + clearance
                    let dy = abs(y - p.position.y)
                    if dy < r {
                        let dx = (r * r - dy * dy).squareRoot()
                        out.append((p.position.x - dx, p.position.x + dx))
                    }
                } else {
                    let b = p.boundingBox.expanded(by: clearance)
                    if y >= b.minY && y <= b.maxY {
                        out.append((b.minX, b.maxX))
                    }
                }
            }
        }
        // 走线（按同层不同网络的线段包围盒扣除；近似：逐段展开矩形）
        for t in design.tracks where t.layer == pour.layer && !DRCEngine.sameNet(t.netID, pour.netID) {
            let b = t.boundingBox.expanded(by: clearance)
            if y >= b.minY && y <= b.maxY {
                // 计算走线在该 y 处的 x 范围（水平/垂直/斜线近似用线性插值）
                let a = t.start, e = t.end
                if abs(e.y - a.y) < 1e-9 {
                    out.append((b.minX, b.maxX))
                } else if abs(e.x - a.x) < 1e-9 {
                    if y >= min(a.y, e.y) - clearance && y <= max(a.y, e.y) + clearance {
                        out.append((a.x - t.width / 2 - clearance, a.x + t.width / 2 + clearance))
                    }
                } else {
                    let tt = (y - a.y) / (e.y - a.y)
                    let cx = a.x + (e.x - a.x) * tt
                    let hw = (b.maxX - b.minX) / 2
                    out.append((cx - hw, cx + hw))
                }
            }
        }
        // 禁止区（noPours）
        for k in design.keepouts where k.noPours && k.applies(to: pour.layer) {
            out.append(contentsOf: polygonSpans(k.outline, atY: y))
        }
        return out
    }

    static func subtract(_ spans: [(Double, Double)], _ cut: (Double, Double)) -> [(Double, Double)] {
        var result: [(Double, Double)] = []
        let (c0, c1) = cut
        for (a, b) in spans {
            if c1 <= a || c0 >= b {
                result.append((a, b))
                continue
            }
            if c0 > a { result.append((a, c0)) }
            if c1 < b { result.append((c1, b)) }
        }
        return result
    }
}

// MARK: - 禁止区域

/// 禁止区域（Keepout）：在其范围内禁止走线 / 过孔 / 铺铜。
public struct KeepoutZone: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var outline: [Vec2]
    /// 生效的铜层；为空表示所有铜层。
    public var layers: [LayerID]
    public var noTracks: Bool
    public var noVias: Bool
    public var noPours: Bool

    public init(
        id: UUID = UUID(),
        name: String = "禁止区域",
        outline: [Vec2],
        layers: [LayerID] = [],
        noTracks: Bool = true,
        noVias: Bool = true,
        noPours: Bool = true
    ) {
        self.id = id
        self.name = name
        self.outline = outline
        self.layers = layers
        self.noTracks = noTracks
        self.noVias = noVias
        self.noPours = noPours
    }

    public func applies(to layer: LayerID) -> Bool {
        layers.isEmpty || layers.contains(layer)
    }

    public func contains(_ p: Vec2) -> Bool {
        Geometry.polygonContains(p, outline)
    }

    public var centroid: Vec2 { Geometry.polygonCentroid(outline) }
    public var area: Double { Geometry.polygonArea(outline) }
}

// MARK: - 差分对

/// 差分对定义：两条网络按固定线宽 / 间距成对布线，并支持等长（蛇形）调节。
public struct DifferentialPair: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var netA: UUID
    public var netB: UUID
    public var width: Double
    public var gap: Double
    public var layer: LayerID

    public init(id: UUID = UUID(), name: String = "DIFF", netA: UUID, netB: UUID, width: Double = 0.2, gap: Double = 0.2, layer: LayerID = .topCopper) {
        self.id = id
        self.name = name
        self.netA = netA
        self.netB = netB
        self.width = width
        self.gap = gap
        self.layer = layer
    }
}

/// 差分对布线 / 等长几何运算。
public enum DifferentialPairEngine {

    /// 把折线沿法线方向偏移 `offset`（正值为行进方向的右侧，y 轴向下坐标系），拐角采用斜接（miter）。
    public static func offsetPolyline(_ path: [Vec2], offset: Double) -> [Vec2] {
        guard path.count >= 2 else { return path }
        var result: [Vec2] = []
        let n = path.count
        var normals: [Vec2] = []
        for i in 0..<(n - 1) {
            let d = path[i + 1] - path[i]
            let len = d.length
            if len < 1e-12 { normals.append(.zero); continue }
            // y 轴向下坐标系中，右侧法线 = (-dy, dx)
            normals.append(Vec2(-d.y / len, d.x / len))
        }
        for i in 0..<n {
            if i == 0 {
                result.append(path[i] + normals[0] * offset)
            } else if i == n - 1 {
                result.append(path[i] + normals[n - 2] * offset)
            } else {
                let n1 = normals[i - 1], n2 = normals[i]
                let miter = n1 + n2
                let len = miter.length
                if len < 1e-9 {
                    result.append(path[i] + n1 * offset)
                } else {
                    let unit = miter / len
                    let cosHalf = unit.dot(n1)
                    let scale = cosHalf > 0.25 ? 1 / cosHalf : 1
                    result.append(path[i] + unit * (offset * scale))
                }
            }
        }
        return result
    }

    /// 由中心线生成一对差分走线（A 在右，B 在左，间距 = gap + width）。
    public static func routePair(path: [Vec2], width: Double, gap: Double) -> (netA: [Vec2], netB: [Vec2]) {
        let half = (gap + width) / 2
        return (offsetPolyline(path, offset: half), offsetPolyline(path, offset: -half))
    }

    /// 两条差分线之间的实际全长差（绝对值）。
    public static func lengthSkew(_ a: [Vec2], _ b: [Vec2]) -> Double {
        abs(RouteEngine.length(of: a) - RouteEngine.length(of: b))
    }

    /// 在折线最长的一段中间插入蛇形绕线，使总长度增加约 `extra`（mm）。
    /// `amplitude` 为蛇形高度，`pitch` 为每个齿的宽度。
    public static func meander(path: [Vec2], extra: Double, amplitude: Double = 1.0, pitch: Double = 1.0) -> [Vec2] {
        guard path.count >= 2, extra > 0.01, amplitude > 0.05, pitch > 0.05 else { return path }
        // 找到最长一段
        var bestIndex = 0
        var bestLen = -1.0
        for i in 0..<(path.count - 1) {
            let l = path[i].distance(to: path[i + 1])
            if l > bestLen { bestLen = l; bestIndex = i }
        }
        let a = path[bestIndex]
        let b = path[bestIndex + 1]
        let len = a.distance(to: b)
        if len < pitch * 2 + 0.1 { return path }
        let dir = (b - a) / len
        let normal = Vec2(-dir.y, dir.x)

        // 每个完整齿的额外长度：两段斜线各 sqrt((pitch/2)^2 + amplitude^2) - pitch/2，再补两段 amplitude 的横向走线
        let halfPitch = pitch / 2
        let slope = (halfPitch * halfPitch + amplitude * amplitude).squareRoot()
        // 齿形：横向0 → 斜上 → 斜下 → 横向0：每齿长度 = 2*slope + (pitch/2 顶宽? 无) 简单方案：矩形齿
        // 矩形齿：上升 amplitude、顶边 pitch、下降 amplitude，水平占用 pitch + 2*amp? 这里用梯形齿：
        // 水平推进 pitch：上斜 slope、下斜 slope，总消耗 2*slope 的横向？为简化，锯齿：每齿水平占用 pitch，长度 = 2*slope
        let perToothExtra = max(2 * slope - pitch, 0.02)
        let teeth = max(1, Int((extra / perToothExtra).rounded()))
        let usable = Double(teeth) * pitch
        guard usable < len - 0.2 else { return path }
        // 用户给的 extra 不足一齿时，按比例缩小 amplitude
        let scale = extra / (Double(teeth) * perToothExtra)
        let amp = amplitude * min(max(scale, 0.05), 1.0)

        let startDist = (len - usable) / 2
        var result: [Vec2] = Array(path.prefix(bestIndex + 1))
        result.append(a + dir * startDist)
        for t in 0..<teeth {
            let base = startDist + Double(t) * pitch
            let mid = base + halfPitch
            let end = base + pitch
            result.append(a + dir * mid + normal * amp)
            result.append(a + dir * end)
        }
        result.append(b)
        result.append(contentsOf: path.suffix(from: bestIndex + 2))
        return result
    }
}

// MARK: - 泪滴

/// 泪滴多边形（走线与焊盘交接处的三角形补强铜箔）。
public struct TeardropPolygon: Equatable, Sendable {
    public var layer: LayerID
    public var netID: UUID?
    public var points: [Vec2]
    public var trackID: UUID?
    public var padID: UUID?
}

public enum TeardropEngine {

    /// 为所有「端点落在同网络焊盘上」的走线计算泪滴（每条走线两端各最多一个）。
    /// 只有当走线线宽明显小于焊盘尺寸时才生成，避免宽线产生畸形铜皮。
    public static func generate(_ design: Design) -> [TeardropPolygon] {
        var result: [TeardropPolygon] = []
        for t in design.tracks where t.layer.isCopper {
            for isStart in [true, false] {
                let end = isStart ? t.start : t.end
                let other = isStart ? t.end : t.start
                let dirToOther = other - end
                let trackLen = dirToOther.length
                guard trackLen > 1e-6 else { continue }
                let dir = dirToOther / trackLen
                // 找到焊盘中心
                guard let (pad, center) = padTouching(end, layer: t.layer, netID: t.netID, design: design) else { continue }
                let halfWidthAlong = padHalfExtent(pad, direction: Vec2(dir.x, dir.y))
                let halfWidthPerp = padHalfExtent(pad, direction: Vec2(-dir.y, dir.x))
                let radius = halfWidthAlong
                let d = center.distance(to: end)
                guard d <= radius + 0.05 else { continue }  // 端点不在焊盘内
                guard t.width * 2.2 < halfWidthPerp * 2 else { continue }
                // 走线从焊盘中心到另一端的距离
                let full = center.distance(to: other)
                let apexDist = min(full, radius + max(radius * 0.8, 0.6))
                guard apexDist > radius + 0.1 else { continue }
                let apex = center + dir * apexDist
                let left = center + Vec2(-dir.y, dir.x) * halfWidthPerp
                let right = center - Vec2(-dir.y, dir.x) * halfWidthPerp
                result.append(TeardropPolygon(layer: t.layer, netID: t.netID, points: [left, apex, right], trackID: t.id, padID: pad.id))
            }
        }
        return result
    }

    static func padTouching(_ p: Vec2, layer: LayerID, netID: UUID?, design: Design) -> (Pad, Vec2)? {
        for c in design.components {
            for pad in c.pads where pad.sits(on: layer) && DRCEngine.sameNet(pad.netID, netID) {
                if pad.position.distance(to: p) <= max(pad.size.width, pad.size.height) / 2 + 0.4 {
                    return (pad, pad.position)
                }
            }
        }
        return nil
    }

    /// 焊盘沿某方向的半宽（射线与焊盘形状的交点距离）。
    static func padHalfExtent(_ pad: Pad, direction: Vec2) -> Double {
        switch pad.shape {
        case .circle:
            return min(pad.size.width, pad.size.height) / 2
        case .roundRect, .rectangle, .oval:
            let hw = pad.size.width / 2
            let hh = pad.size.height / 2
            let dx = abs(direction.x) < 1e-9 ? 1e-9 : abs(direction.x)
            let dy = abs(direction.y) < 1e-9 ? 1e-9 : abs(direction.y)
            let tx = hw / dx
            let ty = hh / dy
            return min(tx, ty)
        }
    }
}