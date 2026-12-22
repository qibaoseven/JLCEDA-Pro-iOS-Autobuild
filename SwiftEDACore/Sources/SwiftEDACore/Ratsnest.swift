import Foundation

/// 一条飞线（提示同一网络尚未连通的最近一对铜点）。
public struct Airwire: Equatable, Sendable, Identifiable {
    public var id: String
    public var netID: UUID
    public var netName: String
    public var from: Vec2
    public var to: Vec2
    public var length: Double

    public init(id: String, netID: UUID, netName: String, from: Vec2, to: Vec2, length: Double) {
        self.id = id
        self.netID = netID
        self.netName = netName
        self.from = from
        self.to = to
        self.length = length
    }
}

struct DisjointSet {
    private var parent: [Int]
    private var rank: [Int]

    init(count: Int) {
        parent = Array(0..<count)
        rank = Array(repeating: 0, count: count)
    }

    mutating func find(_ x: Int) -> Int {
        var x = x
        while parent[x] != x {
            parent[x] = parent[parent[x]]
            x = parent[x]
        }
        return x
    }

    mutating func union(_ a: Int, _ b: Int) {
        let ra = find(a)
        let rb = find(b)
        if ra == rb { return }
        if rank[ra] < rank[rb] {
            parent[ra] = rb
        } else if rank[ra] > rank[rb] {
            parent[rb] = ra
        } else {
            parent[rb] = ra
            rank[ra] += 1
        }
    }
}

extension Design {

    /// 计算飞线（ Ratsnest ）。
    ///
    /// 算法：对每个网络，收集所有焊盘、过孔、走线端点作为节点；
    /// 走线上的任意节点、过孔/焊盘覆盖的节点都并入同一连通分量；
    /// 最后在连通分量之间求最小生成树，树上每条边就是一条尚未布通的飞线。
    public func airwires() -> [Airwire] {
        var result: [Airwire] = []
        let pads = allPads

        for net in nets {
            let netPads = pads.filter { $0.netID == net.id }
            let netVias = vias.filter { $0.netID == net.id }
            let netTracks = tracks.filter { $0.netID == net.id }
            if netPads.isEmpty && netVias.isEmpty { continue }

            var nodes: [Vec2] = []
            func nodeIndex(_ p: Vec2) -> Int {
                if let i = nodes.firstIndex(where: { $0.distance(to: p) < 1e-5 }) { return i }
                nodes.append(p)
                return nodes.count - 1
            }

            for p in netPads { _ = nodeIndex(p.position) }
            for v in netVias { _ = nodeIndex(v.position) }
            for t in netTracks {
                _ = nodeIndex(t.start)
                _ = nodeIndex(t.end)
            }
            guard nodes.count > 1 else { continue }
            let nodeCount = nodes.count

            var dsu = DisjointSet(count: nodeCount)

            // 走线端点相连；落在走线铜箔上的其它节点（T 型节点、过孔、焊盘）也并入
            for t in netTracks {
                let a = nodeIndex(t.start)
                let b = nodeIndex(t.end)
                if a != b { dsu.union(a, b) }
                for i in 0..<nodeCount where i != a && i != b {
                    if Geometry.pointSegmentDistance(nodes[i], t.start, t.end).distance <= t.width / 2 + 1e-6 {
                        dsu.union(i, a)
                    }
                }
            }

            // 过孔铜环覆盖的节点
            for v in netVias {
                let vi = nodeIndex(v.position)
                for i in 0..<nodeCount where nodes[i].distance(to: v.position) <= v.diameter / 2 + 1e-6 {
                    dsu.union(vi, i)
                }
            }

            // 焊盘覆盖的节点
            for pad in netPads {
                let pi = nodeIndex(pad.position)
                for i in 0..<nodeCount where pad.contains(nodes[i], tolerance: 1e-6) {
                    dsu.union(pi, i)
                }
            }

            // 按连通分量分组
            var groups: [Int: [Int]] = [:]
            for i in 0..<nodeCount {
                groups[dsu.find(i), default: []].append(i)
            }
            let keys = groups.keys.sorted()
            guard keys.count > 1 else { continue }
            let clusters: [[Int]] = keys.compactMap { groups[$0] }
            let clusterCount = clusters.count

            // Prim：在连通分量之间建立最小生成树
            var visited = [Bool](repeating: false, count: clusterCount)
            var best: [(dist: Double, from: Int, to: Int)?] = Array(repeating: nil, count: clusterCount)
            visited[0] = true

            func relax(fromCluster: Int) {
                for a in clusters[fromCluster] {
                    for c in 0..<clusterCount where !visited[c] {
                        for b in clusters[c] {
                            let d = nodes[a].distance(to: nodes[b])
                            if best[c] == nil || d < best[c]!.dist {
                                best[c] = (d, a, b)
                            }
                        }
                    }
                }
            }
            relax(fromCluster: 0)

            var remaining = clusterCount - 1
            while remaining > 0 {
                var pickCluster: Int?
                for c in 0..<clusterCount where !visited[c] {
                    if let b = best[c] {
                        if pickCluster == nil || b.dist < best[pickCluster!]!.dist {
                            pickCluster = c
                        }
                    }
                }
                guard let chosen = pickCluster, let edge = best[chosen] else { break }
                visited[chosen] = true
                remaining -= 1
                let from = nodes[edge.from]
                let to = nodes[edge.to]
                result.append(Airwire(
                    id: "\(net.id.uuidString)-\(edge.from)-\(edge.to)",
                    netID: net.id,
                    netName: net.name,
                    from: from,
                    to: to,
                    length: from.distance(to: to)
                ))
                relax(fromCluster: chosen)
            }
        }
        return result
    }

    /// 尚未布通的连接数（= 飞线条数）。
    public func unroutedConnectionCount() -> Int {
        airwires().count
    }

    /// 每个网络的飞线条数。
    public func airwireCountByNet() -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for w in airwires() {
            counts[w.netID, default: 0] += 1
        }
        return counts
    }
}