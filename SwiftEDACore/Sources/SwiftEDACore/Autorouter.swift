import Foundation

/// 自动布线结果报告。
public struct AutorouteReport: Equatable, Sendable {
    public var connections: Int = 0
    public var routed: Int = 0
    public var failed: Int = 0
    public var tracksAdded: Int = 0
    public var viasAdded: Int = 0
    public var failedNets: [String] = []
    public var elapsed: Double = 0

    public init() {}

    public var summary: String {
        "自动布线：\(routed)/\(connections) 条连接已布通，新增 \(tracksAdded) 段走线、\(viasAdded) 个过孔，用时 \(String(format: "%.1f", elapsed))s"
    }
}

/// 内置网格迷宫自动布线器（双层 A*，八方向 + 过孔换层）。
/// 与 FreeRouting/OpenRouting 的对接通过 `Specctra`（DSN 导出 / SES 导入）完成；此内置引擎不依赖外部二进制，可在 iOS 本地运行。
public enum Autorouter {

    /// A* 输出的节点（栅格坐标 + 层序号）。
    struct PathNode {
        var x: Int
        var y: Int
        var layer: Int
    }

    public static func route(
        _ design: inout Design,
        topLayer: LayerID = .topCopper,
        bottomLayer: LayerID = .bottomCopper,
        width: Double? = nil,
        maxConnections: Int = 400
    ) -> AutorouteReport {
        let startTime = Date()
        var report = AutorouteReport()
        let step = max(0.25, design.rules.grid)
        let trackW = max(width ?? design.rules.trackWidth, design.rules.minTrackWidth)
        let clearance = design.rules.clearance
        let vd = max(design.rules.viaDiameter, 0.4)
        let vdr = max(design.rules.viaDrill, 0.2)
        let edge = design.rules.edgeClearance + max(trackW, vd) / 2 + 0.01
        let boardBox = design.board.box.inset(by: edge)
        guard boardBox.width > step, boardBox.height > step else { return report }
        let origin = Vec2(boardBox.minX, boardBox.minY)
        let cols = Int(floor(boardBox.width / step)) + 1
        let rows = Int(floor(boardBox.height / step)) + 1
        guard cols > 1, rows > 1, cols * rows < 300_000 else { return report }

        let layers: [LayerID] = [topLayer, bottomLayer]

        // 引脚少的简单网络优先（短网络先布，成功率更高）
        let netsInUse = design.nets.filter { n in
            design.components.contains { c in c.pads.contains { $0.netID == n.id } }
        }
        let sortedNets = netsInUse.sorted { a, b in
            padCount(of: a.id, design: design) < padCount(of: b.id, design: design)
        }

        for net in sortedNets where report.connections < maxConnections {
            var padList: [Pad] = []
            for c in design.components {
                for p in c.pads where p.netID == net.id { padList.append(p) }
            }
            guard padList.count >= 2 else { continue }

            // 预计算该网络在当前版图上的障碍栅格
            let blocked = buildObstacles(design: design, netID: net.id, layers: layers, origin: origin, cols: cols, rows: rows, step: step, clearance: clearance, trackW: trackW)

            // Prim 簇合并：每次布两个簇之间最近的一对焊盘
            var clusters: [[Int]] = (0..<padList.count).map { [$0] }
            while clusters.count > 1 {
                var bestI = 0, bestJ = 1
                var bestD = Double.greatestFiniteMagnitude
                for i in 0..<clusters.count {
                    for j in (i + 1)..<clusters.count {
                        for a in clusters[i] {
                            for b in clusters[j] {
                                let d = padList[a].position.distance(to: padList[b].position)
                                if d < bestD { bestD = d; bestI = i; bestJ = j }
                            }
                        }
                    }
                }
                let fromCluster = clusters[bestI], toCluster = clusters[bestJ]
                var fromPad = padList[fromCluster[0]], toPad = padList[toCluster[0]]
                var minD = fromPad.position.distance(to: toPad.position)
                for a in fromCluster {
                    for b in toCluster {
                        let d = padList[a].position.distance(to: padList[b].position)
                        if d < minD { minD = d; fromPad = padList[a]; toPad = padList[b] }
                    }
                }
                report.connections += 1
                let path = findPath(
                    design: design, from: fromPad.position, to: toPad.position,
                    layers: layers, blocked: blocked, origin: origin, cols: cols, rows: rows, step: step
                )
                if let path = path {
                    let added = commit(path: path, to: &design, netID: net.id, layers: layers, origin: origin, step: step, trackW: trackW, vd: vd, vdr: vdr)
                    report.tracksAdded += added.tracks
                    report.viasAdded += added.vias
                    report.routed += 1
                } else {
                    report.failed += 1
                    if !report.failedNets.contains(net.name) { report.failedNets.append(net.name) }
                }
                clusters[bestI].append(contentsOf: clusters[bestJ])
                clusters.remove(at: bestJ)
            }
        }
        report.elapsed = Date().timeIntervalSince(startTime)
        return report
    }

