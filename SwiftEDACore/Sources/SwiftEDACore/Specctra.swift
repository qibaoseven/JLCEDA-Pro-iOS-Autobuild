import Foundation

/// 极简 S 表达式解析器（用于 Specctra DSN/SES 与 KiCad 文件）。
public indirect enum SExpr: Equatable, Sendable {
    case atom(String)
    case list([SExpr])

    public var atomValue: String? {
        if case .atom(let s) = self { return s }
        return nil
    }

    public var listValue: [SExpr]? {
        if case .list(let l) = self { return l }
        return nil
    }

    /// 列表首元素（通常是关键字 / 名称）。
    public var head: String? { listValue?.first?.atomValue }

    /// 按关键字查找子列表。
    public func children(_ key: String) -> [SExpr] {
        (listValue ?? []).filter { $0.head == key }
    }

    public func firstChild(_ key: String) -> SExpr? {
        (listValue ?? []).first { $0.head == key }
    }

    public var number: Double? {
        guard let s = atomValue else { return nil }
        return Double(s)
    }

    public var stringValue: String? {
        guard let s = atomValue else { return nil }
        if s.count >= 2 && s.hasPrefix("\"") && s.hasSuffix("\"") {
            return String(s.dropFirst().dropLast())
        }
        return s
    }
}

public enum SExprParser {

    public static func parse(_ text: String) -> [SExpr] {
        var tokens: [String] = []
        var i = text.startIndex
        let n = text.endIndex
        while i < n {
            let ch = text[i]
            if ch.isWhitespace { i = text.index(after: i); continue }
            if ch == "(" || ch == ")" { tokens.append(String(ch)); i = text.index(after: i); continue }
            if ch == "\"" {
                var s = "\""
                i = text.index(after: i)
                while i < n && text[i] != "\"" {
                    if text[i] == "\\" { i = text.index(after: i); if i < n { s.append(text[i]); i = text.index(after: i) }; continue }
                    s.append(text[i])
                    i = text.index(after: i)
                }
                s.append("\"")
                if i < n { i = text.index(after: i) }
                tokens.append(s)
                continue
            }
            var s = ""
            while i < n {
                let c = text[i]
                if c.isWhitespace || c == "(" || c == ")" { break }
                s.append(c)
                i = text.index(after: i)
            }
            tokens.append(s)
        }
        var pos = 0
        func parseExpr() -> SExpr {
            guard pos < tokens.count else { return .list([]) }
            let t = tokens[pos]
            pos += 1
            if t == "(" {
                var items: [SExpr] = []
                while pos < tokens.count && tokens[pos] != ")" {
                    items.append(parseExpr())
                }
                if pos < tokens.count { pos += 1 } // skip ')'
                return .list(items)
            }
            return .atom(t)
        }
        var result: [SExpr] = []
        while pos < tokens.count { result.append(parseExpr()) }
        return result
    }

    /// 解析单个顶层表达式（文件第一个 S 表达式）。
    public static func parseSingle(_ text: String) -> SExpr? {
        parse(text).first
    }
}

/// Specctra DSN 导出（供 FreeRouting / OpenRouting 等外部自动布线器读取）。
public enum DSNExporter {

    public static let resolution = 10000.0

