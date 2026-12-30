import Foundation

// MARK: - 层叠（Stackup）与特征阻抗

/// 层叠中的一层铜（及其下方介质）。
public struct StackupLayer: Codable, Equatable, Sendable {
    /// 层名（F.Cu / In1.Cu … B.Cu）。
    public var name: String
    public var layer: LayerID?
    /// 铜厚（mm）。1 oz ≈ 0.035 mm。
    public var copperThickness: Double
    /// 到下一铜层的介质厚度（mm）；底层为 0。
    public var dielectricBelow: Double
    /// 介质介电常数（FR-4 ≈ 4.3）。
    public var er: Double

    public init(name: String, layer: LayerID? = nil, copperThickness: Double = 0.035, dielectricBelow: Double = 0, er: Double = 4.3) {
        self.name = name
        self.layer = layer
        self.copperThickness = copperThickness
        self.dielectricBelow = dielectricBelow
        self.er = er
    }
}

/// 板子层叠结构（0.4）。
public struct Stackup: Codable, Equatable, Sendable {
    public var layers: [StackupLayer]

    public init(layers: [StackupLayer]) {
        self.layers = layers
    }

    /// 按铜层数生成默认 1.6mm 叠层（FR-4，1oz 外层 / 0.5oz 内层）。
    public static func defaultStackup(copperLayers: Int) -> Stackup {
        let count = [2, 4, 6].contains(copperLayers) ? copperLayers : 2
        switch count {
        case 2:
            return Stackup(layers: [
                StackupLayer(name: "F.Cu", layer: .topCopper, copperThickness: 0.035, dielectricBelow: 1.53, er: 4.3),
                StackupLayer(name: "B.Cu", layer: .bottomCopper, copperThickness: 0.035, dielectricBelow: 0, er: 4.3)
            ])
        case 4:
            return Stackup(layers: [
                StackupLayer(name: "F.Cu", layer: .topCopper, copperThickness: 0.035, dielectricBelow: 0.2, er: 4.3),
                StackupLayer(name: "In1.Cu", layer: .inner1, copperThickness: 0.0175, dielectricBelow: 1.095, er: 4.3),
                StackupLayer(name: "In2.Cu", layer: .inner3, copperThickness: 0.0175, dielectricBelow: 0.2, er: 4.3),
                StackupLayer(name: "B.Cu", layer: .bottomCopper, copperThickness: 0.035, dielectricBelow: 0, er: 4.3)
            ])
        default:
            return Stackup(layers: [
                StackupLayer(name: "F.Cu", layer: .topCopper, copperThickness: 0.035, dielectricBelow: 0.15, er: 4.3),
                StackupLayer(name: "In1.Cu", layer: .inner1, copperThickness: 0.0175, dielectricBelow: 0.2, er: 4.3),
                StackupLayer(name: "In2.Cu", layer: .inner2, copperThickness: 0.0175, dielectricBelow: 0.76, er: 4.3),
                StackupLayer(name: "In3.Cu", layer: .inner3, copperThickness: 0.0175, dielectricBelow: 0.2, er: 4.3),
                StackupLayer(name: "In4.Cu", layer: .inner4, copperThickness: 0.0175, dielectricBelow: 0.15, er: 4.3),
                StackupLayer(name: "B.Cu", layer: .bottomCopper, copperThickness: 0.035, dielectricBelow: 0, er: 4.3)
            ])
        }
    }

    public var totalThickness: Double {
        layers.reduce(0) { $0 + $1.copperThickness + $1.dielectricBelow }
    }

    /// 紧邻 F.Cu 的下方介质层。
    public var topDielectric: (height: Double, er: Double) {
        guard let first = layers.first, layers.count >= 2 else { return (1.53, 4.3) }
        return (first.dielectricBelow, first.er)
    }

    /// 内层 stripline 用的介质总厚度（相邻两层介质之和的一半到参考面，简化）。
    public var innerDielectric: (height: Double, er: Double) {
        guard layers.count >= 4 else { return topDielectric }
        let d1 = layers[1].dielectricBelow
        let d2 = layers.count >= 5 ? layers[2].dielectricBelow : d1
        return (max((d1 + d2) / 2, 0.05), layers[1].er)
    }
}

/// 特征阻抗估算（Hammerstad 微带线 · 对称带状线）。
public enum ImpedanceEngine {