    static func padCount(of netID: UUID, design: Design) -> Int {
        design.components.reduce(0) { acc, c in acc + c.pads.filter { $0.netID == netID }.count }
    }

    // MARK: 障碍栅格

    /// 每层一个 [Bool]（true = 不可走）。索引 = y * cols + x。
    static func buildObstacles(
        design: Design, netID: UUID, layers: [LayerID], origin: Vec2, cols: Int, rows: Int, step: Double,
        clearance: Double, trackW: Double
    ) -> [[Bool]] {
        var blocked = [[Bool]](repeating: [Bool](repeating: false, count: cols * rows), count: layers.count)
        let padRadius = clearance + trackW / 2

        // 板外（任意多边形板框）
        if design.board.isCustomOutline {
            let poly = design.board.outlinePoints()
            for li in 0..<layers.count {
                for y in 0..<rows {
                    for x in 0..<cols {
                        let p = cellCenter(x, y, origin: origin, step: step)
                        if !Geometry.polygonContains(p, poly) { blocked[li][y * cols + x] = true }
                    }
                }
            }
        }

        func markBox(_ box: Box, layerIndex: Int, _ test: (Vec2) -> Bool) {
            let x0 = max(0, Int(floor((box.minX - origin.x) / step)))
            let x1 = min(cols - 1, Int(ceil((box.maxX - origin.x) / step)))
            let y0 = max(0, Int(floor((box.minY - origin.y) / step)))
            let y1 = min(rows - 1, Int(ceil((box.maxY - origin.y) / step)))
            guard x0 <= x1, y0 <= y1 else { return }
            for y in y0...y1 {
                for x in x0...x1 {
                    let p = cellCenter(x, y, origin: origin, step: step)
                    if test(p) { blocked[layerIndex][y * cols + x] = true }
                }
            }
        }

        for li in 0..<layers.count {
            let layer = layers[li]
            // 其它网络的走线
            for t in design.tracks where t.layer == layer && !DRCEngine.sameNet(t.netID, netID) {
                let r = t.width / 2 + clearance + trackW / 2
                markBox(t.boundingBox.expanded(by: r + step), layerIndex: li) { p in
                    Geometry.pointSegmentDistance(p, t.start, t.end).distance < r
                }
            }
            // 其它网络的过孔（贯通所有层）
            for v in design.vias where !DRCEngine.sameNet(v.netID, netID) {
                let r = v.diameter / 2 + clearance + trackW / 2
                markBox(v.boundingBox.expanded(by: r + step), layerIndex: li) { p in
                    p.distance(to: v.position) < r
                }
            }
            // 其它网络的焊盘（位于该层）
            for c in design.components {
                for p in c.pads where p.sits(on: layer) && !DRCEngine.sameNet(p.netID, netID) {
                    let b = p.boundingBox.expanded(by: padRadius + step)
                    markBox(b, layerIndex: li) { q in
                        DRCEngine.padPointDistance(p, q) < padRadius
                    }
                }
            }
            // 禁止区域（禁止走线）
            for k in design.keepouts where k.noTracks && k.applies(to: layer) {
                let kb = CopperPourEngine.boundingBox(of: k.outline).expanded(by: step)
                markBox(kb, layerIndex: li) { q in Geometry.polygonContains(q, k.outline) }
            }
        }
        return blocked
    }

    static func cellCenter(_ x: Int, _ y: Int, origin: Vec2, step: Double) -> Vec2 {
        Vec2(origin.x + Double(x) * step, origin.y + Double(y) * step)
    }

    // MARK: A*

    struct HeapItem {
        var f: Double
        var node: Int
    }

