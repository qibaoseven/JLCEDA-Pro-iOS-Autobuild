import XCTest
@testable import SwiftEDACore

final class Features03Tests: XCTestCase {

    // MARK: - 模型兼容性 / 多边形板框 / 内层

    func testOldDocumentStillDecodes() throws {
        // 0.2 版本文档（无 pours/keepouts/diffPairs/schematic，BoardShape/DesignRules 无新增字段）
        let json = """
        {
          "formatVersion": 1,
          "name": "old",
          "board": { "width": 50, "height": 30, "cornerRadius": 2 },
          "rules": { "trackWidth": 0.3, "clearance": 0.2, "edgeClearance": 0.25, "viaDiameter": 0.7, "viaDrill": 0.35, "grid": 0.5, "minTrackWidth": 0.15, "minDrill": 0.2 },
          "nets": [], "components": [], "tracks": [], "vias": []
        }
        """
        let design = try DesignCodec.decode(Data(json.utf8))
        XCTAssertEqual(design.board.width, 50)
        XCTAssertNil(design.board.outline)
        XCTAssertEqual(design.rules.copperLayerCount, 2)
        XCTAssertTrue(design.rules.pushShoveEnabled)
        XCTAssertEqual(design.pours.count, 0)
        XCTAssertNil(design.schematic)
    }

    func testPolygonBoardShape() throws {
        // L 形板：左下角切掉一块
        let outline = [Vec2(0, 0), Vec2(20, 0), Vec2(20, 10), Vec2(10, 10), Vec2(10, 20), Vec2(0, 20)]
        let board = BoardShape(width: 20, height: 20, cornerRadius: 0, outline: outline)
        XCTAssertTrue(board.isCustomOutline)
        XCTAssertTrue(board.contains(Vec2(5, 15)))
        XCTAssertTrue(board.contains(Vec2(15, 5)))
        XCTAssertFalse(board.contains(Vec2(15, 15)))
        XCTAssertFalse(board.contains(Vec2(9, 11), margin: 2.5))
        XCTAssertTrue(board.contains(Vec2(12, 8), margin: 1.0))
        XCTAssertEqual(board.area, 300, accuracy: 1e-6)
        XCTAssertEqual(board.box, Box(minX: 0, minY: 0, maxX: 20, maxY: 20))

        // DRC：缺口区域的走线应报告距板边过近
        var design = Design(name: "L", board: board, rules: DesignRules())
        design.addTrack(from: Vec2(14, 16), to: Vec2(18, 16), layer: .topCopper, width: 0.3)
        let violations = DRCEngine.check(design)
        XCTAssertTrue(violations.contains { $0.kind == .boardEdge })

        // 编码往返
        let data = try DesignCodec.encode(design)
        let decoded = try DesignCodec.decode(data)
        XCTAssertEqual(decoded.board.outline?.count, 6)

        // Gerber 轮廓应包含多边形所有顶点
        let files = GerberExporter.export(design)
        let edge = files.first { $0.name.contains("Edge_Cuts") }?.contents ?? ""
        XCTAssertTrue(edge.contains("X20000000Y10000000"))
        XCTAssertTrue(edge.contains("X10000000Y0"))
    }

    func testInnerLayersExport() throws {
        var design = SampleDesigns.blank(name: "four", width: 40, height: 30)
        design.rules.copperLayerCount = 4
        XCTAssertEqual(design.rules.activeCopperLayers, [.topCopper, .inner1, .inner2, .bottomCopper])
        let net = Net(name: "SIG")
        design.nets.append(net)
        design.addTrack(from: Vec2(5, 5), to: Vec2(30, 5), layer: .inner1, width: 0.25, netID: net.id)
        let files = GerberExporter.export(design)
        let names = files.map { $0.name }
        XCTAssertTrue(names.contains("four-In1_Cu.gbr"))
        XCTAssertTrue(names.contains("four-In2_Cu.gbr"))
        let inner = files.first { $0.name == "four-In1_Cu.gbr" }?.contents ?? ""
        XCTAssertTrue(inner.contains("Copper,L2,Inr"))
        XCTAssertTrue(inner.contains("D10*"))
        let bottom = files.first { $0.name == "four-B_Cu.gbr" }?.contents ?? ""
        XCTAssertTrue(bottom.contains("Copper,L4,Bot"))
        // 内层不应有顶到底的镜像（x=5mm → 5000000，而非 35000000）
        XCTAssertTrue(inner.contains("X5000000Y25000000D02*"))
        // 过孔在每层都出现
        var withVia = design
        withVia.addVia(at: Vec2(20, 15), diameter: 0.7, drill: 0.35, netID: net.id)
        let files2 = GerberExporter.export(withVia)
        for name in ["four-F_Cu.gbr", "four-In1_Cu.gbr", "four-In2_Cu.gbr", "four-B_Cu.gbr"] {
            let g = files2.first { $0.name == name }?.contents ?? ""
            XCTAssertTrue(g.contains("D03*"), "\(name) 缺少过孔 flash")
        }
    }