    /// 微带线特征阻抗（Ω）。width：线宽；height：介质厚度；er：介电常数；copper：铜厚。
    public static func microstrip(width: Double, height: Double, er: Double, copper: Double = 0.035) -> Double {
        let w = max(width, 0.01)
        let h = max(height, 0.01)
        // 铜厚修正宽度
        let we = w + (copper > 0 ? (copper / .pi) * (1 + log(2 * h / max(copper, 1e-6))) : 0)
        let u = we / h
        let effectiveEr = (er + 1) / 2 + (er - 1) / 2 / sqrt(1 + 12 / u)
        if u <= 1 {
            return 60 / sqrt(effectiveEr) * log(8 / u + u / 4)
        }
        return 120 * .pi / (sqrt(effectiveEr) * (u + 1.393 + 0.667 * log(u + 1.444)))
    }

    /// 对称带状线（stripline）特征阻抗（Ω）。height：两参考面之间介质总厚度。
    public static func stripline(width: Double, height: Double, er: Double, copper: Double = 0.035) -> Double {
        let w = max(width, 0.01)
        let h = max(height, 0.02)
        let t = max(copper, 0.001)
        return 60 / sqrt(max(er, 1)) * log(4 * h / (0.67 * .pi * w * (0.8 + t / w)))
    }

    /// 二分求某目标阻抗对应的线宽（mm）。
    public static func width(forTarget target: Double, height: Double, er: Double, isStripline: Bool = false, copper: Double = 0.035) -> Double {
        var lo = 0.02, hi = 20.0
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            let z = isStripline ? stripline(width: mid, height: height, er: er, copper: copper)
                : microstrip(width: mid, height: height, er: er, copper: copper)
            if z > target { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    /// 当前工程叠层的 50Ω 线宽速查文本。
    public static func summary(design: Design) -> String {
        let st = design.rules.effectiveStackup
        var lines: [String] = []
        lines.append("叠层：\(st.layers.count) 层铜 · 总厚 \(String(format: "%.2f", st.totalThickness)) mm")
        let top = st.topDielectric
        let w50 = width(forTarget: 50, height: top.height, er: top.er)
        lines.append(String(format: "外层微带（h=%.3fmm, Er=%.1f）50Ω ≈ %.3f mm", top.height, top.er, w50))
        let inner = st.innerDielectric
        let wi = width(forTarget: 50, height: inner.height, er: inner.er, isStripline: true)
        lines.append(String(format: "内层带状线（h=%.3fmm, Er=%.1f）50Ω ≈ %.3f mm", inner.height, inner.er, wi))
        return lines.joined(separator: "\n")
    }
}

// MARK: - 网络类（Net Class）

/// 网络类：按名称通配符匹配网络，可覆盖线宽 / 间距。
public struct NetClass: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// 通配符模式（支持 * 前缀/后缀/中间，大小写不敏感）。
    public var patterns: [String]
    public var trackWidth: Double?
    public var clearance: Double?

    public init(id: UUID = UUID(), name: String, patterns: [String], trackWidth: Double? = nil, clearance: Double? = nil) {
        self.id = id
        self.name = name
        self.patterns = patterns
        self.trackWidth = trackWidth
        self.clearance = clearance
    }

    public func matches(_ netName: String) -> Bool {
        let s = netName.uppercased()
        for p in patterns {
            let pat = p.uppercased()
            if pat == "*" { return true }
            if pat.hasPrefix("*") && pat.hasSuffix("*") {
                if s.contains(String(pat.dropFirst().dropLast())) { return true }
            } else if pat.hasPrefix("*") {
                if s.hasSuffix(String(pat.dropFirst())) { return true }
            } else if pat.hasSuffix("*") {
                if s.hasPrefix(String(pat.dropLast())) { return true }
            } else if s == pat {
                return true
            }
        }
        return false
    }

    /// 常用预设：电源 / 差分 / 时钟。
    public static func presets() -> [NetClass] {
        [
            NetClass(name: "电源", patterns: ["*VCC*", "*VDD*", "VIN", "+3V3", "+5V", "GND"], trackWidth: 0.5, clearance: 0.25),
            NetClass(name: "差分", patterns: ["*_P", "*_N", "*_DP", "*_DM", "*+", "*-"], trackWidth: 0.15, clearance: 0.15),
            NetClass(name: "时钟", patterns: ["*CLK*", "*XTAL*", "*XIN*", "*XOUT*"], trackWidth: 0.15, clearance: 0.2)
        ]
    }
}

// MARK: - DFM（可制造性检查）

/// DFM 违规项（0.4）。
public struct DFMViolation: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case boardOutlineInvalid = "板框无效"
        case annularRing = "焊环过小"
        case drillTooSmall = "孔径过小"
        case holeToHole = "孔距过近"
        case holeToEdge = "钻孔离板边过近"
        case componentOutsideBoard = "器件超出板框"
        case padDrillMismatch = "焊盘小于钻孔"
    }

    public var id: UUID
    public var kind: Kind
    public var location: Vec2
    public var message: String

    public init(id: UUID = UUID(), kind: Kind, location: Vec2, message: String) {
        self.id = id
        self.kind = kind
        self.location = location
        self.message = message
    }
}

