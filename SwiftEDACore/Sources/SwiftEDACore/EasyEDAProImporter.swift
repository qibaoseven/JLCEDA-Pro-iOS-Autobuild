import Foundation

/// 立创EDA 专业版工程归档（.epro / .epro2）导入器。
///
/// `.epro2` 是 ZIP：内含 `project2.json`（工程标题等）与一个或多个 `.epru` 日志文档；
/// `.epru` 每行一条记录：`{"type":…,"ticket":…,"id":…}||{…载荷…}|`。
/// 本导入器读取其中的 PCB 文档以及被器件引用的 FOOTPRINT 文档，转换为 SwiftEDA 的 `Design`。
public enum EasyEDAProImporter {

    /// 坐标单位：立创EDA 专业版内部 1 单位 = 1 mil = 0.0254 mm（实测 0402 焊盘 22.27 单位 ≈ 0.57 mm）。
    public static let mmPerUnit = 0.0254

    // MARK: - 入口

    /// 是否为专业版归档（ZIP 内含 .epru）。
    public static func isProArchive(_ data: Data) -> Bool {
        guard let entries = try? ZipReader.read(data) else { return false }
        return entries.contains { $0.path.lowercased().hasSuffix(".epru") }
    }

    public static func parse(_ data: Data, name: String) throws -> (design: Design, report: EasyEDAImportReport) {
        let entries: [ZipEntry]
        do {
            entries = try ZipReader.read(data)
        } catch {
            throw EasyEDAImportError.notProArchive
        }
        guard let epru = entries.first(where: { $0.path.lowercased().hasSuffix(".epru") }) else {
            throw EasyEDAImportError.notProArchive
        }

        var title = name.isEmpty ? "立创EDA Pro 导入" : name
        if let pj = entries.first(where: { ($0.path as NSString).lastPathComponent.lowercased() == "project2.json" }),
           let obj = try? JSONSerialization.jsonObject(with: pj.data) as? [String: Any],
           let t = obj["title"] as? String, !t.trimmingCharacters(in: .whitespaces).isEmpty {
            title = t
        }

        return try parseEpru(Data(epru.data), title: title)
    }

    // MARK: - 日志解析

    struct Rec {
        var ticket: Double
        var type: String
        var id: String
        var inner: [String: Any]
    }

    enum DocMode: Equatable {
        case ignore
        case pcb
        case footprint(String)
    }

    static func parseEpru(_ data: Data, title: String) throws -> (design: Design, report: EasyEDAImportReport) {
        let text = String(decoding: data, as: UTF8.self)
        var mode: DocMode = .ignore

        // PCB 文档：按 (type,id) 合并，ticket 大者胜
        var pcbRecs: [String: Rec] = [:]
        // 封装文档：uuid -> (padId -> 载荷)
        var fpPads: [String: [String: [String: Any]]] = [:]
        var fpNames: [String: String] = [:]
        var sawPCB = false

        func parseJSON(_ s: Substring) -> Any? {
            let d = Data(s.utf8)
            return try? JSONSerialization.jsonObject(with: d, options: [])
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = rawLine
            if line.hasSuffix("\r") { line = line.dropLast() }
            guard let bar = line.range(of: "||") else { continue }
            let outerStr = line[line.startIndex..<bar.lowerBound]
            var innerStr = line[bar.upperBound...]
            if innerStr.hasSuffix("|") { innerStr = innerStr.dropLast() }
            guard let outer = parseJSON(outerStr) as? [String: Any],
                  let type = outer["type"] as? String else { continue }

            if type == "DOCHEAD" {
                if let head = parseJSON(innerStr) as? [String: Any],
                   let docType = head["docType"] as? String {
                    let uuid = (head["uuid"] as? String) ?? ""
                    switch docType {
                    case "PCB":
                        mode = .pcb
                        sawPCB = true
                    case "FOOTPRINT":
                        mode = .footprint(uuid)
                    default:
                        mode = .ignore
                    }
                }
                continue
            }

            switch mode {
            case .ignore:
                continue
            case .footprint(let uuid):
                guard type == "PAD" else { continue }
                guard let inner = parseJSON(innerStr) as? [String: Any] else { continue }
                let padId = stringValue(outer["id"]) ?? UUID().uuidString
                fpPads[uuid, default: [:]][padId] = inner
                if type == "ATTR" {
                    // unreachable; kept for clarity
                }
            case .pcb:
                let key = type + "\u{1}" + (stringValue(outer["id"]) ?? "single")
                if innerStr.isEmpty || innerStr == "\"\"" || innerStr == "null" {
                    pcbRecs.removeValue(forKey: key)
                    continue
                }
                guard let inner = parseJSON(innerStr) as? [String: Any] else { continue }
                let ticket = doubleValue(outer["ticket"]) ?? 0
                if let existing = pcbRecs[key], existing.ticket > ticket { continue }
                pcbRecs[key] = Rec(ticket: ticket, type: type, id: stringValue(outer["id"]) ?? "single", inner: inner)
            }
        }

        // 封装名称（可选）
        // 注：FOOTPRINT 文档中的 ATTR 目前未收集；封装名回退为 uuid。

        guard sawPCB else { throw EasyEDAImportError.noPCBDocument }

        return buildDesign(pcbRecs: Array(pcbRecs.values), fpPads: fpPads, fpNames: fpNames, title: title)
    }

