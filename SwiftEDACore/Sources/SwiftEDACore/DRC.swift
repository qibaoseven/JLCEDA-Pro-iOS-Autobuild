import Foundation

/// 一条设计规则检查（DRC）结果。
public struct DRCViolation: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case clearance
        case trackWidth
        case drillSize
        case annularRing
        case boardEdge
        case keepout
        case custom
        case diffPairSkew
        case viaSpan

        public var title: String {
            switch self {
            case .clearance: return "安全间距不足"
            case .trackWidth: return "线宽过细"
            case .drillSize: return "孔径过小"
            case .annularRing: return "过孔焊环过小"
            case .boardEdge: return "距板边过近"
            case .keepout: return "禁止区域违规"
            case .custom: return "自定义规则"
            case .diffPairSkew: return "差分对等长偏差"
            case .viaSpan: return "盲埋孔层跨无效"
            }
        }
    }

    public let id: UUID
    public let kind: Kind
    public let location: Vec2
    public let message: String

    public init(id: UUID = UUID(), kind: Kind, location: Vec2, message: String) {
        self.id = id
        self.kind = kind
        self.location = location
        self.message = message
    }
}

/// 轻量 DRC 引擎：线宽 / 孔径 / 焊环 / 板边距离 / 不同网络铜箔之间的安全间距。
public enum DRCEngine {

