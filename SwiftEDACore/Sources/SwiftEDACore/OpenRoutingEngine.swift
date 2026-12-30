import Foundation

/// OpenRouting 风格的进度事件（字段与 OpenRouting 的 `--progress` NDJSON 输出保持同一套 schema：
/// `event` / `stage` / `pass` / `total` / `unrouted` / `percent` / `elapsed_seconds` / `message`）。
public struct OpenRoutingProgressEvent: Equatable, Sendable {
    public var event: String
    public var stage: String
    public var pass: Int
    public var total: Int?
    public var unrouted: Int
    public var percent: Double?
    public var elapsedSeconds: Double
    public var message: String?

    public init(
        event: String, stage: String, pass: Int, total: Int?, unrouted: Int,
        percent: Double?, elapsedSeconds: Double, message: String? = nil
    ) {
        self.event = event
        self.stage = stage
        self.pass = pass
        self.total = total
        self.unrouted = unrouted
        self.percent = percent
        self.elapsedSeconds = elapsedSeconds
        self.message = message
    }

    public var jsonLine: String {
        var parts: [String] = []
        parts.append("\"event\":\"\(event)\"")
        parts.append("\"stage\":\"\(stage)\"")
        parts.append("\"pass\":\(pass)")
        parts.append("\"total\":\(total.map { String($0) } ?? "null")")
        parts.append("\"unrouted\":\(unrouted)")
        if let percent {
            parts.append("\"percent\":\(String(format: "%.1f", percent))")
        } else {
            parts.append("\"percent\":null")
        }
        parts.append("\"elapsed_seconds\":\(String(format: "%.3f", elapsedSeconds))")
        if let message {
            let escaped = message.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            parts.append("\"message\":\"\(escaped)\"")
        }
        return "{" + parts.joined(separator: ",") + "}"
    }

    public static func parse(_ line: String) -> OpenRoutingProgressEvent? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String else { return nil }
        return OpenRoutingProgressEvent(
            event: event,
            stage: obj["stage"] as? String ?? "",
            pass: (obj["pass"] as? NSNumber)?.intValue ?? 0,
            total: (obj["total"] as? NSNumber)?.intValue,
            unrouted: (obj["unrouted"] as? NSNumber)?.intValue ?? -1,
            percent: (obj["percent"] as? NSNumber)?.doubleValue,
            elapsedSeconds: (obj["elapsed_seconds"] as? NSNumber)?.doubleValue ?? 0,
            message: obj["message"] as? String
        )
    }
}

/// OpenRouting 引擎（Swift 版）：多轮「布线 → 拆线（rip-up）→ 重布」的板级自动布线器。
///
/// 与外部 OpenRouting（FreeRouting CLI）的关系：
/// - 两者共用同一套 Specctra DSN/SES 交换格式（`DSNExporter` / `SESImporter`），任务可以互换；
/// - 进度事件与 OpenRouting 的 NDJSON 进度输出 schema 一致（`OpenRoutingProgressEvent`），
///   因此外部 CLI 的日志可以直接喂给 `OpenRoutingProgressEvent.parse` 展示；
/// - 引擎本体是纯 Swift 实现（复用 `Autorouter` 的网格 A* 底层），不依赖 Qt / 外部进程，
///   可以在 iOS 沙箱内直接运行。
public enum OpenRoutingEngine {

    public struct Options: Sendable {
        /// 最大轮数（含首轮）
        public var maxPasses: Int = 3
        /// 最多尝试布通的连接数
        public var maxConnections: Int = 300
        /// 线宽（mm），nil 用规则线宽
        public var width: Double? = nil
        /// 每条失败连接最多拆掉多少段挡路走线
        public var ripUpLimit: Int = 8

        public init(maxPasses: Int = 3, maxConnections: Int = 300, width: Double? = nil, ripUpLimit: Int = 8) {
            self.maxPasses = maxPasses
            self.maxConnections = maxConnections
            self.width = width
            self.ripUpLimit = ripUpLimit
        }
    }

    struct Conn {
        var netID: UUID
        var netName: String
        var from: Vec2
        var to: Vec2
        var routed: Bool = false
        var trackIDs: [UUID] = []
        var viaIDs: [UUID] = []
    }