    public static func export(_ design: Design) -> String {
        let S = resolution
        let board = design.board
        func cx(_ v: Double) -> Int { Int((v * S).rounded()) }
        func dsnY(_ y: Double) -> Int { Int(((board.height - y) * S).rounded()) }
        var out = "(pcb \"\(escape(design.name))\"\n"
        out += "  (parser\n    (host_cad \"SwiftEDA\")\n    (host_version \"0.3\")\n  )\n"
        out += "  (resolution mm \(Int(S)))\n"
        out += "  (unit mm)\n"

        // ---- structure ----
        out += "  (structure\n"
        for (i, layer) in design.rules.activeCopperLayers.enumerated() {
            out += "    (layer \(layer.shortName)\n      (type signal)\n      (property\n        (index \(i))\n      )\n    )\n"
        }
        out += "    (boundary\n      (path pcb 0"
        for p in board.outlinePoints(cornerSegments: 4) {
            out += "  \(cx(p.x)) \(dsnY(p.y))"
        }
        if let first = board.outlinePoints(cornerSegments: 4).first {
            out += "  \(cx(first.x)) \(dsnY(first.y))"
        }
        out += ")\n    )\n"
        let viaName = "Via_\(fmt(design.rules.viaDiameter))_\(fmt(design.rules.viaDrill))"
        out += "    (via \"\(viaName)\")\n"
        out += "  )\n"

        // ---- placement ----
        out += "  (placement\n"
        for c in design.components {
            out += "    (component \(c.reference)\n      (place \(c.reference) \(cx(c.position.x)) \(dsnY(c.position.y)) front \(Int((-c.rotation).rounded())))\n    )\n"
        }
        out += "  )\n"

        // ---- library ----
        out += "  (library\n"
        // 过孔 padstack
        out += "    (padstack \"\(viaName)\"\n"
        for layer in design.rules.activeCopperLayers {
            out += "      (shape (circle \(layer.shortName) \(cx(design.rules.viaDiameter))))\n"
        }
        out += "    )\n"
        // 器件封装
        var seen = Set<String>()
        for c in design.components {
            let imgName = imageName(for: c)
            if seen.contains(imgName) { continue }
            seen.insert(imgName)
            out += "    (image \(imgName)\n"
            for p in c.pads {
                let local = (p.position - c.position).rotated(byDegrees: -c.rotation)
                let psName = padstackName(p)
                out += "      (pin \(psName) \(p.number) \(cx(local.x)) \(cx(local.y)))\n"
            }
            out += "    )\n"
            for p in c.pads {
                out += "    (padstack \(padstackName(p))\n"
                if p.shape == .circle {
                    let d = min(p.size.width, p.size.height)
                    for layer in padLayers(p, design: design) {
                        out += "      (shape (circle \(layer.shortName) \(cx(d))))\n"
                    }
                } else {
                    let hw = p.size.width / 2, hh = p.size.height / 2
                    for layer in padLayers(p, design: design) {
                        out += "      (shape (rect \(layer.shortName) \(cx(-hw)) \(cx(-hh)) \(cx(hw)) \(cx(hh))))\n"
                    }
                }
                out += "    )\n"
            }
        }
        out += "  )\n"

        // ---- network ----
        out += "  (network\n"
        for net in design.nets {
            var pins: [String] = []
            for c in design.components {
                for p in c.pads where p.netID == net.id {
                    pins.append("\(c.reference)-\(p.number)")
                }
            }
            guard !pins.isEmpty else { continue }
            out += "    (net \"\(escape(net.name))\"\n"
            if pins.count > 1 {
                out += "      (connect \(pins.joined(separator: " ")))\n"
            }
            out += "    )\n"
        }
        out += "  )\n"

        // ---- wiring（已有走线）----
        out += "  (wiring\n"
        for t in design.tracks {
            guard let net = design.net(withID: t.netID) else { continue }
            out += "    (wire (path \(t.layer.shortName) \(cx(t.width)) \(cx(t.start.x)) \(dsnY(t.start.y)) \(cx(t.end.x)) \(dsnY(t.end.y))) (net \"\(escape(net.name))\"))\n"
        }
        for v in design.vias {
            guard let net = design.net(withID: v.netID) else { continue }
            out += "    (via \"\(viaName)\" \(cx(v.position.x)) \(dsnY(v.position.y)) (net \"\(escape(net.name))\"))\n"
        }
        out += "  )\n"
        out += ")\n"
        return out
    }

    static func imageName(for c: Component) -> String {
        if let tpl = FootprintLibrary.all.first(where: { $0.footprint == c.footprint && $0.padCount == c.pads.count }) {
            return tpl.id
        }
        return "image_\(c.pads.count)pins"
    }

    static func padstackName(_ p: Pad) -> String {
        let shape: String
        switch p.shape {
        case .circle: shape = "C"
        case .rectangle, .roundRect: shape = "R"
        case .oval: shape = "O"
        }
        return "Pad_\(p.isThroughHole ? "TH" : "SMD")_\(shape)_\(fmt(p.size.width))x\(fmt(p.size.height))"
    }

    static func padLayers(_ p: Pad, design: Design) -> [LayerID] {
        p.isThroughHole ? design.rules.activeCopperLayers : [.topCopper]
    }