    // MARK: - 构建 Design

    struct RawPad {
        var number: String
        var x: Double       // raw units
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
        var rawLayerId: Int
        var startX: Double
        var startY: Double
        var endX: Double
        var endY: Double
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

    static func buildDesign(
        pcbRecs: [Rec], fpPads: [String: [String: [String: Any]]], fpNames: [String: String], title: String
    ) -> (design: Design, report: EasyEDAImportReport) {
        var report = EasyEDAImportReport()
        report.format = "立创EDA 专业版"
        report.title = title

        var byType: [String: [Rec]] = [:]
        for r in pcbRecs { byType[r.type, default: []].append(r) }

        // ---- 图层 ----
        var layerTypeById: [Int: String] = [:]
        var layerNameById: [Int: String] = [:]
        for r in byType["LAYER"] ?? [] {
            guard let lid = layerId(fromJSONID: r.id) else { continue }
            layerTypeById[lid] = (r.inner["layerType"] as? String)?.uppercased()
            layerNameById[lid] = r.inner["layerName"] as? String
        }
        let topId = layerTypeById.first(where: { $0.value == "TOP" })?.key ?? 1
        let bottomId = layerTypeById.first(where: { $0.value == "BOTTOM" })?.key ?? 2
        let outlineId = layerTypeById.first(where: { $0.value == "OUTLINE" })?.key ?? 11
        let multiId = layerTypeById.first(where: { $0.value == "MULTI" })?.key ?? 12
        let allSignalIds = layerTypeById.filter { $0.value == "SIGNAL" }.keys.sorted()
        // 优先用 LAYER_PHYS（层压结构）里的铜层判断真实层数：material 含“铜”或厚度>0
        var physCopper = Set<Int>()
        for r in byType["LAYER_PHYS"] ?? [] {
            guard let lid = layerId(fromJSONID: r.id) else { continue }
            let material = (r.inner["material"] as? String) ?? ""
            let thick = doubleValue(r.inner["thickness"]) ?? 0
            if material.contains("铜") || (thick > 0 && layerTypeById[lid] == "SIGNAL") {
                physCopper.insert(lid)
            }
        }
        let physSignals = allSignalIds.filter { physCopper.contains($0) }
        let signalIds = physSignals.isEmpty ? allSignalIds : physSignals
        let totalCopper = max(physCopper.count >= 2 ? physCopper.count : 0, 2 + signalIds.count)
        let copperCount: Int
        if totalCopper <= 2 { copperCount = 2 }
        else if totalCopper <= 4 { copperCount = 4 }
        else { copperCount = 6 }
        let innerSlots = copperCount - 2

        var innerMap: [Int: LayerID] = [:]
        let slots: [LayerID] = [.inner1, .inner2, .inner3, .inner4]
        if innerSlots > 0 {
            if signalIds.count <= innerSlots {
                for (i, sid) in signalIds.enumerated() { innerMap[sid] = slots[i] }
            } else {
                for (i, sid) in signalIds.enumerated() {
                    let slot = Int((Double(i) * Double(innerSlots - 1) / Double(max(1, signalIds.count - 1))).rounded())
                    innerMap[sid] = slots[min(slot, innerSlots - 1)]
                }
                report.warnings.append("原板为 \(totalCopper) 层，超过 6 层上限：多出的内层走线已并入相邻内层（合并显示）")
            }
        }
        func copperLayer(_ layerId: Int?) -> LayerID? {
            guard let layerId else { return nil }
            if layerId == topId { return .topCopper }
            if layerId == bottomId { return .bottomCopper }
            return innerMap[layerId]
        }

        // ---- 网络名收集 ----
        var netNames = Set<String>()
        var padNetMap: [String: String] = [:]   // "compId\u{1}padNum" -> net
        for r in byType["PAD_NET"] ?? [] {
            guard let arr = jsonArrayString(r.id), arr.count >= 3 else { continue }
            let comp = arr[1]
            let padNum = arr[2]
            if let net = r.inner["padNet"] as? String, !net.isEmpty {
                padNetMap[comp + "\u{1}" + padNum] = net
                netNames.insert(net)
            }
        }
        for r in byType["NET"] ?? [] {
            if let arr = jsonArrayString(r.id), arr.count >= 2, !arr[1].isEmpty { netNames.insert(arr[1]) }
        }
        for r in byType["LINE"] ?? [] {
            if let n = r.inner["netName"] as? String, !n.isEmpty { netNames.insert(n) }
        }
        for r in byType["POLY"] ?? [] {
            if let n = r.inner["netName"] as? String, !n.isEmpty, copperLayer(intValue(r.inner["layerId"])) != nil { netNames.insert(n) }
        }
        for r in byType["VIA"] ?? [] {
            if let n = r.inner["netName"] as? String, !n.isEmpty { netNames.insert(n) }
        }

        // ---- 器件与焊盘 ----
        var attrsByParent: [String: [String: String]] = [:]
        for r in byType["ATTR"] ?? [] {
            guard let parent = r.inner["parentId"] as? String, !parent.isEmpty,
                  let key = r.inner["key"] as? String, let value = stringValue(r.inner["value"]) ?? (r.inner["value"] as? String) else { continue }
            attrsByParent[parent, default: [:]][key] = value
        }

        var rawComps: [RawComp] = []
        for r in byType["COMPONENT"] ?? [] {
            let cid = r.id
            let cx = doubleValue(r.inner["x"]) ?? 0
            let cy = doubleValue(r.inner["y"]) ?? 0
            let angle = doubleValue(r.inner["angle"]) ?? 0
            let layerId = intValue(r.inner["layerId"])
            let bottom = (layerId == bottomId)
            let attrs = attrsByParent[cid] ?? [:]
            let fpID = attrs["Footprint"] ?? ""
            let ref = attrs["Designator"] ?? cid
            let value = attrs["Value"] ?? ""
            let fpName = fpNames[fpID] ?? fpID
            var pads: [RawPad] = []
            let padDicts = fpPads[fpID] ?? [:]
            let rad = angle * .pi / 180
            let cosA = cos(rad), sinA = sin(rad)
            for (_, p) in padDicts {
                let num = stringValue(p["num"]) ?? ""
                var lx = doubleValue(p["centerX"]) ?? 0
                var ly = doubleValue(p["centerY"]) ?? 0
                let padLayer = intValue(p["layerId"])
                let holeObj = p["hole"] as? [String: Any]
                let isTH = (padLayer == multiId) || (padLayer == nil) || (holeObj != nil)
                if bottom { ly = -ly }
                let ax = cx + lx * cosA - ly * sinA
                let ay = cy + lx * sinA + ly * cosA
                let dp = p["defaultPad"] as? [String: Any] ?? [:]
                var w = doubleValue(dp["width"]) ?? 0
                var h = doubleValue(dp["height"]) ?? 0
                let ptype = (dp["padType"] as? String)?.uppercased() ?? "RECT"
                let radius = doubleValue(dp["radius"]) ?? 0
                let padAngle = (doubleValue(p["padAngle"]) ?? 0) + angle
                let pr = padAngle * .pi / 180
                if abs(sin(pr)) > 0.7 { swap(&w, &h) }
                if w <= 0 { w = max(h, 1) }
                if h <= 0 { h = max(w, 1) }
                let shape: PadShape
                switch ptype {
                case "ELLIPSE":
                    shape = abs(w - h) / max(w, h) < 0.05 ? .circle : .oval
                case "OVAL", "ROUND":
                    shape = .oval
                case "RECT":
                    shape = radius > 0 ? .roundRect : .rectangle
                default:
                    shape = .oval
                }
                var drill = 0.0
                if let holeObj {
                    let hw = doubleValue(holeObj["width"]) ?? 0
                    let hh = doubleValue(holeObj["height"]) ?? hw
                    drill = min(hw, hh)
                    if drill <= 0 { drill = max(hw, hh) }
                }
                let net = padNetMap[cid + "\u{1}" + num]
                    ?? ((p["netName"] as? String).flatMap { $0.isEmpty ? nil : $0 })
                pads.append(RawPad(
                    number: num, x: ax, y: ay, width: w, height: h, shape: shape,
                    isThroughHole: isTH, drill: drill, cornerRadius: radius, netName: net
                ))
            }
            pads.sort { $0.number.localizedStandardCompare($1.number) == .orderedAscending }
            rawComps.append(RawComp(reference: ref, value: value, footprint: fpName, x: cx, y: cy, rotation: angle, bottom: bottom, pads: pads))
        }

        // ---- 走线 ----
        var rawTracks: [RawTrack] = []
        var outlineArcPts: [(Double, Double)] = []
        var skipped = 0
        for r in byType["LINE"] ?? [] {
            guard let layer = copperLayer(intValue(r.inner["layerId"])) else {
                skipped += 1
                continue
            }
            let sx = doubleValue(r.inner["startX"]) ?? 0
            let sy = doubleValue(r.inner["startY"]) ?? 0
            let ex = doubleValue(r.inner["endX"]) ?? 0
            let ey = doubleValue(r.inner["endY"]) ?? 0
            let w = doubleValue(r.inner["width"]) ?? 0
            let net = (r.inner["netName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            guard hypot(ex - sx, ey - sy) > 1e-6 else { continue }
            rawTracks.append(RawTrack(rawLayerId: intValue(r.inner["layerId"]) ?? layer.numberForPro, startX: sx, startY: sy, endX: ex, endY: ey, width: w, netName: net))
        }
        // POLY 折线（铜层）→ 拆成线段
        for r in byType["POLY"] ?? [] {
            guard let lid = intValue(r.inner["layerId"]), copperLayer(lid) != nil,
                  let path = r.inner["path"] as? [Any] else { continue }
            let pts = flattenPolygonPath(path)
            guard pts.count >= 2 else { continue }
            let w = doubleValue(r.inner["width"]) ?? 0
            let net = (r.inner["netName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1]
                guard hypot(b.0 - a.0, b.1 - a.1) > 1e-6 else { continue }
                rawTracks.append(RawTrack(rawLayerId: lid, startX: a.0, startY: a.1, endX: b.0, endY: b.1, width: w, netName: net))
            }
        }
        // ARC 铜层 → 按圆心角离散成折线；板框层圆弧计入板框点集
        var arcsTessellated = 0
        for r in byType["ARC"] ?? [] {
            let sx = doubleValue(r.inner["startX"]) ?? 0
            let sy = doubleValue(r.inner["startY"]) ?? 0
            let ex = doubleValue(r.inner["endX"]) ?? 0
            let ey = doubleValue(r.inner["endY"]) ?? 0
            let sweep = doubleValue(r.inner["angle"]) ?? 0
            let w = doubleValue(r.inner["width"]) ?? 0
            let net = (r.inner["netName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            guard hypot(ex - sx, ey - sy) > 1e-6 else { continue }
            let pts = [(sx, sy)] + EasyEDAArc.tessellate(start: (sx, sy), end: (ex, ey), sweepDegrees: sweep)
            if intValue(r.inner["layerId"]) == outlineId {
                outlineArcPts.append(contentsOf: pts)
                continue
            }
            guard let lid = intValue(r.inner["layerId"]), copperLayer(lid) != nil else { continue }
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1]
                guard hypot(b.0 - a.0, b.1 - a.1) > 1e-6 else { continue }
                rawTracks.append(RawTrack(rawLayerId: lid, startX: a.0, startY: a.1, endX: b.0, endY: b.1, width: w, netName: net))
            }
            arcsTessellated += 1
        }
        if arcsTessellated > 0 { report.warnings.append("\(arcsTessellated) 段铜箔圆弧已按圆心角离散为折线") }

        // ---- 过孔 ----
        var rawVias: [RawVia] = []
        for r in byType["VIA"] ?? [] {
            let x = doubleValue(r.inner["centerX"]) ?? 0
            let y = doubleValue(r.inner["centerY"]) ?? 0
            let d = doubleValue(r.inner["viaDiameter"]) ?? 14
            let h = doubleValue(r.inner["holeDiameter"]) ?? 8
            let net = (r.inner["netName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            rawVias.append(RawVia(x: x, y: y, diameter: d, drill: h, netName: net))
        }

        // ---- 板框（OUTLINE 层） ----
        var outlinePts: [(Double, Double)] = []
        for r in (byType["POLY"] ?? []) where intValue(r.inner["layerId"]) == outlineId {
            if let path = r.inner["path"] as? [Any] {
                let pts = flattenPolygonPath(path)
                outlinePts.append(contentsOf: pts)
            }
        }
        for r in (byType["LINE"] ?? []) where intValue(r.inner["layerId"]) == outlineId {
            outlinePts.append((doubleValue(r.inner["startX"]) ?? 0, doubleValue(r.inner["startY"]) ?? 0))
            outlinePts.append((doubleValue(r.inner["endX"]) ?? 0, doubleValue(r.inner["endY"]) ?? 0))
        }
        outlinePts.append(contentsOf: outlineArcPts)
        for r in (byType["FILL"] ?? []).filter({ intValue($0.inner["layerId"]) == outlineId }) {
            if let path = r.inner["path"] as? [Any] {
                for ring in path { if let arr = ring as? [Any] { outlinePts.append(contentsOf: flattenSinglePolygon(arr)) } }
            }
        }

        // 铜箔范围（用于过滤板框层上的杂散图元）
        var cMinX = Double.greatestFiniteMagnitude, cMinY = Double.greatestFiniteMagnitude
        var cMaxX = -Double.greatestFiniteMagnitude, cMaxY = -Double.greatestFiniteMagnitude
        func grow(_ x: Double, _ y: Double, _ r: Double) {
            cMinX = min(cMinX, x - r); cMaxX = max(cMaxX, x + r)
            cMinY = min(cMinY, y - r); cMaxY = max(cMaxY, y + r)
        }
        for c in rawComps {
            for p in c.pads { grow(p.x, p.y, max(p.width, p.height) / 2) }
        }
        for t in rawTracks {
            let r = t.width / 2
            grow(t.startX, t.startY, r); grow(t.endX, t.endY, r)
        }
        for v in rawVias { grow(v.x, v.y, v.diameter / 2) }
        let hasCopper = cMinX <= cMaxX

        var minX = Double.greatestFiniteMagnitude, minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        func take(_ x: Double, _ y: Double) {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
        if hasCopper {
            let margin = 20.0 / mmPerUnit * 5 // 5 mm 外扩容差
            let filtered = outlinePts.filter { $0.0 >= cMinX - margin && $0.0 <= cMaxX + margin && $0.1 >= cMinY - margin && $0.1 <= cMaxY + margin }
            let use = filtered.count >= 8 ? filtered : outlinePts
            if !use.isEmpty {
                for p in use { take(p.0, p.1) }
            }
        } else {
            for p in outlinePts { take(p.0, p.1) }
        }
        if minX > maxX {
            // 没有任何板框线索：用铜箔范围兜底
            if hasCopper {
                minX = cMinX; maxX = cMaxX; minY = cMinY; maxY = cMaxY
                report.warnings.append("未找到板框层，板框按铜箔外接矩形估计")
            } else {
                minX = 0; maxX = 1000; minY = 0; maxY = 1000
            }
        }

        // 单位换算（默认 1 单位 = 1 mil）；若换算后尺寸荒谬则自动缩放 0.1 倍
        var unit = mmPerUnit
        let rawW = maxX - minX, rawH = maxY - minY
        if rawW * unit > 600 || rawH * unit > 600 { unit *= 0.1 }
        let ox = minX, oy = minY
        func fx(_ v: Double) -> Double { (v - ox) * unit }
        func fy(_ v: Double) -> Double { (v - oy) * unit }

        let widthMM = rawW * unit
        let heightMM = rawH * unit

        // ---- 组装 Design ----
        var design = Design(name: title)
        design.board = BoardShape(width: max(widthMM, 1), height: max(heightMM, 1), cornerRadius: 0, outline: nil)
        design.rules.copperLayerCount = copperCount

        var netIDByName: [String: UUID] = [:]
        var nets: [Net] = []
        for name in netNames.sorted() {
            let n = Net(name: name)
            nets.append(n)
            netIDByName[name] = n.id
        }
        design.nets = nets

        var components: [Component] = []
        var padCount = 0
        for rc in rawComps {
            var pads: [Pad] = []
            for rp in rc.pads {
                let pos = Vec2(fx(rp.x), fy(rp.y))
                let pad = Pad(
                    number: rp.number,
                    position: pos,
                    size: Size2(max(rp.width * unit, 0.05), max(rp.height * unit, 0.05)),
                    shape: rp.shape,
                    isThroughHole: rp.isThroughHole,
                    drill: rp.drill * unit,
                    cornerRadius: rp.cornerRadius * unit,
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
            components.append(Component(
                reference: rc.reference,
                value: rc.value,
                footprint: rc.footprint,
                position: Vec2(fx(rc.x), fy(rc.y)),
                rotation: rot,
                body: body,
                pads: pads
            ))
        }
        design.components = components

        var tracks: [Track] = []
        for rt in rawTracks {
            guard let layer = copperLayer(rt.rawLayerId) else { continue }
            let a = Vec2(fx(rt.startX), fy(rt.startY))
            let b = Vec2(fx(rt.endX), fy(rt.endY))
            guard a.distance(to: b) > 1e-6 else { continue }
            tracks.append(Track(
                layer: layer, start: a, end: b,
                width: max(rt.width * unit, 0.05),
                netID: rt.netName.flatMap { netIDByName[$0] }
            ))
        }
        design.tracks = tracks

        var vias: [Via] = []
        for rv in rawVias {
            vias.append(Via(
                position: Vec2(fx(rv.x), fy(rv.y)),
                diameter: max(rv.diameter * unit, 0.2),
                drill: max(rv.drill * unit, 0.1),
                netID: rv.netName.flatMap { netIDByName[$0] }
            ))
        }
        design.vias = vias

        // ---- 覆铜 POUR / 实心填充 FILL → CopperPour（含挖空环）----
        var pours: [CopperPour] = []
        var pourSkipped = 0
        func rings(_ any: Any?) -> [[Vec2]] {
            guard let arr = any as? [Any] else { return [] }
            return extractPolygons(arr).map { poly in poly.map { Vec2(fx($0.0), fy($0.1)) } }.filter { $0.count >= 3 }
        }
        for r in byType["POUR"] ?? [] {
            guard let layer = copperLayer(intValue(r.inner["layerId"])), let path = r.inner["path"] else { pourSkipped += 1; continue }
            let rs = rings(path)
            guard let first = rs.first, abs(Geometry.polygonArea(first)) > 0.001 else { pourSkipped += 1; continue }
            let outline = Geometry.polygonArea(first) < 0 ? first.reversed() : first
            let netName = (r.inner["netName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let keepIsland = intValue(r.inner["keepIsland"]) ?? 1
            pours.append(CopperPour(
                netID: netName.flatMap { netIDByName[$0] }, layer: layer, outline: Array(outline),
                clearance: design.rules.clearance, hatchSpacing: 0, hatchWidth: 0.3,
                priority: intValue(r.inner["order"]) ?? 0,
                cutouts: Array(rs.dropFirst()), thermalRelief: true, islandRemoval: keepIsland == 1
            ))
        }
        for r in byType["FILL"] ?? [] {
            guard let layer = copperLayer(intValue(r.inner["layerId"])), let path = r.inner["path"] else { pourSkipped += 1; continue }
            let rs = rings(path)
            guard let first = rs.first, abs(Geometry.polygonArea(first)) > 0.001 else { pourSkipped += 1; continue }
            let outline = Geometry.polygonArea(first) < 0 ? first.reversed() : first
            let netName = (r.inner["netName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let style = intValue(r.inner["fillStyle"]) ?? 0
            pours.append(CopperPour(
                netID: netName.flatMap { netIDByName[$0] }, layer: layer, outline: Array(outline),
                clearance: design.rules.clearance, hatchSpacing: style == 1 ? 0.5 : 0, hatchWidth: 0.3,
                priority: 0, cutouts: Array(rs.dropFirst()), thermalRelief: false, islandRemoval: true
            ))
        }
        design.pours = pours

        // ---- 禁止区域 REGION → KeepoutZone ----
        var keepouts: [KeepoutZone] = []
        for r in byType["REGION"] ?? [] {
            guard let path = r.inner["path"] else { continue }
            let rs = rings(path)
            guard let outer = rs.first else { continue }
            let prohibit = (r.inner["prohibitType"] as? [Any] ?? []).compactMap { intValue($0) }
            let noTracks = prohibit.contains(5) || prohibit.contains(1)
            let noVias = prohibit.contains(3)
            let noPours = prohibit.contains(7) || prohibit.contains(4) || prohibit.contains(8) || prohibit.contains(6)
            let layers: [LayerID] = copperLayer(intValue(r.inner["layerId"])).map { [$0] } ?? []
            let all = prohibit.isEmpty
            keepouts.append(KeepoutZone(
                name: (r.inner["name"] as? String) ?? "禁止区域", outline: outer, layers: layers,
                noTracks: noTracks || all, noVias: noVias || all, noPours: noPours || all
            ))
        }
        design.keepouts = keepouts

        report.components = components.count
        report.pads = padCount
        report.tracks = tracks.count
        report.vias = vias.count
        report.nets = nets.count
        report.copperLayers = copperCount
        report.widthMM = widthMM
        report.heightMM = heightMM
        report.pours = pours.count
        report.keepouts = keepouts.count
        report.skipped = pourSkipped + skipped
        if pourSkipped > 0 {
            report.warnings.append("\(pourSkipped) 个铺铜/填充无法解析，已跳过")
        }
        if skipped > 0 {
            report.warnings.append("\(skipped) 个非铜层 LINE 图元已忽略")
        }
        if components.isEmpty && tracks.isEmpty {
            report.warnings.append("PCB 文档里没有解析出任何器件或走线")
        }
        return (design, report)
    }

    // MARK: - 小工具

    static func stringValue(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    /// 解析形如 `["LAYER",1]` 的 id 字符串（也可能是纯数字）。
    static func layerId(fromJSONID id: String) -> Int? {
        if let n = Int(id) { return n }
        guard let arr = jsonArrayString(id), arr.count >= 2 else { return nil }
        return Int(arr[1])
    }

    /// 解析形如 `["PAD_NET","e0","2","e12"]` 的 JSON 数组字符串。
    static func jsonArrayString(_ s: String) -> [String]? {
        guard s.hasPrefix("["), let data = s.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        return arr.map { item -> String in
            if let str = item as? String { return str }
            if let n = item as? NSNumber { return n.stringValue }
            return ""
        }
    }

    /// 展开立创EDA 多边形路径（`x y L x y ... / ARC ... / C ... / R ... / CIRCLE ...`）为折线点。
    static func flattenPolygonPath(_ path: [Any]) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        var i = 0
        let n = path.count
        while i < n {
            let item = path[i]
            if let s = item as? String {
                let t = s.uppercased()
                if t == "L" {
                    i += 1
                } else if t == "ARC" {
                    // 当前点 → ARC, endX, endY, sweepAngle（角度，逆时针为正）
                    i += 1
                    if i + 2 < n, let ex = doubleValue(path[i]), let ey = doubleValue(path[i + 1]), let sweep = doubleValue(path[i + 2]) {
                        let start = out.last ?? (ex, ey)
                        out.append(contentsOf: EasyEDAArc.tessellate(start: start, end: (ex, ey), sweepDegrees: sweep))
                        i += 3
                    }
                } else if t == "CARC" {
                    i += 1
                    // 中心圆弧：centerX centerY endX endY，仅取终点兜底
                    if i + 3 < n, let ex = doubleValue(path[i + 2]), let ey = doubleValue(path[i + 3]) {
                        out.append((ex, ey)); i += 4
                    }
                } else if t == "C" {
                    i += 1
                    // 3 个控制点共 6 个数字
                    var skipped = 0
                    while i < n && skipped < 6 && doubleValue(path[i]) != nil { i += 1; skipped += 1 }
                } else {
                    i += 1
                }
                continue
            }
            if let x = doubleValue(item), i + 1 < n, let y = doubleValue(path[i + 1]) {
                out.append((x, y))
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    /// 展开复杂多边形路径：返回若干环（外环在前、挖空环在后）。
    static func extractPolygons(_ path: [Any]) -> [[(Double, Double)]] {
        if path.isEmpty { return [] }
        // 直接就是单条折线（首元素是数字或 "L"/"ARC" 字符串）
        if doubleValue(path[0]) != nil {
            return [flattenPolygonPath(path)]
        }
        if let head = path[0] as? String, ["L", "ARC", "CARC", "C"].contains(head.uppercased()) {
            return [flattenPolygonPath(path)]
        }
        var out: [[(Double, Double)]] = []
        for item in path {
            if let arr = item as? [Any] {
                let poly = flattenSinglePolygon(arr)
                if poly.count >= 3 { out.append(poly) }
            }
        }
        return out
    }

    /// 复杂多边形中的单个环（`["R", x, y, w, h, rot, round]` 或点序列 / `["CIRCLE", cx, cy, r]`）。
    static func flattenSinglePolygon(_ ring: [Any]) -> [(Double, Double)] {
        if let head = ring.first as? String {
            let t = head.uppercased()
            if t == "R", ring.count >= 5,
               let x = doubleValue(ring[1]), let y = doubleValue(ring[2]),
               let w = doubleValue(ring[3]), let h = doubleValue(ring[4]) {
                return [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
            }
            if t == "CIRCLE", ring.count >= 4,
               let cx = doubleValue(ring[1]), let cy = doubleValue(ring[2]), let r = doubleValue(ring[3]) {
                return (0..<16).map { k in
                    let a = Double(k) / 16.0 * 2 * .pi
                    return (cx + r * cos(a), cy + r * sin(a))
                }
            }
        }
        return flattenPolygonPath(ring)
    }
}

private extension LayerID {
    /// Pro 里内部层用的“编号”仅用于搬运 RawTrack，实际映射由 layerForProNumber 决定。
    var numberForPro: Int {
        switch self {
        case .topCopper: return 1
        case .bottomCopper: return 2
        case .inner1: return 15
        case .inner2: return 16
        case .inner3: return 17
        case .inner4: return 18
        case .topSilk: return 3
        case .bottomSilk: return 4
        case .boardOutline: return 11
        }
    }
}