    public static func route(
        _ design: inout Design,
        options: Options = Options(),
        progress: ((OpenRoutingProgressEvent) -> Void)? = nil
    ) -> AutorouteReport {
        let start = Date()
        var report = AutorouteReport()
        func elapsed() -> Double { Date().timeIntervalSince(start) }
        func emit(_ event: String, _ stage: String, _ pass: Int, _ total: Int?, _ unrouted: Int, _ percent: Double?, _ message: String? = nil) {
            progress?(OpenRoutingProgressEvent(
                event: event, stage: stage, pass: pass, total: total,
                unrouted: unrouted, percent: percent, elapsedSeconds: elapsed(), message: message
            ))
        }

        let step = max(0.25, design.rules.grid)
        let trackW = max(options.width ?? design.rules.trackWidth, design.rules.minTrackWidth)
        let clearance = design.rules.clearance
        let vd = max(design.rules.viaDiameter, 0.4)
        let vdr = max(design.rules.viaDrill, 0.2)
        let edge = design.rules.edgeClearance + max(trackW, vd) / 2 + 0.01
        let boardBox = design.board.box.inset(by: edge)
        emit("start", "session", 1, nil, 0, nil, "openrouting-swift")
        guard boardBox.width > step, boardBox.height > step else {
            emit("done", "session", 1, 0, 0, 100.0, "board too small")
            return report
        }
        let origin = Vec2(boardBox.minX, boardBox.minY)
        let cols = Int(floor(boardBox.width / step)) + 1
        let rows = Int(floor(boardBox.height / step)) + 1
        guard cols > 1, rows > 1, cols * rows < 300_000 else {
            emit("done", "session", 1, 0, 0, 100.0, "grid too large (调整更小的栅格或更大的网格步长)")
            return report
        }
        let layers = design.rules.activeCopperLayers

        // ---- 生成连接表（Prim 簇合并，与 Autorouter 相同顺序） ----
        var conns: [Conn] = []
        let netsInUse = design.nets.filter { n in
            design.components.contains { c in c.pads.contains { $0.netID == n.id } }
        }
        let sortedNets = netsInUse.sorted { a, b in
            Autorouter.padCount(of: a.id, design: design) < Autorouter.padCount(of: b.id, design: design)
        }
        for net in sortedNets where conns.count < options.maxConnections {
            var padList: [Pad] = []
            for c in design.components {
                for p in c.pads where p.netID == net.id { padList.append(p) }
            }
            guard padList.count >= 2 else { continue }
            var clusters: [[Int]] = (0..<padList.count).map { [$0] }
            while clusters.count > 1 && conns.count < options.maxConnections {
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
                conns.append(Conn(netID: net.id, netName: net.name, from: fromPad.position, to: toPad.position))
                clusters[bestI].append(contentsOf: clusters[bestJ])
                clusters.remove(at: bestJ)
            }
        }
        report.connections = conns.count
        let total = conns.count
        guard total > 0 else {
            emit("done", "session", 1, 0, 0, 100.0, "no connections")
            return report
        }

        var trackOwner: [UUID: Int] = [:]
        var viaOwner: [UUID: Int] = [:]
        var pending = Set(0..<total)
        let initialTrackCount = design.tracks.count
        let initialViaCount = design.vias.count

        func tryRoute(_ ci: Int) -> Bool {
            let conn = conns[ci]
            let blocked = Autorouter.buildObstacles(
                design: design, netID: conn.netID, layers: layers,
                origin: origin, cols: cols, rows: rows, step: step, clearance: clearance, trackW: trackW
            )
            guard let path = Autorouter.findPath(
                design: design, from: conn.from, to: conn.to, layers: layers,
                blocked: blocked, origin: origin, cols: cols, rows: rows, step: step
            ) else { return false }
            let beforeT = design.tracks.count
            let beforeV = design.vias.count
            _ = Autorouter.commit(
                path: path, to: &design, netID: conn.netID, layers: layers,
                origin: origin, step: step, trackW: trackW, vd: vd, vdr: vdr
            )
            let newTracks = design.tracks[beforeT...].map { $0.id }
            let newVias = design.vias[beforeV...].map { $0.id }
            guard !newTracks.isEmpty || !newVias.isEmpty else { return false }
            conns[ci].trackIDs = newTracks
            conns[ci].viaIDs = newVias
            conns[ci].routed = true
            for id in newTracks { trackOwner[id] = ci }
            for id in newVias { viaOwner[id] = ci }
            return true
        }

        func ripUp(_ ci: Int) {
            guard conns[ci].routed else { return }
            let tset = Set(conns[ci].trackIDs)
            let vset = Set(conns[ci].viaIDs)
            design.tracks.removeAll { tset.contains($0.id) }
            design.vias.removeAll { vset.contains($0.id) }
            for id in tset { trackOwner.removeValue(forKey: id) }
            for id in vset { viaOwner.removeValue(forKey: id) }
            conns[ci].trackIDs.removeAll()
            conns[ci].viaIDs.removeAll()
            conns[ci].routed = false
        }

        /// 找出挡在 from→to 走廊上的其它网络走线所属的连接。
        func blockers(for ci: Int, limit: Int) -> [Int] {
            let conn = conns[ci]
            let pad = max(0.3, clearance + trackW)
            let box = Box(conn.from, conn.to).expanded(by: pad)
            var candidates: [(Int, Double)] = []
            for t in design.tracks {
                guard !DRCEngine.sameNet(t.netID, conn.netID) else { continue }
                guard t.boundingBox.intersects(box) else { continue }
                guard let owner = trackOwner[t.id], owner != ci else { continue }
                candidates.append((owner, t.length))
            }
            for v in design.vias {
                guard !DRCEngine.sameNet(v.netID, conn.netID) else { continue }
                guard v.boundingBox.intersects(box) else { continue }
                if let owner = viaOwner[v.id], owner != ci { candidates.append((owner, 0.01)) }
            }
            candidates.sort { $0.1 < $1.1 }
            var seen = Set<Int>()
            var out: [Int] = []
            for (owner, _) in candidates where !seen.contains(owner) {
                seen.insert(owner)
                out.append(owner)
                if out.count >= limit { break }
            }
            return out
        }

        var rippedTotal = 0
        for pass in 1...max(1, options.maxPasses) {
            let passUnrouted = pending.count
            let startPercent = total > 0 ? Double(total - pending.count) / Double(total) * 100.0 : 100.0
            emit("stage_start", "routing", pass, total, pending.count, startPercent)
            let order = pending.sorted()
            var routedThisPass = 0
            var failedThisPass: [Int] = []
            var counter = 0
            for ci in order {
                counter += 1
                if tryRoute(ci) {
                    pending.remove(ci)
                    routedThisPass += 1
                } else {
                    failedThisPass.append(ci)
                }
                if counter % 5 == 0 {
                    emit("net", "routing", pass, nil, -1, nil, "nets_left \(pending.count) routed \(routedThisPass) ripped \(rippedTotal) failed \(failedThisPass.count)")
                }
            }
            let percent = Double(total - pending.count) / Double(total) * 100.0
            emit("pass_end", "routing", pass, total, pending.count, percent, "routed \(routedThisPass) failed \(failedThisPass.count)")
            _ = passUnrouted
            if pending.isEmpty { break }

            // ---- 拆线重布 ----
            if pass < options.maxPasses {
                var requeued = 0
                var rippedTracks = 0
                for ci in failedThisPass {
                    let victims = blockers(for: ci, limit: options.ripUpLimit)
                    for v in victims where conns[v].routed {
                        rippedTracks += conns[v].trackIDs.count
                        ripUp(v)
                        pending.insert(v)
                        requeued += 1
                    }
                }
                rippedTotal += rippedTracks
                if rippedTracks > 0 {
                    emit("ripup", "ripup", pass + 1, total, pending.count, percent, "ripped \(rippedTracks) tracks, \(requeued) connections requeued")
                } else {
                    // 没有可拆的挡路线，下一轮也不会更好
                    break
                }
            }
        }

        report.routed = conns.filter { $0.routed }.count
        report.failed = total - report.routed
        report.tracksAdded = design.tracks.count - initialTrackCount
        report.viasAdded = design.vias.count - initialViaCount
        var failedNames: [String] = []
        for (i, c) in conns.enumerated() where !c.routed && !failedNames.contains(c.netName) {
            _ = i
            failedNames.append(c.netName)
        }
        report.failedNets = failedNames
        report.elapsed = elapsed()
        emit("done", "session", max(1, options.maxPasses), total, report.failed, total > 0 ? Double(report.routed) / Double(total) * 100.0 : 100.0, report.routed == total ? "complete" : "incomplete")
        return report
    }
}
