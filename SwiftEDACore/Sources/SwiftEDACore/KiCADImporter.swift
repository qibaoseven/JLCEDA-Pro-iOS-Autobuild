import Foundation

/// KiCad `.kicad_pcb`（S 表达式）导入器：支持器件/焊盘/网络/走线/过孔/Edge.Cuts 板框（线段与圆弧近似）。
public enum KiCADImporter {

    public enum ImportError: Error, LocalizedError {
        case invalidFile
        case noContent

        public var errorDescription: String? {
            switch self {
            case .invalidFile: return "不是有效的 KiCad .kicad_pcb 文件（缺少 kicad_pcb 根节点）"
            case .noContent: return "KiCad 文件中没有可导入的内容"
            }
        }
    }

    public static func parse(_ text: String, name: String = "KiCad 导入") throws -> Design {
        guard let root = SExprParser.parseSingle(text), root.head == "kicad_pcb" else {
            throw ImportError.invalidFile
        }
        let children = root.listValue ?? []

        // ---- 网络表 ----
        var netMap: [Int: UUID] = [:]
        var design = Design(name: name, board: BoardShape(width: 60, height: 40, cornerRadius: 0), rules: DesignRules())
        for node in children where node.head == "net" {
            let list = node.listValue ?? []
            guard list.count >= 2, let num = Int(list[1].atomValue ?? "") else { continue }
            let netName: String
            if list.count >= 3, let s = list[2].stringValue, !s.isEmpty {
                netName = s
            } else {
                netName = "N\(num)"
            }
            if num == 0 && netName.isEmpty { continue }
            let net = Net(name: netName)
            design.nets.append(net)
            netMap[num] = net.id
        }

        // ---- 板框（Edge.Cuts）----
        var edgePoints: [Vec2] = []
        for node in children {
            guard let head = node.head, head == "gr_line" || head == "gr_arc" || head == "gr_rect" || head == "gr_poly" else { continue }
            if head == "gr_poly" {
                let ptsNode = node.firstChild("pts")
                for pt in ptsNode?.children("xy") ?? [] {
                    let l = pt.listValue ?? []
                    if l.count >= 3, let x = l[1].number, let y = l[2].number { edgePoints.append(Vec2(x, y)) }
                }
                continue
            }
            let layerNode = node.firstChild("layer")
            let layerName = layerNode?.listValue?.dropFirst().first?.stringValue ?? ""
            guard layerName == "Edge.Cuts" else { continue }
            if head == "gr_rect" {
                let s = node.firstChild("start"), e = node.firstChild("end")
                if let sx = s?.listValue, let ex = e?.listValue, sx.count >= 3, ex.count >= 3,
                   let x1 = sx[1].number, let y1 = sx[2].number, let x2 = ex[1].number, let y2 = ex[2].number {
                    edgePoints.append(contentsOf: [Vec2(x1, y1), Vec2(x2, y1), Vec2(x2, y2), Vec2(x1, y2)])
                }
                continue
            }
            let s = node.firstChild("start"), e = node.firstChild("end")
            if let sx = s?.listValue, let ex = e?.listValue, sx.count >= 3, ex.count >= 3,
               let x1 = sx[1].number, let y1 = sx[2].number, let x2 = ex[1].number, let y2 = ex[2].number {
                edgePoints.append(Vec2(x1, y1))
                edgePoints.append(Vec2(x2, y2))
            }
        }

        // 坐标偏移：让板框左上角对齐原点
        var offset = Vec2.zero
        var boardW = 60.0, boardH = 40.0
        var outline: [Vec2]?
        if edgePoints.count >= 4 {
            let minX = edgePoints.map { $0.x }.min()!, maxX = edgePoints.map { $0.x }.max()!
            let minY = edgePoints.map { $0.y }.min()!, maxY = edgePoints.map { $0.y }.max()!
            offset = Vec2(minX, minY)
            boardW = maxX - minX
            boardH = maxY - minY
            // 去重相邻重复点，形成闭合多边形
            var poly: [Vec2] = []
            for p in edgePoints {
                let q = p - offset
                if let last = poly.last, last.distance(to: q) < 1e-4 { continue }
                if poly.first?.distance(to: q) ?? 1 > 1e-4 { poly.append(q) }
            }
            if poly.count >= 3 {
                // 校验简单不交叉：直接使用
                outline = poly
            }
        }
        design.board = BoardShape(width: boardW, height: boardH, cornerRadius: 0, outline: outline)

        // ---- 器件（footprint / module）----
        for node in children where node.head == "footprint" || node.head == "module" {
            guard let list = node.listValue else { continue }
            let libName = list.count >= 2 ? (list[1].stringValue ?? "") : ""
            let atNode = node.firstChild("at")
            let atList = atNode?.listValue ?? []
            guard atList.count >= 3, let px = atList[1].number, let py = atList[2].number else { continue }
            let rot = atList.count >= 4 ? (atList[3].number ?? 0) : 0
            let position = Vec2(px, py) - offset

            var reference = "U?"
            var value = ""
            for t in node.children("fp_text") + node.children("property") {
                let tl = t.listValue ?? []
                guard tl.count >= 3 else { continue }
                let kind = tl[1].stringValue ?? ""
                let textVal = tl[2].stringValue ?? ""
                if kind == "reference" || kind == "Reference" { reference = textVal }
                if kind == "value" || kind == "Value" { value = textVal }
            }
            if reference.isEmpty || reference == "U?" { reference = "U\(abs(reference.hashValue % 900) + 100)" }

            var pads: [Pad] = []
            for padNode in node.children("pad") {
                let pl = padNode.listValue ?? []
                guard pl.count >= 4 else { continue }
                let number = pl[1].stringValue ?? "1"
                let type = pl[2].atomValue ?? "smd"
                let shape = pl[3].atomValue ?? "rect"
                let pat = padNode.firstChild("at")?.listValue ?? []
                guard pat.count >= 3, let lx = pat[1].number, let ly = pat[2].number else { continue }
                let sizeList = padNode.firstChild("size")?.listValue ?? []
                let w = sizeList.count >= 3 ? (sizeList[1].number ?? 1.6) : 1.6
                let h = sizeList.count >= 3 ? (sizeList[2].number ?? 1.6) : 1.6
                var drill = 0.0
                if let dNode = padNode.firstChild("drill"), let dl = dNode.listValue {
                    for item in dl.dropFirst() {
                        if let v = item.number { drill = v; break }
                    }
                }
                let isTH = type == "thru_hole" || type == "np_thru_hole"
                if drill == 0 && isTH { drill = min(w, h) * 0.5 }

                // 局部 → 绝对：KiCad 旋转方向与 SwiftEDA（y 向下，正角度顺时针）相反，取负
                let local = Vec2(lx, ly).rotated(byDegrees: -rot)
                let abs = position + local

                var padNetID: UUID?
                if let netNode = padNode.firstChild("net"), let nl = netNode.listValue {
                    if nl.count >= 2, let num = Int(nl[1].atomValue ?? "") { padNetID = netMap[num] }
                }
                let padShape: PadShape
                switch shape {
                case "circle": padShape = .circle
                case "oval": padShape = .oval
                case "roundrect": padShape = .roundRect
                default: padShape = .rectangle
                }
                pads.append(Pad(
                    number: number,
                    position: abs,
                    size: Size2(w, h),
                    shape: padShape,
                    isThroughHole: isTH,
                    drill: drill,
                    cornerRadius: padShape == .roundRect ? min(w, h) * 0.25 : 0,
                    netID: padNetID
                ))
            }
            // 器件本体：焊盘范围外扩 0.6mm（用于丝印框）
            var body = Size2(6, 4)
            if !pads.isEmpty {
                let minX = pads.map { $0.position.x }.min()!, maxX = pads.map { $0.position.x }.max()!
                let minY = pads.map { $0.position.y }.min()!, maxY = pads.map { $0.position.y }.max()!
                body = Size2(max(maxX - minX + 1.2, 2.4), max(maxY - minY + 1.2, 2.0))
            }
            let comp = Component(
                reference: reference,
                value: value,
                footprint: libName.isEmpty ? "KiCad" : libName,
                position: position,
                rotation: normalizeAngle(-rot),
                body: body,
                pads: pads
            )
            design.addComponent(comp)
        }

        // ---- 走线 ----
        for node in children where node.head == "segment" {
            let l = node.listValue ?? []
            guard l.count >= 1 else { continue }
            let s = node.firstChild("start")?.listValue ?? []
            let e = node.firstChild("end")?.listValue ?? []
            guard s.count >= 3, e.count >= 3, let x1 = s[1].number, let y1 = s[2].number, let x2 = e[1].number, let y2 = e[2].number else { continue }
            let w = node.firstChild("width")?.listValue?.dropFirst().first?.number ?? 0.25
            let layerName = node.firstChild("layer")?.listValue?.dropFirst().first?.stringValue ?? "F.Cu"
            let layer = mapLayer(layerName) ?? .topCopper
            let netNum = node.firstChild("net")?.listValue?.dropFirst().first?.atomValue.flatMap { Int($0) } ?? 0
            design.addTrack(
                from: Vec2(x1, y1) - offset,
                to: Vec2(x2, y2) - offset,
                layer: layer, width: w, netID: netMap[netNum]
            )
        }

        // ---- 过孔 ----
        for node in children where node.head == "via" {
            let at = node.firstChild("at")?.listValue ?? []
            guard at.count >= 3, let x = at[1].number, let y = at[2].number else { continue }
            let size = node.firstChild("size")?.listValue?.dropFirst().first?.number ?? 0.6
            let drill = node.firstChild("drill")?.listValue?.dropFirst().first?.number ?? 0.3
            let netNum = node.firstChild("net")?.listValue?.dropFirst().first?.atomValue.flatMap { Int($0) } ?? 0
            let pos = Vec2(x, y) - offset
            var via = Via(position: pos, diameter: size, drill: drill, netID: netMap[netNum])
            via.id = UUID()
            design.vias.append(via)
        }

        // ---- 铺铜区域（zone，0.5）----
        for node in children where node.head == "zone" {
            let netNum = node.firstChild("net")?.listValue?.dropFirst().first?.atomValue.flatMap { Int($0) } ?? 0
            let netName = node.firstChild("net_name")?.listValue?.dropFirst().first?.stringValue ?? ""
            let layerName = node.firstChild("layer")?.listValue?.dropFirst().first?.stringValue ?? "F.Cu"
            let layer = mapLayer(layerName) ?? .topCopper
            guard let polyNode = node.firstChild("polygon"), let ptsNode = polyNode.firstChild("pts") else { continue }
            var ring: [Vec2] = []
            for pt in ptsNode.children("xy") {
                if let l = pt.listValue, l.count >= 3, let x = l[1].number, let y = l[2].number {
                    ring.append(Vec2(x, y) - offset)
                }
            }
            guard ring.count >= 3 else { continue }
            var zoneNetID = netMap[netNum]
            if zoneNetID == nil, !netName.isEmpty {
                let n = Net(name: netName)
                design.nets.append(n)
                zoneNetID = n.id
            }
            design.pours.append(CopperPour(netID: zoneNetID, layer: layer, outline: ring, clearance: design.rules.clearance, hatchSpacing: 0, hatchWidth: 0, thermalRelief: true))
        }

        // ---- 丝印 / 机械文字（gr_text，0.5）----
        for node in children where node.head == "gr_text" {
            let l = node.listValue ?? []
            guard l.count >= 2, let textVal = l[1].stringValue, !textVal.isEmpty else { continue }
            let at = node.firstChild("at")?.listValue ?? []
            guard at.count >= 3, let x = at[1].number, let y = at[2].number else { continue }
            let layerName = node.firstChild("layer")?.listValue?.dropFirst().first?.stringValue ?? "F.SilkS"
            let silkLayer: LayerID = (mapLayer(layerName) == .bottomSilk) ? .bottomSilk : .topSilk
            let size = node.firstChild("effects")?.firstChild("font")?.firstChild("size")?.listValue?.dropFirst().first?.number ?? 1.5
            let rot = at.count >= 4 ? (at[3].number ?? 0) : 0
            design.texts.append(BoardText(text: textVal, position: Vec2(x, y) - offset, size: size, rotation: -rot, layer: silkLayer))
        }

        // ---- 层数 ----
        let copperCount = children.contains(where: { $0.head == "layers" && ($0.listValue?.count ?? 0) > 0 }) ? estimateCopperLayers(children) : 2
        design.rules.copperLayerCount = copperCount

        if design.components.isEmpty && design.tracks.isEmpty && design.vias.isEmpty && design.pours.isEmpty && design.texts.isEmpty {
            throw ImportError.noContent
        }
        return design
    }