/// 可制造性检查（DFM）：焊环、孔径、孔距、孔到板边、器件越界 —— 对应 JLCPCB 常规工艺（最小焊环 0.08mm、孔距 0.5mm、孔边 0.3mm）。
public enum DFMEngine {
    public static let minAnnularRing = 0.08
    public static let minHoleSpacing = 0.5
    public static let minHoleToEdge = 0.3

    public static func check(_ design: Design) -> [DFMViolation] {
        var out: [DFMViolation] = []
        let boardBox = design.board.box
        if design.board.width <= 0 || design.board.height <= 0 {
            out.append(DFMViolation(kind: .boardOutlineInvalid, location: Vec2(design.board.width / 2, design.board.height / 2), message: "板框尺寸无效"))
            return out
        }
        let fmt: (Double) -> String = { String(format: "%.2f", $0) }

        // 孔位表
        var holes: [(position: Vec2, drill: Double, label: String)] = []
        for v in design.vias {
            let ring = (v.diameter - v.drill) / 2
            if ring < minAnnularRing - 1e-9 {
                out.append(DFMViolation(kind: .annularRing, location: v.position, message: "过孔焊环 \(fmt(ring)) mm < \(fmt(minAnnularRing)) mm（外径 \(fmt(v.diameter)) / 孔 \(fmt(v.drill))）"))
            }
            if v.drill < design.rules.minDrill - 1e-9 {
                out.append(DFMViolation(kind: .drillTooSmall, location: v.position, message: "过孔孔径 \(fmt(v.drill)) mm < 最小孔径 \(fmt(design.rules.minDrill)) mm"))
            }
            holes.append((v.position, v.drill, "过孔"))
        }
        for c in design.components {
            for p in c.pads where p.isThroughHole {
                let padMin = min(p.size.width, p.size.height)
                let ring = (padMin - p.drill) / 2
                if p.drill > 0 && ring < minAnnularRing - 1e-9 {
                    out.append(DFMViolation(kind: .annularRing, location: p.position, message: "\(c.reference) 焊盘 \(p.number) 焊环 \(fmt(ring)) mm < \(fmt(minAnnularRing)) mm"))
                }
                if p.drill > 0 && padMin < p.drill {
                    out.append(DFMViolation(kind: .padDrillMismatch, location: p.position, message: "\(c.reference) 焊盘 \(p.number) 尺寸 \(fmt(padMin)) mm 小于钻孔 \(fmt(p.drill)) mm"))
                }
                if p.drill > 0 { holes.append((p.position, p.drill, "\(c.reference).\(p.number)")) }
                if p.drill > 0 && p.drill < design.rules.minDrill - 1e-9 {
                    out.append(DFMViolation(kind: .drillTooSmall, location: p.position, message: "\(c.reference) 焊盘 \(p.number) 钻孔 \(fmt(p.drill)) mm < 最小孔径 \(fmt(design.rules.minDrill)) mm"))
                }
            }
        }

        // 孔到板边
        for h in holes {
            let d = Geometry.pointRectDistance(h.position, boardBox)
            if d < minHoleToEdge + h.drill / 2 - 1e-9 {
                out.append(DFMViolation(kind: .holeToEdge, location: h.position, message: "\(h.label) 钻孔边缘距板边 \(fmt(max(0, d - h.drill / 2))) mm < \(fmt(minHoleToEdge)) mm"))
            }
        }

        // 孔到孔（O(n²)，孔数上限 1500）
        if holes.count <= 1500 {
            for i in 0..<holes.count {
                for j in (i + 1)..<holes.count {
                    let a = holes[i], b = holes[j]
                    let d = a.position.distance(to: b.position)
                    let need = (a.drill + b.drill) / 2 + minHoleSpacing
                    if d < need - 1e-9 {
                        out.append(DFMViolation(kind: .holeToHole, location: Vec2((a.position.x + b.position.x) / 2, (a.position.y + b.position.y) / 2), message: "\(a.label) 与 \(b.label) 孔壁间距 \(fmt(max(0, d - (a.drill + b.drill) / 2))) mm < \(fmt(minHoleSpacing)) mm"))
                    }
                }
            }
        }

        // 器件越界
        for c in design.components {
            guard !c.pads.isEmpty else {
                if !boardBox.contains(c.position) {
                    out.append(DFMViolation(kind: .componentOutsideBoard, location: c.position, message: "\(c.reference) 位于板框外"))
                }
                continue
            }
            let outside = c.pads.filter { !boardBox.expanded(by: 1e-6).contains($0.position) }
            if !outside.isEmpty {
                out.append(DFMViolation(kind: .componentOutsideBoard, location: outside[0].position, message: "\(c.reference) 有 \(outside.count) 个焊盘超出板框"))
            }
        }
        return out
    }
}