    public static func check(_ design: Design) -> [DRCViolation] {
        let rules = design.rules
        var violations: [DRCViolation] = []
        let tracks = design.tracks
        let vias = design.vias
        let components = design.components
        let clearance = rules.clearance
        func clr(_ a: UUID?, _ b: UUID?) -> Double { ExtendedDRC.clearance(design, a, b) }

        // 1. 线宽
        for t in tracks where t.width < rules.minTrackWidth - 1e-9 {
            violations.append(DRCViolation(
                kind: .trackWidth,
                location: t.midpoint,
                message: "\(t.layer.shortName) 走线宽 \(fmt(t.width)) mm，小于最小线宽 \(fmt(rules.minTrackWidth)) mm"
            ))
        }

        // 2. 过孔钻孔与焊环
        for via in vias {
            if via.drill < rules.minDrill - 1e-9 {
                violations.append(DRCViolation(
                    kind: .drillSize,
                    location: via.position,
                    message: "过孔钻孔 \(fmt(via.drill)) mm，小于最小孔径 \(fmt(rules.minDrill)) mm"
                ))
            }
            if via.annularRing < 0.1 - 1e-9 {
                violations.append(DRCViolation(
                    kind: .annularRing,
                    location: via.position,
                    message: "过孔焊环 \(fmt(via.annularRing)) mm，小于 0.10 mm"
                ))
            }
        }

        // 3. 板边距离（支持圆角矩形与任意多边形板框）
        for t in tracks {
            let margin = rules.edgeClearance + t.width / 2
            if !design.board.contains(t.start, margin: margin) || !design.board.contains(t.end, margin: margin) {
                violations.append(DRCViolation(
                    kind: .boardEdge,
                    location: t.midpoint,
                    message: "\(t.layer.shortName) 走线距板边小于 \(fmt(rules.edgeClearance)) mm"
                ))
            }
        }
        for via in vias {
            if !design.board.contains(via.position, margin: rules.edgeClearance + via.diameter / 2) {
                violations.append(DRCViolation(
                    kind: .boardEdge,
                    location: via.position,
                    message: "过孔距板边小于 \(fmt(rules.edgeClearance)) mm"
                ))
            }
        }
        for c in components {
            for p in c.pads {
                let b = p.boundingBox
                let corners = [Vec2(b.minX, b.minY), Vec2(b.maxX, b.minY), Vec2(b.maxX, b.maxY), Vec2(b.minX, b.maxY)]
                if corners.contains(where: { !design.board.contains($0, margin: rules.edgeClearance) }) {
                    violations.append(DRCViolation(
                        kind: .boardEdge,
                        location: p.position,
                        message: "\(c.reference).\(p.number) 焊盘距板边过近或超出板框"
                    ))
                }
            }
        }

        // 4. 走线 ↔ 走线（同层、不同网络）
        if tracks.count > 1 {
            for i in 0..<(tracks.count - 1) {
                let a = tracks[i]
                for j in (i + 1)..<tracks.count {
                    let b = tracks[j]
                    if a.layer != b.layer { continue }
                    if sameNet(a.netID, b.netID) { continue }
                    let res = Geometry.segmentSegmentDistance(a.start, a.end, b.start, b.end)
                    let gap = res.distance - (a.width + b.width) / 2
                    let need = clr(a.netID, b.netID)
                    if gap < need - 1e-9 {
                        violations.append(DRCViolation(
                            kind: .clearance,
                            location: (res.pointA + res.pointB) / 2,
                            message: "\(a.layer.shortName) 走线与走线间距 \(fmt(max(gap, 0))) mm，要求 ≥ \(fmt(need)) mm"
                        ))
                    }
                }
            }
        }

        // 5. 走线 ↔ 过孔
        for t in tracks {
            for via in vias {
                if sameNet(t.netID, via.netID) { continue }
                if !via.spans(t.layer) { continue }
                let res = Geometry.pointSegmentDistance(via.position, t.start, t.end)
                let gap = res.distance - via.diameter / 2 - t.width / 2
                let need = clr(t.netID, via.netID)
                if gap < need - 1e-9 {
                    violations.append(DRCViolation(
                        kind: .clearance,
                        location: res.closest,
                        message: "\(t.layer.shortName) 走线与过孔间距 \(fmt(max(gap, 0))) mm，要求 ≥ \(fmt(need)) mm"
                    ))
                }
            }
        }

        // 6. 走线 ↔ 焊盘（焊盘位于该铜层上才算）
        for t in tracks {
            for c in components {
                for p in c.pads where p.sits(on: t.layer) {
                    if sameNet(t.netID, p.netID) { continue }
                    let res = padSegmentDistance(p, t.start, t.end)
                    let gap = res.distance - t.width / 2
                    let need = clr(t.netID, p.netID)
                    if gap < need - 1e-9 {
                        violations.append(DRCViolation(
                            kind: .clearance,
                            location: (res.pointOnSegment + res.pointOnPad) / 2,
                            message: "\(c.reference).\(p.number) 焊盘与 \(t.layer.shortName) 走线间距 \(fmt(max(gap, 0))) mm，要求 ≥ \(fmt(need)) mm"
                        ))
                    }
                }
            }
        }

        // 7. 过孔 ↔ 过孔
        if vias.count > 1 {
            for i in 0..<(vias.count - 1) {
                let a = vias[i]
                for j in (i + 1)..<vias.count {
                    let b = vias[j]
                    if sameNet(a.netID, b.netID) { continue }
                    let gap = a.position.distance(to: b.position) - (a.diameter + b.diameter) / 2
                    let need = clr(a.netID, b.netID)
                    if gap < need - 1e-9 {
                        violations.append(DRCViolation(
                            kind: .clearance,
                            location: (a.position + b.position) / 2,
                            message: "过孔与过孔间距 \(fmt(max(gap, 0))) mm，要求 ≥ \(fmt(need)) mm"
                        ))
                    }
                }
            }
        }

        // 8. 过孔 ↔ 焊盘
        for via in vias {
            for c in components {
                for p in c.pads {
                    if sameNet(via.netID, p.netID) { continue }
                    let gap = padPointDistance(p, via.position) - via.diameter / 2
                    let need = clr(via.netID, p.netID)
                    if gap < need - 1e-9 {
                        violations.append(DRCViolation(
                            kind: .clearance,
                            location: (p.position + via.position) / 2,
                            message: "\(c.reference).\(p.number) 焊盘与过孔间距 \(fmt(max(gap, 0))) mm，要求 ≥ \(fmt(need)) mm"
                        ))
                    }
                }
            }
        }

        // 9. 焊盘 ↔ 焊盘
        var flatPads: [(ref: String, pad: Pad)] = []
        for c in components {
            for p in c.pads { flatPads.append((c.reference, p)) }
        }
        if flatPads.count > 1 {
            for i in 0..<(flatPads.count - 1) {
                let a = flatPads[i]
                for j in (i + 1)..<flatPads.count {
                    let b = flatPads[j]
                    if sameNet(a.pad.netID, b.pad.netID) { continue }
                    let gap = padPadDistance(a.pad, b.pad)
                    let need = clr(a.pad.netID, b.pad.netID)
                    if gap < need - 1e-9 {
                        violations.append(DRCViolation(
                            kind: .clearance,
                            location: (a.pad.position + b.pad.position) / 2,
                            message: "\(a.ref).\(a.pad.number) 与 \(b.ref).\(b.pad.number) 焊盘间距 \(fmt(max(gap, 0))) mm，要求 ≥ \(fmt(need)) mm"
                        ))
                    }
                }
            }
        }

        // 10. 禁止区域（Keepout）
        for k in design.keepouts {
            if k.noTracks {
                for t in tracks where k.applies(to: t.layer) && Geometry.segmentIntersectsPolygon(t.start, t.end, k.outline) {
                    violations.append(DRCViolation(
                        kind: .keepout,
                        location: t.midpoint,
                        message: "\(t.layer.shortName) 走线穿过禁止区域「\(k.name)」"
                    ))
                }
            }
            if k.noVias {
                for v in vias where k.contains(v.position) {
                    violations.append(DRCViolation(
                        kind: .keepout,
                        location: v.position,
                        message: "过孔落在禁止区域「\(k.name)」内"
                    ))
                }
            }
        }

        // 11. 0.5 扩展：盲埋孔层跨、差分对等长偏差、自定义 DRC 规则
        violations.append(contentsOf: ExtendedDRC.check(design))

        return violations
    }