    // MARK: - 铺铜 / 禁止区 / 泪滴

    func testCopperPourStrokes() {
        var design = SampleDesigns.blank(name: "pour", width: 30, height: 20)
        let gnd = Net(name: "GND")
        let sig = Net(name: "SIG")
        design.nets.append(contentsOf: [gnd, sig])
        // 一个其它网络的过孔挡在中间
        design.addVia(at: Vec2(15, 10), diameter: 1.0, drill: 0.5, netID: sig.id)
        let pour = CopperPour(netID: gnd.id, layer: .topCopper, outline: [Vec2(2, 2), Vec2(28, 2), Vec2(28, 18), Vec2(2, 18)], clearance: 0.3, hatchSpacing: 0, hatchWidth: 0.4)
        design.pours.append(pour)
        let strokes = CopperPourEngine.fillStrokes(design: design, pour: pour)
        XCTAssertGreaterThan(strokes.count, 20)
        // 过孔中心处应被挖空：不存在覆盖 (15,10) 的填充线
        for s in strokes {
            let y = s.start.y
            if abs(y - 10) < 0.6 {
                let containsCenter = min(s.start.x, s.end.x) < 15 && max(s.start.x, s.end.x) > 15
                XCTAssertFalse(containsCenter, "铺铜线不应穿过其它网络的过孔")
            }
            XCTAssertTrue(s.start.y >= 2 && s.start.y <= 18)
            XCTAssertTrue(s.start.x >= 2 && s.end.x <= 28)
        }
        // 导出 Gerber 包含填充线
        let files = GerberExporter.export(design)
        let top = files.first { $0.name.contains("F_Cu") }?.contents ?? ""
        XCTAssertTrue(top.contains("D02*"))
        // 禁止区（noPours）覆盖全部时不应生成填充线
        design.keepouts.append(KeepoutZone(name: "KO", outline: [Vec2(0, 0), Vec2(30, 0), Vec2(30, 20), Vec2(0, 20)], noPours: true))
        let strokesBlocked = CopperPourEngine.fillStrokes(design: design, pour: pour)
        XCTAssertTrue(strokesBlocked.isEmpty)
    }

    func testKeepoutDRC() {
        var design = SampleDesigns.blank(name: "ko", width: 40, height: 30)
        let net = Net(name: "N")
        design.nets.append(net)
        design.addTrack(from: Vec2(5, 15), to: Vec2(35, 15), layer: .topCopper, width: 0.3, netID: net.id)
        XCTAssertTrue(DRCEngine.check(design).isEmpty)
        design.keepouts.append(KeepoutZone(name: "天线净空", outline: [Vec2(15, 10), Vec2(25, 10), Vec2(25, 20), Vec2(15, 20)], layers: [.topCopper], noTracks: true, noVias: true, noPours: true))
        let violations = DRCEngine.check(design)
        XCTAssertTrue(violations.contains { $0.kind == .keepout })
        design.addVia(at: Vec2(20, 15), diameter: 0.7, drill: 0.35, netID: net.id)
        let v2 = DRCEngine.check(design)
        XCTAssertGreaterThanOrEqual(v2.filter { $0.kind == .keepout }.count, 2)
    }