    static func mapLayer(_ name: String) -> LayerID? {
        switch name {
        case "F.Cu": return .topCopper
        case "B.Cu": return .bottomCopper
        case "In1.Cu": return .inner1
        case "In2.Cu": return .inner2
        case "In3.Cu": return .inner3
        case "In4.Cu": return .inner4
        case "F.Silkscreen", "F.SilkS": return .topSilk
        case "B.Silkscreen", "B.SilkS": return .bottomSilk
        case "Edge.Cuts": return .boardOutline
        default: return nil
        }
    }

    static func estimateCopperLayers(_ children: [SExpr]) -> Int {
        guard let layers = children.first(where: { $0.head == "layers" })?.listValue else { return 2 }
        var maxInner = 0
        for item in layers.dropFirst() {
            guard let l = item.listValue, l.count >= 2, let name = l[0].atomValue else { continue }
            if name == "In1.Cu" { maxInner = max(maxInner, 1) }
            if name == "In2.Cu" { maxInner = max(maxInner, 2) }
            if name == "In3.Cu" { maxInner = max(maxInner, 3) }
            if name == "In4.Cu" { maxInner = max(maxInner, 4) }
        }
        switch maxInner {
        case 4...: return 6
        case 1...: return 4
        default: return 2
        }
    }
}