    // MARK: - Helpers

    static func fmt(_ v: Double) -> String {
        String(format: "%.2f", v)
    }

    static func sameNet(_ a: UUID?, _ b: UUID?) -> Bool {
        guard let a, let b else { return false }
        return a == b
    }

    /// 焊盘到点的距离（焊盘外部为正，内部为 0）。
    static func padPointDistance(_ pad: Pad, _ p: Vec2) -> Double {
        switch pad.shape {
        case .circle:
            let r = min(pad.size.width, pad.size.height) / 2
            return max(0, p.distance(to: pad.position) - r)
        case .roundRect:
            let hw = pad.size.width / 2
            let hh = pad.size.height / 2
            let r = min(pad.cornerRadius, min(hw, hh))
            let inner = Box(
                center: pad.position,
                size: Size2(max(pad.size.width - 2 * r, 0.0001), max(pad.size.height - 2 * r, 0.0001))
            )
            return max(0, Geometry.pointRectDistance(p, inner) - r)
        case .rectangle, .oval:
            return Geometry.pointRectDistance(p, pad.boundingBox)
        }
    }

    /// 焊盘到线段的最短距离及最近点对（焊盘外部为正）。
    static func padSegmentDistance(_ pad: Pad, _ a: Vec2, _ b: Vec2) -> (distance: Double, pointOnSegment: Vec2, pointOnPad: Vec2) {
        switch pad.shape {
        case .circle:
            let r = min(pad.size.width, pad.size.height) / 2
            let res = Geometry.pointSegmentDistance(pad.position, a, b)
            let dir = res.closest - pad.position
            let onPad = dir.length > 1e-9 ? pad.position + dir * (r / dir.length) : pad.position
            return (max(0, res.distance - r), res.closest, onPad)

        case .roundRect:
            let hw = pad.size.width / 2
            let hh = pad.size.height / 2
            let r = min(pad.cornerRadius, min(hw, hh))
            let inner = Box(
                center: pad.position,
                size: Size2(max(pad.size.width - 2 * r, 0.0001), max(pad.size.height - 2 * r, 0.0001))
            )
            let res = Geometry.segmentRectDistance(a, b, inner)
            if res.distance <= 1e-9 { return (0, res.pointA, res.pointA) }
            let dir = res.pointA - res.pointB
            let onPad = dir.length > 1e-9 ? res.pointB + dir * (r / dir.length) : res.pointB
            return (max(0, res.distance - r), res.pointA, onPad)

        case .rectangle, .oval:
            let res = Geometry.segmentRectDistance(a, b, pad.boundingBox)
            return (res.distance, res.pointA, res.pointB)
        }
    }

    static func padPadDistance(_ a: Pad, _ b: Pad) -> Double {
        if a.shape == .circle && b.shape == .circle {
            let r1 = min(a.size.width, a.size.height) / 2
            let r2 = min(b.size.width, b.size.height) / 2
            return max(0, a.position.distance(to: b.position) - r1 - r2)
        }
        return Geometry.boxBoxDistance(a.boundingBox, b.boundingBox)
    }
}