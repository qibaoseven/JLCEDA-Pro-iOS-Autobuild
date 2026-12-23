import Foundation

/// 导出的文本文件（内容 + 建议文件名）。
public struct GeneratedFile: Equatable, Sendable {
    public var name: String
    public var contents: String

    public init(name: String, contents: String) {
        self.name = name
        self.contents = contents
    }
}

/// 轻量 Gerber（RS-274X）+ Excellon 钻孔导出。
///
/// MVP 支持：顶层铜箔、底层铜箔（水平镜像，符合 Gerber 从顶面观察的约定）、板框轮廓、插件孔与过孔。
/// 圆角矩形焊盘按矩形输出（提示：生产前请用专业 CAM 工具复核）。
public enum GerberExporter {

    public static func export(_ design: Design) -> [GeneratedFile] {
        let base = sanitizedBaseName(design.name)
        var files: [GeneratedFile] = []
        let layers = design.rules.activeCopperLayers
        let total = layers.count
        for (i, layer) in layers.enumerated() {
            let lnum = i + 1
            let suffix: String
            let function: String
            switch layer {
            case .topCopper:
                suffix = "F_Cu"; function = "Copper,L1,Top"
            case .bottomCopper:
                suffix = "B_Cu"; function = "Copper,L\(total),Bot"
            default:
                suffix = layer.shortName.replacingOccurrences(of: ".", with: "_")
                function = "Copper,L\(lnum),Inr"
            }
            files.append(GeneratedFile(
                name: "\(base)-\(suffix).gbr",
                contents: copperGerber(design, layer: layer, fileFunction: function, mirrorX: layer == .bottomCopper)
            ))
        }
        files.append(GeneratedFile(name: "\(base)-Edge_Cuts.gbr", contents: outlineGerber(design)))
        files.append(GeneratedFile(name: "\(base)-PTH.drl", contents: drillFile(design)))
        return files
    }

    // MARK: - Gerber (RS-274X)

    private static func coord(_ mm: Double) -> Int {
        Int((mm * 1_000_000).rounded())
    }

    private static func copperGerber(_ design: Design, layer: LayerID, fileFunction: String, mirrorX: Bool) -> String {
        let board = design.board
        func map(_ p: Vec2) -> (Int, Int) {
            let x = mirrorX ? board.width - p.x : p.x
            let y = board.height - p.y
            return (coord(x), coord(y))
        }

        // ---- 收集光圈 ----
        var apertureCodes: [String: Int] = [:]
        var apertureDefs: [(code: Int, text: String)] = []
        var nextCode = 10
        func aperture(_ definition: String) -> Int {
            if let code = apertureCodes[definition] { return code }
            let code = nextCode
            nextCode += 1
            apertureCodes[definition] = code
            apertureDefs.append((code, definition))
            return code
        }
        func circleAperture(_ diameter: Double) -> Int {
            aperture(String(format: "C,%.6f", diameter))
        }

        let layerTracks = design.tracks.filter { $0.layer == layer }
        for t in layerTracks { _ = circleAperture(t.width) }
        // 覆铜填充线
        let pourStrokes = CopperPourEngine.allStrokes(design: design).filter { $0.layer == layer }
        for st in pourStrokes { _ = circleAperture(st.width) }
        // 泪滴
        let teardrops: [TeardropPolygon] = design.rules.teardropsEnabled ? TeardropEngine.generate(design).filter { $0.layer == layer } : []
        for v in design.vias { _ = circleAperture(v.diameter) }
        for c in design.components {
            for p in c.pads where p.sits(on: layer) {
                switch p.shape {
                case .circle:
                    _ = circleAperture(min(p.size.width, p.size.height))
                case .rectangle, .roundRect:
                    _ = aperture(String(format: "R,%.6fX%.6f", p.size.width, p.size.height))
                case .oval:
                    _ = aperture(String(format: "O,%.6fX%.6f", p.size.width, p.size.height))
                }
            }
        }

        // ---- 头部 ----
        var out = ""
        out += "%TF.FileFunction,\(fileFunction)*%\n"
        out += "%TF.GenerationSoftware,SwiftEDA,SwiftEDA,0.3*%\n"
        out += "%FSLAX46Y46*%\n"
        out += "%MOMM*%\n"
        out += "%LPD*%\n"
        for (code, text) in apertureDefs {
            out += "%ADD\(code)\(text)*%\n"
        }

        // ---- 走线 ----
        var currentAperture = -1
        for t in layerTracks {
            let code = circleAperture(t.width)
            if code != currentAperture {
                out += "D\(code)*\n"
                currentAperture = code
            }
            let a = map(t.start)
            let b = map(t.end)
            out += "X\(a.0)Y\(a.1)D02*\n"
            out += "X\(b.0)Y\(b.1)D01*\n"
        }

        // ---- 覆铜填充线 ----
        for st in pourStrokes {
            let code = circleAperture(st.width)
            if code != currentAperture {
                out += "D\(code)*\n"
                currentAperture = code
            }
            let a = map(st.start)
            let b = map(st.end)
            out += "X\(a.0)Y\(a.1)D02*\n"
            out += "X\(b.0)Y\(b.1)D01*\n"
        }

        // ---- 泪滴（G36/G37 多边形区域）----
        for td in teardrops where td.points.count >= 3 {
            out += "G36*\n"
            let pts = td.points.map(map)
            out += "X\(pts[0].0)Y\(pts[0].1)D02*\n"
            for q in pts.dropFirst() {
                out += "X\(q.0)Y\(q.1)D01*\n"
            }
            out += "X\(pts[0].0)Y\(pts[0].1)D01*\n"
            out += "G37*\n"
        }

        // ---- 过孔（所有铜层都有）----
        for v in design.vias {
            let code = circleAperture(v.diameter)
            if code != currentAperture {
                out += "D\(code)*\n"
                currentAperture = code
            }
            let p = map(v.position)
            out += "X\(p.0)Y\(p.1)D03*\n"
        }

        // ---- 焊盘 ----
        for c in design.components {
            for p in c.pads where p.sits(on: layer) {
                let code: Int
                switch p.shape {
                case .circle:
                    code = circleAperture(min(p.size.width, p.size.height))
                case .rectangle, .roundRect:
                    code = aperture(String(format: "R,%.6fX%.6f", p.size.width, p.size.height))
                case .oval:
                    code = aperture(String(format: "O,%.6fX%.6f", p.size.width, p.size.height))
                }
                if code != currentAperture {
                    out += "D\(code)*\n"
                    currentAperture = code
                }
                let pt = map(p.position)
                out += "X\(pt.0)Y\(pt.1)D03*\n"
            }
        }

        out += "M02*\n"
        return out
    }