    func testTeardrops() {
        var design = SampleDesigns.blank(name: "td", width: 30, height: 20)
        let tpl = FootprintLibrary.resistor0603
        let padNet = Net(name: "A")
        design.nets.append(padNet)
        let cid = design.place(template: tpl, at: Vec2(8, 10), rotation: 0, autoNets: false)
        let ci = design.componentIndex(withID: cid)!
        for i in design.components[ci].pads.indices { design.components[ci].pads[i].netID = padNet.id }
        let pad = design.components[ci].pads[0]
        let w = pad.size.width
        design.addTrack(from: pad.position + Vec2(0, w * 0.5), to: Vec2(25, pad.position.y + w * 0.5), layer: .topCopper, width: 0.25, netID: padNet.id)

        let tears = TeardropEngine.generate(design)
        XCTAssertFalse(tears.isEmpty)
        XCTAssertEqual(tears.first?.points.count, 3)
        design.rules.teardropsEnabled = true
        let files = GerberExporter.export(design)
        let top = files.first { $0.name.contains("F_Cu") }?.contents ?? ""
        XCTAssertTrue(top.contains("G36*"))
        XCTAssertTrue(top.contains("G37*"))
        // 解析器应能读回泪滴区域
        let prims = GerberParser.parse(top)
        XCTAssertTrue(prims.contains { if case .region = $0 { return true } else { return false } })
    }

    // MARK: - 差分对 / 等长

    func testDifferentialPairRouteAndMeander() {
        let path = [Vec2(0, 0), Vec2(10, 0), Vec2(15, 5), Vec2(25, 5)]
        let pair = DifferentialPairEngine.routePair(path: path, width: 0.2, gap: 0.2)
        XCTAssertEqual(pair.netA.count, path.count)
        XCTAssertEqual(pair.netB.count, path.count)
        // 水平段：中心 y=0，间距 0.2 + 线宽 0.2 → 两条线中心分别偏移 ±0.2
        XCTAssertEqual(pair.netA[0].y, 0.2, accuracy: 1e-6)
        XCTAssertEqual(pair.netB[0].y, -0.2, accuracy: 1e-6)
        // 对称
        XCTAssertEqual(pair.netA[0].y, -pair.netB[0].y, accuracy: 1e-6)

        let straight = [Vec2(0, 0), Vec2(20, 0)]
        let meandered = DifferentialPairEngine.meander(path: straight, extra: 3.0, amplitude: 1.0, pitch: 1.0)
        XCTAssertGreaterThan(meandered.count, straight.count)
        let len0 = RouteEngine.length(of: straight)
        let len1 = RouteEngine.length(of: meandered)
        XCTAssertGreaterThan(len1, len0 + 2.0)
        XCTAssertLessThan(len1 - len0, 4.5)
        // 首尾不变
        XCTAssertEqual(meandered.first, straight.first)
        XCTAssertEqual(meandered.last, straight.last)

        // Design 中端到端布线
        var design = SampleDesigns.blank(name: "diff", width: 50, height: 30)
        let a = Net(name: "USB_D+"), b = Net(name: "USB_D-")
        design.nets.append(contentsOf: [a, b])
        let dp = DifferentialPair(name: "USB", netA: a.id, netB: b.id, width: 0.2, gap: 0.2, layer: .topCopper)
        design.diffPairs.append(dp)
        let ra = design.addTrackPath(pair.netA, layer: .topCopper, width: 0.2, netID: a.id)
        let rb = design.addTrackPath(pair.netB, layer: .topCopper, width: 0.2, netID: b.id)
        XCTAssertFalse(ra.isEmpty); XCTAssertFalse(rb.isEmpty)
    }

    // MARK: - 多选 / 复制 / 阵列 / 对齐 / 分布

