import Foundation

/// Gerber 光圈类型（预览用）。
public enum GerberAperture: Equatable, Sendable {
    case circle(Double)
    case rectangle(Double, Double)
    case obround(Double, Double)

    public var halfWidth: Double {
        switch self {
        case .circle(let d): return d / 2
        case .rectangle(let w, _), .obround(let w, _): return w / 2
        }
    }
    public var halfHeight: Double {
        switch self {
        case .circle(let d): return d / 2
        case .rectangle(_, let h), .obround(_, let h): return h / 2
        }
    }
}

/// Gerber 图元（单位 mm，Gerber 原始坐标系 y 向上）。
public enum GerberPrimitive: Equatable, Sendable {
    case line(from: Vec2, to: Vec2, aperture: GerberAperture)
    case flash(at: Vec2, aperture: GerberAperture)
    case region(points: [Vec2])
}

/// 轻量 Gerber (RS-274X) 解析器：支持本项目导出的子集（FSLAX46Y46 / MOMM / ADD C,R,O / D01 D02 D03 / G36 G37 / G01），
/// 足以还原并预览多层铜箔、丝印、板框与钻孔前的图形。
public enum GerberParser {

    public static func parse(_ text: String) -> [GerberPrimitive] {
        var primitives: [GerberPrimitive] = []
        var apertures: [Int: GerberAperture] = [:]
        var currentAperture: GerberAperture?
        var current = Vec2.zero
        var havePoint = false
        var decimals = 6
        var unitScale = 1.0   // 转成 mm 的倍率（MOMM = 1，MOIN = 25.4）
        var regionMode = false
        var regionPoints: [Vec2] = []

        func handle(_ stmt: String) {
            var s = stmt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return }
            s = s.replacingOccurrences(of: "*", with: "")
            if s.hasPrefix("G04") { return }

            if s.hasPrefix("FS") {
                // FSLAX46Y46
                if let xIdx = s.firstIndex(of: "X"), let yIdx = s.firstIndex(of: "Y") {
                    let xPart = s[s.index(after: xIdx)..<yIdx]
                    let yPart = s[s.index(after: yIdx)...]
                    if let last = xPart.last, let d = Int(String(last)) { decimals = d }
                    _ = yPart
                }
                return
            }
            if s.hasPrefix("MO") {
                unitScale = s == "MOIN" ? 25.4 : 1.0
                return
            }
            if s.hasPrefix("ADD") {
                // ADD10C,0.300000
                let rest = String(s.dropFirst(3))
                guard let firstLetterIdx = rest.firstIndex(where: { $0.isLetter }) else { return }
                let code = Int(rest[..<firstLetterIdx]) ?? 10
                let shapeLetter = rest[firstLetterIdx]
                var paramStr = String(rest[rest.index(after: firstLetterIdx)...])
                if paramStr.hasPrefix(",") { paramStr.removeFirst() }
                let params = paramStr.split(separator: "X").compactMap { Double($0) }
                switch shapeLetter {
                case "C": apertures[code] = .circle((params.first ?? 0.1) * unitScale)
                case "R": apertures[code] = .rectangle((params.first ?? 0.1) * unitScale, ((params.count > 1 ? params[1] : params.first) ?? 0.1) * unitScale)
                case "O": apertures[code] = .obround((params.first ?? 0.1) * unitScale, ((params.count > 1 ? params[1] : params.first) ?? 0.1) * unitScale)
                default: break
                }
                return
            }
            if s.hasPrefix("G36") { regionMode = true; regionPoints = []; return }
            if s.hasPrefix("G37") {
                regionMode = false
                if regionPoints.count >= 3 { primitives.append(.region(points: regionPoints)) }
                regionPoints = []
                return
            }
            if s.hasPrefix("M02") || s.hasPrefix("M00") { return }
            if s.hasPrefix("G01") {
                let rest = String(s.dropFirst(3))
                if !rest.isEmpty { handle(rest) }
                return
            }
            // 光圈选择：D10 之类
            if s.hasPrefix("D"), let code = Int(s.dropFirst()), code >= 10 {
                currentAperture = apertures[code]
                return
            }

            // 坐标语句：X..Y..D01/02/03
            var xVal: Double?
            var yVal: Double?
            var dCode: Int?
            var idx = s.startIndex
            while idx < s.endIndex {
                let ch = s[idx]
                if ch == "X" || ch == "Y" || ch == "D" {
                    var j = s.index(after: idx)
                    var numStr = ""
                    while j < s.endIndex && (s[j].isNumber || s[j] == "-" || s[j] == "+") {
                        numStr.append(s[j])
                        j = s.index(after: j)
                    }
                    if ch == "D" {
                        dCode = Int(numStr)
                    } else if let v = Double(numStr) {
                        let mm = v / pow(10, Double(decimals)) * unitScale
                        if ch == "X" { xVal = mm } else { yVal = mm }
                    }
                    idx = j
                } else {
                    idx = s.index(after: idx)
                }
            }
            let newPoint = Vec2(xVal ?? current.x, yVal ?? current.y)
            let code = dCode ?? 1
            if code == 1 {
                if regionMode {
                    if regionPoints.isEmpty { regionPoints.append(current) }
                    regionPoints.append(newPoint)
                } else if havePoint, let ap = currentAperture {
                    primitives.append(.line(from: current, to: newPoint, aperture: ap))
                }
                current = newPoint
                havePoint = true
            } else if code == 2 {
                current = newPoint
                havePoint = true
            } else if code == 3 {
                if let ap = currentAperture {
                    primitives.append(.flash(at: newPoint, aperture: ap))
                }
                current = newPoint
                havePoint = true
            }
        }