// MARK: - 等长 / 蛇形长度匹配

/// 等长分析（差分对长度偏差）与蛇形等长补偿（0.4）。
public enum LengthMatchEngine {

    public struct Skew: Equatable, Sendable {
        public var pairID: UUID
        public var name: String
        public var lengthA: Double
        public var lengthB: Double
        public var skew: Double
    }

    /// 某网络所有走线的总长度（mm）。
    public static func trackLength(design: Design, netID: UUID) -> Double {
        design.tracks.filter { $0.netID == netID }.reduce(0) { $0 + $1.length }
    }

    /// 检查所有差分对的长度偏差（绝对值 mm）。
    public static func skewReport(design: Design) -> [Skew] {
        design.diffPairs.map { p in
            let a = trackLength(design: design, netID: p.netA)
            let b = trackLength(design: design, netID: p.netB)
            return Skew(pairID: p.id, name: p.name, lengthA: a, lengthB: b, skew: abs(a - b))
        }
    }

    /// 在较短的那个网络上选最长一段走线，替换为蛇形等长；返回调整的段数（1 成功，0 无需调整或失败）。
    @discardableResult
    public static func tune(design: inout Design, pair: DifferentialPair, tolerance: Double = 0.1, maxExtra: Double = 60.0) -> Int {
        let a = trackLength(design: design, netID: pair.netA)
        let b = trackLength(design: design, netID: pair.netB)
        let diff = abs(a - b)
        guard diff > tolerance else { return 0 }
        let shorterNet = a < b ? pair.netA : pair.netB
        var candidates = design.tracks.enumerated().filter { $0.element.netID == shorterNet }
        guard !candidates.isEmpty else { return 0 }
        candidates.sort { $0.element.length > $1.element.length }
        func tryOnce(_ extra: Double) -> Bool {
            for (idx, t) in design.tracks.enumerated() where t.netID == shorterNet {
                let maxLen = design.tracks.filter { $0.netID == shorterNet }.map(\.length).max() ?? 0
                guard abs(t.length - maxLen) < 1e-9 else { continue }
                let amplitude = max(0.35, min(1.2, t.width * 3))
                let pitch = amplitude * 2
                let extraNeeded = min(extra, maxExtra)
                let meander = DifferentialPairEngine.meander(path: [t.start, t.end], extra: extraNeeded, amplitude: amplitude, pitch: pitch)
                guard meander.count > 2 else { continue }
                design.tracks.remove(at: idx)
                _ = design.addTrackPath(meander, layer: t.layer, width: t.width, netID: t.netID)
                return true
            }
            return false
        }
        if tryOnce(diff) { return 1 }
        // 最长段太短放不下时，退而求其次：插入到当前最长段（meander 会按 pitch 自动截断）
        return 0
    }

    /// 对全部差分对做等长补偿，返回调整的对数。
    @discardableResult
    public static func tuneAll(design: inout Design, tolerance: Double = 0.1) -> Int {
        var count = 0
        for p in design.diffPairs {
            count += tune(design: &design, pair: p, tolerance: tolerance)
        }
        return count
    }
}