    func testMultiEditOperations() {
        var design = SampleDesigns.blank(name: "multi", width: 100, height: 60)
        let a = design.place(template: FootprintLibrary.resistor0603, at: Vec2(10, 10), autoNets: false)
        let b = design.place(template: FootprintLibrary.resistor0603, at: Vec2(25, 22), autoNets: false)
        let c = design.place(template: FootprintLibrary.resistor0603, at: Vec2(60, 40), autoNets: false)
        XCTAssertEqual(design.components.count, 3)

        // 复制粘贴
        let clip = ComponentClipboard(components: design.copyComponents([a]))
        XCTAssertEqual(clip.components.count, 1)
        let pasted = design.pasteComponents(clip.components, offset: Vec2(0, 15))
        XCTAssertEqual(pasted.count, 1)
        XCTAssertEqual(design.components.count, 4)
        let newComp = design.component(withID: pasted[0])!
        XCTAssertNotEqual(newComp.reference, design.component(withID: a)!.reference)
        XCTAssertEqual(newComp.position, Vec2(10, 25))
        XCTAssertEqual(newComp.pads[0].position, design.component(withID: a)!.pads[0].position + Vec2(0, 15))
        XCTAssertNotEqual(newComp.pads[0].id, design.component(withID: a)!.pads[0].id)

        // 阵列 2x3
        let before = design.components.count
        let arr = design.arrayComponents([b], columns: 3, rows: 2, dx: 5, dy: 6)
        XCTAssertEqual(arr.count, 5)
        XCTAssertEqual(design.components.count, before + 5)

        // 对齐
        var d2 = SampleDesigns.blank(name: "align", width: 100, height: 60)
        let x1 = d2.place(template: FootprintLibrary.resistor0603, at: Vec2(10, 10), autoNets: false)
        let x2 = d2.place(template: FootprintLibrary.resistor0603, at: Vec2(30, 20), autoNets: false)
        let x3 = d2.place(template: FootprintLibrary.resistor0603, at: Vec2(70, 35), autoNets: false)
        d2.alignComponents([x1, x2, x3], mode: .top)
        XCTAssertEqual(Set(d2.components.map { $0.position.y }), [10])
        d2.alignComponents([x1, x2, x3], mode: .right)
        XCTAssertEqual(Set(d2.components.map { $0.position.x }), [70])

        // 分布
        var d3 = SampleDesigns.blank(name: "dist", width: 100, height: 60)
        let y1 = d3.place(template: FootprintLibrary.resistor0603, at: Vec2(0, 0), autoNets: false)
        let y2 = d3.place(template: FootprintLibrary.resistor0603, at: Vec2(10, 0), autoNets: false)
        let y3 = d3.place(template: FootprintLibrary.resistor0603, at: Vec2(80, 0), autoNets: false)
        d3.distributeComponents([y1, y2, y3], axis: .horizontal)
        let xs = d3.components.map { $0.position.x }.sorted()
        XCTAssertEqual(xs[0], 0, accuracy: 1e-6)
        XCTAssertEqual(xs[1], 40, accuracy: 1e-6)
        XCTAssertEqual(xs[2], 80, accuracy: 1e-6)
        // 翻转
        d3.flipComponents([y1, y2, y3], horizontal: true)
        let xs2 = d3.components.map { $0.position.x }.sorted()
        XCTAssertEqual(xs2[0], 0, accuracy: 1e-6)
        XCTAssertEqual(xs2[1], 40, accuracy: 1e-6)
        XCTAssertEqual(xs2[2], 80, accuracy: 1e-6)
    }

    // MARK: - 推挤

    func testPushShove() {
        var design = SampleDesigns.blank(name: "shove", width: 60, height: 40)
        let n1 = Net(name: "A"), n2 = Net(name: "B")
        design.nets.append(contentsOf: [n1, n2])
        // 已有走线 B：y = 10
        let bTrack = design.addTrack(from: Vec2(10, 10), to: Vec2(50, 10), layer: .topCopper, width: 0.3, netID: n2.id)!
        // 新走线 A 在 y = 10.35 → 间隙 0.35 - 0.3 = 0.05 < 0.2
        let aTrack = design.addTrack(from: Vec2(10, 10.35), to: Vec2(50, 10.35), layer: .topCopper, width: 0.3, netID: n1.id)!
        XCTAssertFalse(DRCEngine.check(design).isEmpty)
        let moved = PushShoveEngine.shove(design: &design, movedTrackIDs: [aTrack])
        XCTAssertGreaterThan(moved, 0)
        let shifted = design.track(withID: bTrack)!
        // B 被推离 A（y 更小）
        XCTAssertLessThan(shifted.start.y, 10)
        let res = Geometry.segmentSegmentDistance(design.track(withID: aTrack)!.start, design.track(withID: aTrack)!.end, shifted.start, shifted.end)
        XCTAssertGreaterThanOrEqual(res.distance - 0.3, 0.2 - 1e-6)
    }