        // 拆分成语句：%...% 为扩展命令，其余以 * 结尾
        var i = text.startIndex
        var buffer = ""
        while i < text.endIndex {
            let ch = text[i]
            if ch == "%" {
                if !buffer.isEmpty { handle(buffer); buffer = "" }
                var j = text.index(after: i)
                var ext = ""
                while j < text.endIndex && text[j] != "%" {
                    ext.append(text[j])
                    j = text.index(after: j)
                }
                // 扩展块里可能包含多条以 * 结尾的命令
                for part in ext.split(separator: "*") {
                    handle(String(part))
                }
                i = j < text.endIndex ? text.index(after: j) : j
            } else if ch == "*" {
                handle(buffer)
                buffer = ""
                i = text.index(after: i)
            } else if ch == "\n" || ch == "\r" || ch == " " || ch == "\t" {
                i = text.index(after: i)
            } else {
                buffer.append(ch)
                i = text.index(after: i)
            }
        }
        return primitives
    }

    /// 计算图元包围盒（mm）。
    public static func bounds(of primitives: [GerberPrimitive]) -> Box {
        var box: Box?
        func add(_ b: Box) {
            box = box.map { $0.union(b) } ?? b
        }
        for p in primitives {
            switch p {
            case .line(let a, let b, let ap):
                add(Box(a, b).expanded(by: max(ap.halfWidth, ap.halfHeight)))
            case .flash(let at, let ap):
                add(Box(minX: at.x - ap.halfWidth, minY: at.y - ap.halfHeight, maxX: at.x + ap.halfWidth, maxY: at.y + ap.halfHeight))
            case .region(let pts):
                guard let first = pts.first else { continue }
                var b = Box(first, first)
                for q in pts.dropFirst() { b = b.union(Box(q, q)) }
                add(b)
            }
        }
        return box ?? Box(minX: 0, minY: 0, maxX: 1, maxY: 1)
    }

    /// 把图元坐标转换为「y 向下」的显示坐标（y' = topY - y）。
    public static func flipped(_ primitives: [GerberPrimitive], topY: Double) -> [GerberPrimitive] {
        func f(_ p: Vec2) -> Vec2 { Vec2(p.x, topY - p.y) }
        return primitives.map { prim in
            switch prim {
            case .line(let a, let b, let ap): return .line(from: f(a), to: f(b), aperture: ap)
            case .flash(let at, let ap): return .flash(at: f(at), aperture: ap)
            case .region(let pts): return .region(points: pts.map(f))
            }
        }
    }
}