    static func fmt(_ v: Double) -> String {
        String(format: "%.3f", v).replacingOccurrences(of: ".", with: "_")
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\"", with: "'")
    }
}

/// Specctra SES 导入（读取 FreeRouting / OpenRouting 等自动布线器输出的会话文件）。
public enum SESImporter {

    public struct Result: Equatable, Sendable {
        public var tracksAdded: Int = 0
        public var viasAdded: Int = 0
        public var netsTouched: Int = 0
        public var warnings: [String] = []

        public init() {}
    }

    /// 解析 SES 并写入 design（需要 design.board.height 做 y 轴翻转）。
    @discardableResult
    public static func importSession(_ text: String, into design: inout Design) -> Result {
        var result = Result()
        guard let root = SExprParser.parseSingle(text) else {
            result.warnings.append("SES 解析失败：不是有效的 S 表达式")
            return result
        }
        // 单位换算：resolution <unit> <value>
        var unitToMM = 1.0
        func readResolution(_ node: SExpr) {
            if let res = node.firstChild("resolution"), let list = res.listValue, list.count >= 3 {
                let unit = list[1].atomValue ?? "mm"
                let value = list[2].number ?? 10000
                if value > 0 {
                    unitToMM = (unit == "mm" ? 1.0 : (unit == "mil" ? 0.0254 : (unit == "inch" ? 25.4 : 1.0))) / value
                }
            }
        }
        readResolution(root)

        let routesNodes: [SExpr]
        if let routes = root.firstChild("routes") {
            readResolution(routes)
            routesNodes = [routes]
        } else {
            routesNodes = [root]
        }
        let boardH = design.board.height
        var netLookup: [String: UUID] = [:]
        for n in design.nets { netLookup[n.name] = n.id }

        for routes in routesNodes {
            let networkOut = routes.children("network_out") + routes.children("network_in") + (root.firstChild("routes") == nil ? routes.children("network") : [])
            for netNode in networkOut {
                for netEntry in netNode.listValue ?? [] where netEntry.head == "net" {
                    let list = netEntry.listValue ?? []
                    guard list.count >= 2, let netName = list[1].stringValue else { continue }
                    var netID = netLookup[netName]
                    if netID == nil {
                        let n = Net(name: netName)
                        design.nets.append(n)
                        netLookup[netName] = n.id
                        netID = n.id
                    }
                    guard let nid = netID else { continue }
                    var touched = false
                    for child in list.dropFirst(2) {
                        guard let cl = child.listValue, let kind = cl.first?.atomValue else { continue }
                        if kind == "wire" {
                            for pathNode in child.children("path") {
                                let plist = pathNode.listValue ?? []
                                guard plist.count >= 4, let layerName = plist[1].atomValue,
                                      let layer = LayerID(rawValue: layerName), let w = plist[2].number else { continue }
                                let width = w * unitToMM
                                var coords: [Double] = []
                                for item in plist.dropFirst(3) {
                                    if let v = item.number { coords.append(v) }
                                }
                                var idx = 0
                                while idx + 3 < coords.count {
                                    let a = Vec2(coords[idx] * unitToMM, boardH - coords[idx + 1] * unitToMM)
                                    let b = Vec2(coords[idx + 2] * unitToMM, boardH - coords[idx + 3] * unitToMM)
                                    if a.distance(to: b) > 1e-9, design.addTrack(from: a, to: b, layer: layer, width: width, netID: nid) != nil {
                                        result.tracksAdded += 1
                                        touched = true
                                    }
                                    idx += 2
                                }
                            }
                        } else if kind == "via" {
                            // (via "padstack" X Y)
                            let nums = cl.dropFirst().compactMap { $0.number }
                            if nums.count >= 2 {
                                let p = Vec2(nums[0] * unitToMM, boardH - nums[1] * unitToMM)
                                design.addVia(at: p, diameter: design.rules.viaDiameter, drill: design.rules.viaDrill, netID: nid)
                                result.viasAdded += 1
                                touched = true
                            }
                        }
                    }
                    if touched { result.netsTouched += 1 }
                }
            }
        }
        if result.tracksAdded == 0 && result.viasAdded == 0 {
            result.warnings.append("SES 中没有找到可导入的走线或过孔")
        }
        return result
    }
}