    // MARK: - Gerber 解析

    func testGerberParserRoundTrip() {
        let design = SampleDesigns.blinky555()
        let files = GerberExporter.export(design)
        let top = files.first { $0.name.contains("F_Cu") }?.contents ?? ""
        let primitives = GerberParser.parse(top)
        XCTAssertGreaterThan(primitives.count, 30)
        var lines = 0, flashes = 0
        for p in primitives {
            switch p {
            case .line: lines += 1
            case .flash: flashes += 1
            case .region: break
            }
        }
        XCTAssertGreaterThan(lines, 0)
        XCTAssertGreaterThan(flashes, 0)
        // 坐标应为 mm 量级（0..60）
        let b = GerberParser.bounds(of: primitives)
        XCTAssertGreaterThan(b.width, 10)
        XCTAssertLessThan(b.width, 100)
        // 板框
        let edge = files.first { $0.name.contains("Edge_Cuts") }?.contents ?? ""
        let edgePrims = GerberParser.parse(edge)
        XCTAssertGreaterThanOrEqual(edgePrims.count, 4)
        let eb = GerberParser.bounds(of: edgePrims)
        XCTAssertEqual(eb.width, 60, accuracy: 0.5)
        XCTAssertEqual(eb.height, 42, accuracy: 0.5)
        // 翻转后 y 范围不变
        let flipped = GerberParser.flipped(edgePrims, topY: 42)
        let fb = GerberParser.bounds(of: flipped)
        XCTAssertEqual(fb.height, 42, accuracy: 0.5)
    }

    // MARK: - 原理图 / ERC / 同步

    func testSchematicNetlistERCAndSync() {
        var schematic = Schematic()
        let layout = SymbolLibrary.pins(forPadNumbers: ["1", "2"])
        var r1 = SchematicSymbol(reference: "R1", value: "10k", footprint: "R0603", libraryID: "resistor0603", prefix: "R", position: Vec2(10, 10), body: layout.body, pins: layout.pins)
        let r2 = SchematicSymbol(reference: "R2", value: "1k", footprint: "R0603", libraryID: "resistor0603", prefix: "R", position: Vec2(40, 10), body: layout.body, pins: layout.pins)
        // R1.1 与 R2.1 之间连线 + VCC 标签
        let p1 = r1.pinPosition("1")!
        let p2 = r2.pinPosition("1")!
        schematic.symbols = [r1, r2]
        schematic.wires = [SchematicWire(start: p1, end: p2)]
        schematic.labels = [SchematicNetLabel(name: "VCC", position: p1)]

        let nets = SchematicEngine.netlist(schematic)
        let vcc = nets.first(where: { $0.label == "VCC" })
        XCTAssertNotNil(vcc)
        XCTAssertEqual(Set(vcc?.pins.map { "\($0.reference).\($0.pinNumber)" } ?? []), ["R1.1", "R2.1"])
        XCTAssertEqual(nets.count, 3) // VCC 网络 + R1.2 单脚 + R2.2 单脚

        // ERC：R1.2 / R2.2 未连接
        let issues = SchematicEngine.runERC(schematic)
        XCTAssertTrue(issues.contains { $0.kind == .unconnectedPin && $0.message.contains("R1.2") })
        XCTAssertTrue(issues.contains { $0.kind == .unconnectedPin && $0.message.contains("R2.2") })
        XCTAssertFalse(issues.contains { $0.kind == .unconnectedPin && $0.message.contains("R1.1") })
        // 缺少值
        r1.value = ""
        schematic.symbols[0] = r1
        XCTAssertTrue(SchematicEngine.runERC(schematic).contains { $0.kind == .missingValue })

        // 位号重复
        var dup = schematic
        dup.symbols.append(r1)
        XCTAssertTrue(SchematicEngine.runERC(dup).contains { $0.kind == .duplicateReference })

        // 同步到空 PCB
        var design = SampleDesigns.blank(name: "sync", width: 80, height: 50)
        let report = SchematicEngine.sync(schematic: schematic, into: &design)
        XCTAssertEqual(report.addedComponents.count, 2)
        XCTAssertNotNil(design.component(reference: "R1"))
        XCTAssertNotNil(design.component(reference: "R2"))
        let r1c = design.component(reference: "R1")!
        let r2c = design.component(reference: "R2")!
        XCTAssertNotNil(r1c.pad(number: "1")?.netID)
        XCTAssertEqual(r1c.pad(number: "1")?.netID, r2c.pad(number: "1")?.netID)
        XCTAssertEqual(design.net(withID: r1c.pad(number: "1")?.netID)?.name, "VCC")
        XCTAssertNil(r1c.pad(number: "2")?.netID)

        // 从 PCB 自动生成原理图
        let generated = SchematicEngine.generated(from: SampleDesigns.blinky555())
        XCTAssertEqual(generated.symbols.count, SampleDesigns.blinky555().components.count)
        XCTAssertTrue(generated.symbols.contains { $0.reference == "U1" && $0.pins.count == 8 })
    }