    private static func outlineGerber(_ design: Design) -> String {
        let board = design.board
        let points = board.outlinePoints(cornerSegments: 8).map { p in
            (x: coord(p.x), y: coord(board.height - p.y))
        }
        var out = ""
        out += "%TF.FileFunction,Profile,NP*%\n"
        out += "%TF.GenerationSoftware,SwiftEDA,SwiftEDA,0.3*%\n"
        out += "%FSLAX46Y46*%\n"
        out += "%MOMM*%\n"
        out += "%LPD*%\n"
        out += "%ADD10C,0.100000*%\n"
        out += "D10*\n"
        guard let first = points.first else {
            out += "M02*\n"
            return out
        }
        out += "X\(first.x)Y\(first.y)D02*\n"
        for p in points.dropFirst() {
            out += "X\(p.x)Y\(p.y)D01*\n"
        }
        out += "X\(first.x)Y\(first.y)D01*\n"
        out += "M02*\n"
        return out
    }

    // MARK: - Excellon drill

    private static func drillFile(_ design: Design) -> String {
        let board = design.board
        var holesByDrill: [Double: [Vec2]] = [:]
        for c in design.components {
            for p in c.pads where p.isThroughHole && p.drill > 0 {
                holesByDrill[p.drill, default: []].append(p.position)
            }
        }
        for v in design.vias where v.drill > 0 {
            holesByDrill[v.drill, default: []].append(v.position)
        }
        let drills = holesByDrill.keys.sorted()

        var out = ""
        out += "M48\n"
        out += ";DRILL file {SwiftEDA}\n"
        out += ";FORMAT={-:-/ absolute / metric / decimal}\n"
        out += "FMAT,2\n"
        out += "METRIC\n"
        for (index, d) in drills.enumerated() {
            out += String(format: "T%dC%.3f\n", index + 1, d)
        }
        out += "%\n"
        out += "G90\n"
        out += "G05\n"
        for (index, d) in drills.enumerated() {
            out += "T\(index + 1)\n"
            let holes = (holesByDrill[d] ?? []).sorted { a, b in a.y == b.y ? a.x < b.x : a.y < b.y }
            for h in holes {
                out += String(format: "X%.3fY%.3f\n", h.x, board.height - h.y)
            }
        }
        out += "T0\n"
        out += "M30\n"
        return out
    }

    // MARK: - Naming

    static func sanitizedBaseName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "board" }
        let mapped = trimmed.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == "." { return ch }
            return "_"
        }
        var result = String(mapped)
        while result.contains("__") { result = result.replacingOccurrences(of: "__", with: "_") }
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return result.isEmpty ? "board" : result
    }
}