    struct BinaryHeap {
        var items: [HeapItem] = []
        var isEmpty: Bool { items.isEmpty }
        mutating func push(_ item: HeapItem) {
            items.append(item)
            var i = items.count - 1
            while i > 0 {
                let parent = (i - 1) / 2
                if items[parent].f <= items[i].f { break }
                items.swapAt(parent, i)
                i = parent
            }
        }
        mutating func pop() -> HeapItem? {
            guard !items.isEmpty else { return nil }
            let top = items[0]
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1, r = 2 * i + 2
                    var smallest = i
                    if l < items.count && items[l].f < items[smallest].f { smallest = l }
                    if r < items.count && items[r].f < items[smallest].f { smallest = r }
                    if smallest == i { break }
                    items.swapAt(i, smallest)
                    i = smallest
                }
            }
            return top
        }
    }

    /// A* 搜索，返回节点序列（起点 → 终点）；布不通返回 nil。
    static func findPath(
        design: Design, from startPos: Vec2, to goalPos: Vec2, layers: [LayerID],
        blocked: [[Bool]], origin: Vec2, cols: Int, rows: Int, step: Double
    ) -> [PathNode]? {
        let sx = Int(((startPos.x - origin.x) / step).rounded())
        let sy = Int(((startPos.y - origin.y) / step).rounded())
        let gx = Int(((goalPos.x - origin.x) / step).rounded())
        let gy = Int(((goalPos.y - origin.y) / step).rounded())
        guard sx >= 0, sx < cols, sy >= 0, sy < rows, gx >= 0, gx < cols, gy >= 0, gy < rows else { return nil }
        let layerCount = layers.count
        let total = cols * rows * layerCount

        // 过孔禁止区域
        var viaBlocked = [Bool](repeating: false, count: cols * rows)
        for k in design.keepouts where k.noVias {
            let kb = CopperPourEngine.boundingBox(of: k.outline).expanded(by: step)
            let x0 = max(0, Int(floor((kb.minX - origin.x) / step)))
            let x1 = min(cols - 1, Int(ceil((kb.maxX - origin.x) / step)))
            let y0 = max(0, Int(floor((kb.minY - origin.y) / step)))
            let y1 = min(rows - 1, Int(ceil((kb.maxY - origin.y) / step)))
            guard x0 <= x1, y0 <= y1 else { continue }
            for y in y0...y1 {
                for x in x0...x1 {
                    if Geometry.polygonContains(cellCenter(x, y, origin: origin, step: step), k.outline) {
                        viaBlocked[y * cols + x] = true
                    }
                }
            }
        }

        func nodeIndex(_ x: Int, _ y: Int, _ l: Int) -> Int { ((y * cols + x) * layerCount) + l }
        func isBlocked(_ x: Int, _ y: Int, _ l: Int) -> Bool { blocked[l][y * cols + x] }
        func heuristic(_ x: Int, _ y: Int) -> Double {
            let dx = abs(Double(x - gx)), dy = abs(Double(y - gy))
            return (max(dx, dy) + 0.41421356 * min(dx, dy)) * step
        }

        var gScore = [Double](repeating: .greatestFiniteMagnitude, count: total)
        var cameFrom = [Int32](repeating: -1, count: total)
        var closed = [Bool](repeating: false, count: total)
        var heap = BinaryHeap()
        let startCell = sy * cols + sx
        let goalCell = gy * cols + gx
        for l in 0..<layerCount {
            let n = nodeIndex(sx, sy, l)
            gScore[n] = 0
            heap.push(HeapItem(f: heuristic(sx, sy), node: n))
        }

        let dirs: [(Int, Int, Double)] = [
            (1, 0, 1), (-1, 0, 1), (0, 1, 1), (0, -1, 1),
            (1, 1, 1.41421356), (1, -1, 1.41421356), (-1, 1, 1.41421356), (-1, -1, 1.41421356)
        ]
        let viaCost = 8.0
        var found = -1
        var iterations = 0
        while let item = heap.pop() {
            iterations += 1
            if iterations > 800_000 { break }
            let n = item.node
            if closed[n] { continue }
            closed[n] = true
            let l = n % layerCount
            let cell = n / layerCount
            let x = cell % cols
            let y = cell / cols
            if cell == goalCell { found = n; break }

            for (dx, dy, mult) in dirs {
                let nx = x + dx, ny = y + dy
                if nx < 0 || nx >= cols || ny < 0 || ny >= rows { continue }
                if isBlocked(nx, ny, l) { continue }
                if dx != 0 && dy != 0 {
                    // 不允许斜穿被阻挡的角
                    if isBlocked(x + dx, y, l) || isBlocked(x, y + dy, l) { continue }
                }
                let nn = nodeIndex(nx, ny, l)
                if closed[nn] { continue }
                let tentative = gScore[n] + mult * step
                if tentative < gScore[nn] - 1e-12 {
                    gScore[nn] = tentative
                    cameFrom[nn] = Int32(n)
                    heap.push(HeapItem(f: tentative + heuristic(nx, ny), node: nn))
                }
            }
            // 换层（过孔）
            if layerCount > 1 && !viaBlocked[cell] {
                let other = (l + 1) % layerCount
                if !isBlocked(x, y, other) {
                    let nn = nodeIndex(x, y, other)
                    if !closed[nn] {
                        let tentative = gScore[n] + viaCost * step
                        if tentative < gScore[nn] - 1e-12 {
                            gScore[nn] = tentative
                            cameFrom[nn] = Int32(n)
                            heap.push(HeapItem(f: tentative + heuristic(x, y), node: nn))
                        }
                    }
                }
            }
        }
        guard found >= 0 else { return nil }
        var rev: [PathNode] = []
        var cur = found
        var guardCount = 0
        while cur >= 0 && guardCount < total + 1 {
            let l = cur % layerCount
            let cell = cur / layerCount
            rev.append(PathNode(x: cell % cols, y: cell / cols, layer: l))
            let prev = cameFrom[cur]
            if prev < 0 { break }
            cur = Int(prev)
            guardCount += 1
        }
        return rev.reversed()
    }

    /// 把 A* 节点序列写成走线 / 过孔；返回 (段数, 过孔数)。
    static func commit(path: [PathNode], to design: inout Design, netID: UUID, layers: [LayerID], origin: Vec2, step: Double, trackW: Double, vd: Double, vdr: Double) -> (tracks: Int, vias: Int) {
        var tracks = 0
        var vias = 0
        guard path.count >= 1 else { return (0, 0) }
        func pt(_ n: PathNode) -> Vec2 { Vec2(origin.x + Double(n.x) * step, origin.y + Double(n.y) * step) }

        // 按层切分成若干折线
        var pieces: [(layer: LayerID, points: [Vec2])] = []
        var currentLayerIndex = path[0].layer
        var currentPoints: [Vec2] = [pt(path[0])]
        for i in 1..<path.count {
            let n = path[i]
            if n.layer != currentLayerIndex {
                pieces.append((layers[currentLayerIndex], currentPoints))
                currentLayerIndex = n.layer
                currentPoints = [pt(path[i - 1]), pt(n)]
            } else {
                currentPoints.append(pt(n))
            }
        }
        pieces.append((layers[currentLayerIndex], currentPoints))

        for (pi, piece) in pieces.enumerated() {
            if pi > 0 {
                // 换层处：在上一段终点（即本段起点）打过孔
                if let p = piece.points.first {
                    design.addVia(at: p, diameter: vd, drill: vdr, netID: netID)
                    vias += 1
                }
            }
            let pts = dedupe(piece.points)
            guard pts.count >= 2 else { continue }
            // 合并共线点，减少段数
            var anchor = pts[0]
            var prevDir: (Int, Int)?
            for i in 1..<pts.count {
                let d = pts[i] - pts[i - 1]
                let dir = (Int((d.x / step).rounded()), Int((d.y / step).rounded()))
                if let pd = prevDir, pd != dir {
                    if design.addTrack(from: anchor, to: pts[i - 1], layer: piece.layer, width: trackW, netID: netID) != nil { tracks += 1 }
                    anchor = pts[i - 1]
                }
                prevDir = dir
            }
            if design.addTrack(from: anchor, to: pts[pts.count - 1], layer: piece.layer, width: trackW, netID: netID) != nil { tracks += 1 }
        }
        return (tracks, vias)
    }

    static func dedupe(_ pts: [Vec2]) -> [Vec2] {
        var out: [Vec2] = []
        for p in pts where out.last.map({ $0.distance(to: p) > 1e-9 }) ?? true {
            out.append(p)
        }
        return out
    }
}