    // MARK: - 自动布线

    func testAutorouterRoutesTwoPads() {
        var design = SampleDesigns.blank(name: "auto", width: 40, height: 24)
        let net = Net(name: "N1")
        design.nets.append(net)
        // 两个 DIP-8 之间的连接（引脚多、有障碍）
        let u1 = design.place(template: FootprintLibrary.dip8, at: Vec2(10, 12), rotation: 0, autoNets: false)
        let u2 = design.place(template: FootprintLibrary.dip8, at: Vec2(30, 12), rotation: 180, autoNets: false)
        let c1 = design.component(withID: u1)!, c2 = design.component(withID: u2)!
        let p1 = c1.pad(number: "8")!
        let p2 = c2.pad(number: "1")!
        for ci in design.components.indices {
            for pi in design.components[ci].pads.indices {
                if design.components[ci].pads[pi].id == p1.id || design.components[ci].pads[pi].id == p2.id {
                    design.components[ci].pads[pi].netID = net.id
                }
            }
        }
        let report = Autorouter.route(&design)
        XCTAssertEqual(report.connections, 1)
        XCTAssertEqual(report.routed, 1, "A* 应能布通两个 DIP-8 之间的连接：\(report.summary)")
        XCTAssertGreaterThan(report.tracksAdded, 0)
        XCTAssertEqual(design.airwires().filter { $0.netID == net.id }.count, 0)
        // 路由结果不应有新引入的间距违例（焊盘-走线之间）
        let dv = DRCEngine.check(design).filter { $0.kind == .clearance && $0.message.contains("走线") }
        XCTAssertTrue(dv.isEmpty, "自动布线产生了间距违例：\(dv.map { $0.message })")
    }

    // MARK: - DSN / SES

    func testDSNExportAndSESImport() {
        let design = SampleDesigns.blinky555()
        let dsn = DSNExporter.export(design)
        XCTAssertTrue(dsn.contains("(pcb \"NE555 闪烁灯\""))
        XCTAssertTrue(dsn.contains("(resolution mm 10000)"))
        XCTAssertTrue(dsn.contains("(layer F.Cu"))
        XCTAssertTrue(dsn.contains("(layer B.Cu"))
        XCTAssertTrue(dsn.contains("(net \"VCC\""))
        XCTAssertTrue(dsn.contains("(wire (path F.Cu"))
        // 括号平衡
        let open = dsn.filter { $0 == "(" }.count
        let close = dsn.filter { $0 == ")" }.count
        XCTAssertEqual(open, close)

        // 模拟 FreeRouting 输出的 SES
        let ses = """
        (session "test.ses"
          (base_design "test.dsn")
          (routes
            (resolution mm 10000)
            (network_out
              (net "CTRL"
                (wire
                  (path F.Cu 300  385000  200000  420000  200000  450000  230000)
                )
                (via "Via_0.700_0.350" 450000 230000)
              )
            )
          )
        )
        """
        var target = SampleDesigns.blinky555()
        let before = target.tracks.count
        let res = SESImporter.importSession(ses, into: &target)
        XCTAssertEqual(res.tracksAdded, 2)
        XCTAssertEqual(res.viasAdded, 1)
        XCTAssertEqual(target.tracks.count, before + 2)
        let ctrl = target.net(withName: "CTRL")!
        let newTracks = target.tracks.suffix(2)
        XCTAssertTrue(newTracks.allSatisfy { $0.netID == ctrl.id && $0.layer == .topCopper })
        XCTAssertEqual(newTracks.first!.start.x, 38.5, accuracy: 1e-6)
        // y 翻转：DSN y=20mm → 板高 42 - 20 = 22mm
        XCTAssertEqual(newTracks.first!.start.y, 22.0, accuracy: 1e-6)
        XCTAssertEqual(newTracks.last!.end.x, 45.0, accuracy: 1e-6)
        XCTAssertEqual(target.vias.last!.position, Vec2(45, 19))
        XCTAssertEqual(target.vias.last!.netID, ctrl.id)
    }

