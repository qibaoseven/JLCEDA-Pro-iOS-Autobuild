import Foundation

/// 立创EDA 标准版（EasyEDA Standard）JSON 导入器。
///
/// 标准版工程导出的 JSON：顶层可能是工程对象（含 `schematics` / `pcbs`，每项 `dataStr` 为字符串化的文档），
/// 也可能是单个 PCB 文档（`head` / `canvas` / `shape` 数组）。`shape` 每条为 `~` 分隔的图元字符串：
/// `TRACK~…`、`VIA~…`、`LIB~…~#@$PAD~…#@$TRACK~…` 等。
/// 坐标单位：1 单位 = 10 mil = 0.254 mm。
public enum EasyEDAStandardImporter {

    public static let mmPerUnit = 0.254

    // MARK: - 入口

    public static func isStandardJSON(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return false }
        return findBoardDoc(in: obj) != nil
    }

    public static func parse(_ data: Data, name: String) throws -> (design: Design, report: EasyEDAImportReport) {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw EasyEDAImportError.notStandardJSON
        }
        guard let board = findBoardDoc(in: root) else {
            throw EasyEDAImportError.noShapeData
        }
        var title = name.isEmpty ? "立创EDA 标准版导入" : name
        if let d = root as? [String: Any], let t = d["title"] as? String, !t.isEmpty { title = t }
        return parseBoard(board, title: title)
    }

    /// 在任意 JSON 结构中寻找 PCB 文档（带 `shape` 数组的字典）。
    static func findBoardDoc(in any: Any, depth: Int = 0) -> [String: Any]? {
        guard depth < 6 else { return nil }
        if let d = any as? [String: Any] {
            if let shapes = d["shape"] as? [Any], !shapes.isEmpty || d["head"] != nil {
                return d
            }
            if let ds = d["dataStr"] as? String, let dd = ds.data(using: .utf8),
               let inner = try? JSONSerialization.jsonObject(with: dd) {
                if let b = findBoardDoc(in: inner, depth: depth + 1) { return b }
            }
            if let ds = d["dataStr"] as? [String: Any], let b = findBoardDoc(in: ds, depth: depth + 1) {
                return b
            }
            // 优先搜 pcbs 字段
            if let pcbs = d["pcbs"] as? [Any] {
                for item in pcbs {
                    if let b = findBoardDoc(in: item, depth: depth + 1) { return b }
                }
            }
            for (_, v) in d {
                if let b = findBoardDoc(in: v, depth: depth + 1) { return b }
            }
        } else if let arr = any as? [Any] {
            for item in arr {
                if let b = findBoardDoc(in: item, depth: depth + 1) { return b }
            }
        }
        return nil
    }

    // MARK: - 解析

    struct RawPad {
        var number: String
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var shape: PadShape
        var isThroughHole: Bool
        var drill: Double
        var cornerRadius: Double
        var netName: String?
    }

    struct RawComp {
        var reference: String
        var value: String
        var footprint: String
        var x: Double
        var y: Double
        var rotation: Double
        var bottom: Bool
        var pads: [RawPad]
    }

    struct RawTrack {
        var layerId: Int
        var a: (Double, Double)
        var b: (Double, Double)
        var width: Double
        var netName: String?
    }

    struct RawVia {
        var x: Double
        var y: Double
        var diameter: Double
        var drill: Double
        var netName: String?
    }

    static func d(_ s: String?) -> Double? {
        guard let s else { return nil }
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : Double(t)
    }

    static func parseBoard(_ board: [String: Any], title: String) -> (design: Design, report: EasyEDAImportReport) {
        var report = EasyEDAImportReport()
        report.format = "立创EDA 标准版"
        report.title = title

        let shapeStrings: [String] = (board["shape"] as? [Any] ?? []).compactMap { $0 as? String }

        var comps: [RawComp] = []
        var tracks: [RawTrack] = []
        var vias: [RawVia] = []
        var outlinePts: [(Double, Double)] = []
        var netNames = Set<String>()
        var skipped = 0
        var innerUsed = Set<Int>()

        func addTrack(layerId: Int, net: String, width: Double, pts: [(Double, Double)], rotateAround origin: (Double, Double)?, angle: Double, rotateAll: Bool) {
            var p = pts
            if rotateAll, let o = origin {
                p = pts.map { rotate($0, around: o, by: angle) }
            }
            if layerId == 10 || layerId == 11 {
                outlinePts.append(contentsOf: p)
                return
            }
            guard isCopperLayer(layerId) else { return }
            if layerId >= 21 { innerUsed.insert(layerId) }
            let netName = net.isEmpty ? nil : net
            if let n = netName { netNames.insert(n) }
            guard p.count >= 2 else { return }
            for i in 0..<(p.count - 1) {
                let a = p[i], b = p[i + 1]
                guard hypot(b.0 - a.0, b.1 - a.1) > 1e-6 else { continue }
                tracks.append(RawTrack(layerId: layerId, a: a, b: b, width: width, netName: netName))
            }
        }

        func parsePoints(_ s: String) -> [(Double, Double)] {
            let nums = s.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            var out: [(Double, Double)] = []
            var i = 0
            while i + 1 < nums.count {
                out.append((nums[i], nums[i + 1]))
                i += 2
            }
            return out
        }

        for shape in shapeStrings {
            let fields = shape.components(separatedBy: "~")
            guard let kind = fields.first else { continue }
            let a = Array(fields.dropFirst())

            switch kind {
            case "TRACK":
                // width, layer, net, coords, id, locked
                guard a.count >= 4, let width = d(a[0]), let layer = Int(a[1]) else { continue }
                let pts = parsePoints(a[3])
                addTrack(layerId: layer, net: a[2], width: width, pts: pts, rotateAround: nil, angle: 0, rotateAll: false)

            case "VIA":
                // x, y, diameter, net, holeRadius, id, locked
                guard a.count >= 5, let x = d(a[0]), let y = d(a[1]), let dia = d(a[2]) else { continue }
                let net = a[3]
                let netName = net.isEmpty ? nil : net
                if let n = netName { netNames.insert(n) }
                let drill = (d(a[4]) ?? 0) * 2
                vias.append(RawVia(x: x, y: y, diameter: dia, drill: drill, netName: netName))

            case "LIB":
                // x, y, attrs, rotation, importFlag, id, ..., 后接 #@$ 分隔的子图元
                guard a.count >= 2, let lx = d(a[0]), let ly = d(a[1]) else { continue }
                let attrStr = a.count > 2 ? a[2] : ""
                let rot = a.count > 3 ? (d(a[3]) ?? 0) : 0
                var ref = ""
                var fpName = ""
                var value = ""
                let attrParts = attrStr.components(separatedBy: "`")
                var ai = 0
                while ai + 1 < attrParts.count {
                    let k = attrParts[ai].trimmingCharacters(in: .whitespaces).lowercased()
                    let v = attrParts[ai + 1]
                    if k == "package" { fpName = v }
                    else if k == "designator" { ref = v }
                    else if k == "name" || k == "value" { value = v }
                    ai += 2
                }
                let subShapes = shape.components(separatedBy: "#@$").dropFirst()
                let origin = (lx, ly)
                let rad = rot * .pi / 180
                let cosR = cos(rad), sinR = sin(rad)

                var pads: [RawPad] = []
                var compBottom = false
                for sub in subShapes {
                    let sf = sub.components(separatedBy: "~")
                    guard let sk = sf.first else { continue }
                    let sa = Array(sf.dropFirst())
                    switch sk {
                    case "PAD":
                        // shape, x, y, width, height, layerId, net, num, holeRadius, points, rotation, id, holeLength, holePoints, plated, locked
                        guard sa.count >= 11, let px = d(sa[1]), let py = d(sa[2]),
                              let w = d(sa[3]), let h = d(sa[4]), let layer = Int(sa[5]) else { continue }
                        let pshape = sa[0].uppercased()
                        let net = sa[6]
                        let num = sa[7]
                        let holeR = d(sa[8]) ?? 0
                        let padRot = d(sa[10]) ?? 0
                        let pos = rotate((px, py), around: origin, by: rot)
                        let isTH = layer == 11
                        if layer == 2 { compBottom = true }
                        var pw = w, ph = h
                        let pr = (padRot + rot) * .pi / 180
                        if abs(sin(pr)) > 0.7 { swap(&pw, &ph) }
                        let shape: PadShape
                        switch pshape {
                        case "ELLIPSE": shape = abs(pw - ph) / max(pw, ph, 1e-9) < 0.05 ? .circle : .oval
                        case "RECT": shape = .rectangle
                        default: shape = .oval
                        }
                        let netName = net.isEmpty ? nil : net
                        if let n = netName { netNames.insert(n) }
                        pads.append(RawPad(
                            number: num, x: pos.0, y: pos.1, width: pw, height: ph,
                            shape: shape, isThroughHole: isTH, drill: holeR * 2, cornerRadius: 0, netName: netName
                        ))

                    case "TRACK":
                        // width, layer, net, coords, id, locked
                        guard sa.count >= 4, let width = d(sa[0]), let layer = Int(sa[1]) else { continue }
                        let pts = parsePoints(sa[3]).map { rotate($0, around: origin, by: rot) }
                        addTrack(layerId: layer, net: sa[2], width: width, pts: pts, rotateAround: nil, angle: 0, rotateAll: false)

                    case "TEXT":
                        // type, x, y, lineWidth, angle, mirror, layer, net, fontSize, text, ...
                        if sa.count >= 10, sa[0] == "P", ref.isEmpty {
                            ref = sa[9]
                        }
                        continue

                    default:
                        // ARC / CIRCLE / HOLE / SOLIDREGION 等封装内图元跳过
                        continue
                    }
                }
                _ = (cosR, sinR)
                let placed = rotate((lx, ly), around: (0, 0), by: 0)
                pads.sort { $0.number.localizedStandardCompare($1.number) == .orderedAscending }
                if ref.isEmpty { ref = "U?" }
                comps.append(RawComp(
                    reference: ref, value: value, footprint: fpName.isEmpty ? "LIB" : fpName,
                    x: placed.0, y: placed.1, rotation: rot, bottom: compBottom, pads: pads
                ))

            case "ARC":
                skipped += 1
            case "COPPERAREA", "SOLIDREGION":
                skipped += 1
            case "HOLE":
                skipped += 1
            case "PAD":
                // 顶层 PAD 仅当作独立焊盘/过孔，跳过
                skipped += 1
            default:
                // TEXT / RECT / CIRCLE / DIMENSION 等非铜图元忽略
                continue
            }
        }

        // ---- 板框 ----
        var minX = Double.greatestFiniteMagnitude, minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        func take(_ x: Double, _ y: Double) {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
        if !outlinePts.isEmpty {
            for p in outlinePts { take(p.0, p.1) }
        } else {
            for c in comps { for p in c.pads { take(p.x, p.y) } }
            for t in tracks { take(t.a.0, t.a.1); take(t.b.0, t.b.1) }
            for v in vias { take(v.x, v.y) }
            if minX > maxX {
                minX = 0; maxX = 1000; minY = 0; maxY = 1000
            } else {
                report.warnings.append("未找到板框（10/11 层 TRACK），板框按铜箔外接矩形估计")
            }
        }

        // 单位换算
        var unit = mmPerUnit
        let rawW = maxX - minX, rawH = maxY - minY
        if rawW * unit > 600 || rawH * unit > 600 { unit *= 0.1 }
        let ox = minX, oy = minY
        func fx(_ v: Double) -> Double { (v - ox) * unit }
        func fy(_ v: Double) -> Double { (v - oy) * unit }

        let innerCount = innerUsed.count
        let copperCount: Int
        if innerCount == 0 { copperCount = 2 }
        else if innerCount <= 2 { copperCount = 4 }
        else { copperCount = 6 }
        if innerCount > 4 {
            report.warnings.append("原板内层超过 4 层，多出的内层走线已并入 In4")
        }
        func copperLayer(_ layerId: Int) -> LayerID? {
            switch layerId {
            case 1: return .topCopper
            case 2: return .bottomCopper
            case 21...24:
                let slots: [LayerID] = [.inner1, .inner2, .inner3, .inner4]
                return slots[min(layerId - 21, 3)]
            case 25...50:
                return .inner4
            default: return nil
            }
        }

        var design = Design(name: title)
        design.board = BoardShape(width: max(rawW * unit, 1), height: max(rawH * unit, 1), cornerRadius: 0, outline: nil)
        design.rules.copperLayerCount = copperCount

        var netIDByName: [String: UUID] = [:]
        var nets: [Net] = []
        for n in netNames.sorted() {
            let net = Net(name: n)
            nets.append(net)
            netIDByName[n] = net.id
        }
        design.nets = nets

        var components: [Component] = []
        var padCount = 0
        var compsToAdd: [Component] = []
        for rc in comps {
            var pads: [Pad] = []
            for rp in rc.pads {
                let pad = Pad(
                    number: rp.number,
                    position: Vec2(fx(rp.x), fy(rp.y)),
                    size: Size2(max(rp.width * unit, 0.05), max(rp.height * unit, 0.05)),
                    shape: rp.shape,
                    isThroughHole: rp.isThroughHole,
                    drill: rp.drill * unit,
                    cornerRadius: 0,
                    netID: rp.netName.flatMap { netIDByName[$0] },
                    isBottomSide: rc.bottom
                )
                pads.append(pad)
            }
            padCount += pads.count
            var body = Size2(1, 1)
            if let first = pads.first {
                var b = first.boundingBox
                for p in pads.dropFirst() { b = b.union(p.boundingBox) }
                body = Size2(max(b.width, 0.5), max(b.height, 0.5))
            }
            var rot = rc.rotation.truncatingRemainder(dividingBy: 360)
            if rot < 0 { rot += 360 }
            compsToAdd.append(Component(
                reference: rc.reference, value: rc.value, footprint: rc.footprint,
                position: Vec2(fx(rc.x), fy(rc.y)), rotation: rot, body: body, pads: pads
            ))
        }
        components = compsToAdd
        design.components = components

        var outTracks: [Track] = []
        for t in tracks {
            guard let layer = copperLayer(t.layerId) else { continue }
            let a = Vec2(fx(t.a.0), fy(t.a.1)), b = Vec2(fx(t.b.0), fy(t.b.1))
            guard a.distance(to: b) > 1e-6 else { continue }
            outTracks.append(Track(layer: layer, start: a, end: b, width: max(t.width * unit, 0.05), netID: t.netName.flatMap { netIDByName[$0] }))
        }
        design.tracks = outTracks

        var outVias: [Via] = []
        for v in vias {
            outVias.append(Via(position: Vec2(fx(v.x), fy(v.y)), diameter: max(v.diameter * unit, 0.2), drill: max(v.drill * unit, 0.1), netID: v.netName.flatMap { netIDByName[$0] }))
        }
        design.vias = outVias

        report.components = design.components.count
        report.pads = padCount
        report.tracks = outTracks.count
        report.vias = outVias.count
        report.nets = nets.count
        report.copperLayers = copperCount
        report.widthMM = rawW * unit
        report.heightMM = rawH * unit
        report.skipped = skipped
        if skipped > 0 {
            report.warnings.append("\(skipped) 个暂不支持的图元（覆铜区/圆弧/孔等）已跳过")
        }
        design.nets = nets
        return (design, report)
    }

    static func isCopperLayer(_ id: Int) -> Bool {
        id == 1 || id == 2 || (id >= 21 && id <= 50)
    }

    static func rotate(_ p: (Double, Double), around o: (Double, Double), by degrees: Double) -> (Double, Double) {
        if degrees == 0 { return p }
        let r = degrees * .pi / 180
        let dx = p.0 - o.0, dy = p.1 - o.1
        return (o.0 + dx * cos(r) - dy * sin(r), o.1 + dx * sin(r) + dy * cos(r))
    }
}