    // MARK: - KiCad 导入

    func testKiCadImport() throws {
        let kicad = """
        (kicad_pcb (version 20221018) (generator pcbnew)
          (layers
            (0 "F.Cu" signal)
            (31 "B.Cu" signal)
            (44 "Edge.Cuts" user)
          )
          (net 0 "")
          (net 1 "GND")
          (net 2 "SIG")
          (footprint "Resistor_SMD:R_0603_1608Metric" (layer "F.Cu")
            (at 20 15)
            (property "Reference" "R7")
            (property "Value" "4k7")
            (pad "1" smd roundrect (at -0.8 0) (size 0.8 0.95) (drill 0) (layers "F.Cu") (net 2 "SIG"))
            (pad "2" smd roundrect (at 0.8 0) (size 0.8 0.95) (layers "F.Cu") (net 1 "GND"))
          )
          (gr_line (start 10 5) (end 50 5) (layer "Edge.Cuts") (width 0.1))
          (gr_line (start 50 5) (end 50 35) (layer "Edge.Cuts") (width 0.1))
          (gr_line (start 50 35) (end 10 35) (layer "Edge.Cuts") (width 0.1))
          (gr_line (start 10 35) (end 10 5) (layer "Edge.Cuts") (width 0.1))
          (segment (start 20 15) (end 30 15) (width 0.25) (layer "F.Cu") (net 2))
          (via (at 30 15) (size 0.7) (drill 0.3) (layers "F.Cu" "B.Cu") (net 2))
        )
        """
        let design = try KiCADImporter.parse(kicad, name: "kicad-test")
        XCTAssertEqual(design.components.count, 1)
        let r = design.components[0]
        XCTAssertEqual(r.reference, "R7")
        XCTAssertEqual(r.value, "4k7")
        XCTAssertEqual(r.pads.count, 2)
        XCTAssertEqual(r.position, Vec2(10, 10))
        XCTAssertEqual(r.pads[0].position, Vec2(9.2, 10))
        XCTAssertEqual(r.pads[0].shape, .roundRect)
        XCTAssertEqual(design.net(withID: r.pads[0].netID)?.name, "SIG")
        XCTAssertEqual(design.net(withID: r.pads[1].netID)?.name, "GND")
        XCTAssertEqual(design.tracks.count, 1)
        XCTAssertEqual(design.tracks[0].layer, .topCopper)
        XCTAssertEqual(design.tracks[0].start, Vec2(10, 10))
        XCTAssertEqual(design.tracks[0].end, Vec2(20, 10))
        XCTAssertEqual(design.vias.count, 1)
        XCTAssertEqual(design.vias[0].position, Vec2(20, 10))
        XCTAssertEqual(design.board.width, 40, accuracy: 1e-6)
        XCTAssertEqual(design.board.height, 30, accuracy: 1e-6)
        XCTAssertFalse(design.board.isCustomOutline == false) // 应识别为多边形板框
        // 偏移后所有元素都在板内
        XCTAssertTrue(design.board.contains(r.position))
    }
}