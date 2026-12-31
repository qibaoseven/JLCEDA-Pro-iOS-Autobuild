import XCTest
@testable import SwiftEDACore

final class Features05Tests: XCTestCase {

    // MARK: 拼板

    func testPanelize2x2WithVCutAndStampHoles() {
        var src = Design(name: "单板", board: BoardShape(width: 20, height: 10, cornerRadius: 1))
        let net = Net(name: "N1"); src.nets = [net]
        let pad = Pad(number: "1", position: Vec2(2, 2), size: Size2(1, 1), netID: net.id)
        src.components = [Component(reference: "R1", value: "10k", footprint: "R0603", position: Vec2(2, 2), rotation: 0, body: Size2(2, 1), pads: [pad])]
        src.addTrack(from: Vec2(2, 2), to: Vec2(15, 5), layer: .topCopper, width: 0.3, netID: net.id)
        src.texts = [BoardText(text: "HELLO", position: Vec2(5, 5))]

        let cfg = PanelConfig(columns: 2, rows: 2, gap: 2, vCut: true, stampHoles: true, stampHolePitch: 1.5, tabWidth: 2)
        let result = PanelEngine.panelize(src, config: cfg)
        // 面板尺寸 = 20*2+2 = 42， 10*2+2 = 22
        XCTAssertEqual(result.design.board.width, 42, accuracy: 1e-9)
        XCTAssertEqual(result.design.board.height, 22, accuracy: 1e-9)
        XCTAssertEqual(result.design.components.count, 4)
        XCTAssertEqual(result.design.tracks.count, 4)
        XCTAssertEqual(result.design.texts.count, 4)
        let refs = result.design.components.map(\.reference).sorted()
        XCTAssertEqual(refs.count, Set(refs).count, "拼板后位号应唯一")
        XCTAssertTrue(refs.contains("R1"))
        XCTAssertTrue(refs.contains("R1_22"))
        // 位于 (row=1,col=1) 的副本：偏移 (22, 12)
        let moved = result.design.components.first { $0.reference == "R1_22" }!
        XCTAssertEqual(moved.position.x, 24, accuracy: 1e-9)
        XCTAssertEqual(moved.position.y, 14, accuracy: 1e-9)
        XCTAssertEqual(moved.pads[0].position.x, 24, accuracy: 1e-9)
        // V-Cut：1 条竖线 x=21，1 条横线 y=11
        XCTAssertEqual(result.vCuts.count, 2)
        XCTAssertTrue(result.vCuts.contains { abs($0.start.x - 21) < 1e-9 && abs($0.end.x - 21) < 1e-9 })
        XCTAssertTrue(result.vCuts.contains { abs($0.start.y - 11) < 1e-9 && abs($0.end.y - 11) < 1e-9 })
        // 邮票孔：竖线长度 22，两端各留 2 → [2,20] 每 1.5 一个；横线长度 42，两端留 2 → [2,40]
        XCTAssertFalse(result.stampHoles.isEmpty)
        XCTAssertEqual(result.stampHoles.count, result.design.vias.count)
        XCTAssertTrue(result.stampHoles.allSatisfy { $0.y >= 2 - 1e-6 && ($0.x >= 21 - 1e-6 ? $0.y <= 20 + 1e-6 : true) })
    }

    // MARK: 自定义 DRC / 等长 DRC / 盲埋孔

    func testCustomDRCRulesAndSkewAndBlindVia() {
        var d = Design(name: "rules", board: BoardShape(width: 60, height: 40))
        let vcc = Net(name: "VCC3V3"), sig = Net(name: "SIG")
        d.nets = [vcc, sig]
        d.addTrack(from: Vec2(5, 5), to: Vec2(25, 5), layer: .topCopper, width: 0.2, netID: vcc.id)
        d.addTrack(from: Vec2(5, 15), to: Vec2(15, 15), layer: .topCopper, width: 0.2, netID: sig.id)
        var rules = d.rules
        rules.customRules = [DRCRule(name: "电源 ≥0.5", kind: .minTrackWidth, value: 0.5, netPattern: "VCC*")]
        d.rules = rules
        var v = DRCEngine.check(d)
        XCTAssertTrue(v.contains { $0.kind == .custom && $0.message.contains("电源 ≥0.5") }, "VCC3V3 0.2mm 应触发自定义规则")
        XCTAssertFalse(v.contains { $0.kind == .custom && $0.message.contains("SIG") }, "SIG 不在通配符范围内")

        // 差分对等长偏差 DRC
        let a = Net(name: "USB_P"), b = Net(name: "USB_N")
        d.nets += [a, b]
        d.tracks.removeAll()
        d.addTrack(from: Vec2(5, 30), to: Vec2(25, 30), layer: .topCopper, width: 0.2, netID: a.id)
        d.addTrack(from: Vec2(5, 20), to: Vec2(15, 20), layer: .topCopper, width: 0.2, netID: b.id)
        d.diffPairs = [DifferentialPair(name: "USB", netA: a.id, netB: b.id, width: 0.2, gap: 0.2, layer: .topCopper)]
        d.rules.customRules = []
        d.rules.diffPairMaxSkew = 0.5
        v = DRCEngine.check(d)
        XCTAssertTrue(v.contains { $0.kind == .diffPairSkew }, "5mm 长度偏差应触发等长 DRC")

        // 盲埋孔
        d.diffPairs = []
        d.vias = [Via(position: Vec2(30, 30), diameter: 0.6, drill: 0.3, netID: nil, spanStart: .topCopper, spanEnd: .inner2)]
        v = DRCEngine.check(d)
        XCTAssertTrue(v.contains { $0.kind == .viaSpan }, "2 层板上的内层盲孔层跨无效")
        d.rules.copperLayerCount = 4
        d.vias = [Via(position: Vec2(30, 30), diameter: 0.6, drill: 0.3, netID: nil, spanStart: .topCopper, spanEnd: .inner1)]
        v = DRCEngine.check(d)
        XCTAssertFalse(v.contains { $0.kind == .viaSpan }, "4 层板 topCopper↔inner1 盲孔合法")
        XCTAssertTrue(d.vias[0].spanLabel.contains("盲孔"))
        XCTAssertTrue(d.vias[0].spans(.topCopper))
        XCTAssertTrue(d.vias[0].spans(.inner1))
        XCTAssertFalse(d.vias[0].spans(.bottomCopper))
    }

    func testNetClassClearanceUsedInDRC() {
        var d = Design(name: "nc", board: BoardShape(width: 60, height: 40))
        let hvn = Net(name: "HV_BUS"), gnd = Net(name: "GND")
        d.nets = [hvn, gnd]
        d.rules.netClasses = [NetClass(name: "高压", patterns: ["HV*"], trackWidth: 0.8, clearance: 0.8)]
        d.addTrack(from: Vec2(5, 10), to: Vec2(40, 10), layer: .topCopper, width: 0.8, netID: hvn.id)
        d.addTrack(from: Vec2(5, 11), to: Vec2(40, 11), layer: .topCopper, width: 0.3, netID: gnd.id) // 中心距 1.0 → gap = 1.0-0.4-0.15=0.45 < 0.8
        let v = DRCEngine.check(d)
        XCTAssertTrue(v.contains { $0.kind == .clearance && $0.message.contains("≥ 0.80") }, "网络类间距 0.8 应生效")
    }

    // MARK: ERC 规则开关

    func testERCRulesGating() {
        var sch = Schematic()
        let sym = SchematicSymbol(reference: "R1", value: "", footprint: "", libraryID: "resistor0603", prefix: "R", position: Vec2(10, 10), body: Size2(6, 4), pins: [SchematicPin(number: "1", offset: Vec2(-3, 0)), SchematicPin(number: "2", offset: Vec2(3, 0))])
        sch.symbols = [sym]
        let all = SchematicEngine.runERC(sch)
        XCTAssertTrue(all.contains { $0.kind == .unconnectedPin })
        XCTAssertTrue(all.contains { $0.kind == .missingValue })
        var rules = ERCRuleSet()
        rules.checkUnconnectedPins = false
        rules.checkMissingValues = false
        let gated = SchematicEngine.runERC(sch, rules: rules)
        XCTAssertFalse(gated.contains { $0.kind == .unconnectedPin })
        XCTAssertFalse(gated.contains { $0.kind == .missingValue })
    }

    // MARK: 层次化原理图

    func testHierarchyFlattenMergesPortNets() {
        // 子图：R1.1 通过导线连到端口 VIN（网络标签 VIN）；R1.2 接 GND
        var childSch = Schematic()
        let r1 = SchematicSymbol(reference: "R1", value: "10k", footprint: "R0603", libraryID: "resistor0603", prefix: "R", position: Vec2(10, 10), body: Size2(6, 4), pins: [SchematicPin(number: "1", offset: Vec2(-3, 0)), SchematicPin(number: "2", offset: Vec2(3, 0))])
        childSch.symbols = [r1]
        let p1 = r1.pinPosition("1")!, p2 = r1.pinPosition("2")!
        childSch.wires = [SchematicWire(start: p1, end: p1 + Vec2(-5, 0)), SchematicWire(start: p2, end: p2 + Vec2(5, 0))]
        childSch.labels = [SchematicNetLabel(name: "VIN", position: p1 + Vec2(-5, 0)), SchematicNetLabel(name: "GND", position: p2 + Vec2(5, 0))]

        // 顶层：C1.1 接网络标签 VCC，并在实例端口位置放标签 VCC（覆盖端口名 VIN）；C1.2 接 GND
        var topSch = Schematic()
        let c1 = SchematicSymbol(reference: "C1", value: "1u", footprint: "C0603", libraryID: "capacitor0603", prefix: "C", position: Vec2(20, 20), body: Size2(6, 4), pins: [SchematicPin(number: "1", offset: Vec2(-3, 0)), SchematicPin(number: "2", offset: Vec2(3, 0))])
        topSch.symbols = [c1]
        let c1p1 = c1.pinPosition("1")!, c1p2 = c1.pinPosition("2")!
        topSch.wires = [SchematicWire(start: c1p1, end: c1p1 + Vec2(-4, 0)), SchematicWire(start: c1p2, end: c1p2 + Vec2(4, 0))]
        let portPos = Vec2(40, 40)
        topSch.wires.append(SchematicWire(start: Vec2(30, 40), end: portPos))
        topSch.labels = [SchematicNetLabel(name: "VCC", position: Vec2(30, 40)), SchematicNetLabel(name: "VCC", position: c1p1 + Vec2(-4, 0)), SchematicNetLabel(name: "GND", position: c1p2 + Vec2(4, 0))]

        let top = SheetDoc(name: "顶层", schematic: topSch)
        let child = SheetDoc(name: "电源", schematic: childSch, ports: [SheetPort(name: "VIN", position: p1 + Vec2(-5, 0)), SheetPort(name: "GND", position: p2 + Vec2(5, 0))])
        // 在顶层放置子图实例：端口 VIN 坐标放在带 VCC 标签的导线上，GND 放在 GND 标签坐标
        let gndPos = c1p2 + Vec2(4, 0)
        var h2 = Hierarchy(sheets: [top, child])
        HierarchyEngine.addInstance(&h2, parentID: top.id, childID: child.id, name: "电源模块", at: Vec2(40, 30), portPositions: [SheetPort(name: "VIN", position: portPos), SheetPort(name: "GND", position: gndPos)])
        let report = HierarchyEngine.flatten(h2)
        let r1p1 = report.pins.first { $0.reference == "R1" && $0.pin == "1" }
        let c1p1Flat = report.pins.first { $0.reference == "C1" && $0.pin == "1" }
        XCTAssertEqual(r1p1?.net, "VCC", "子图 R1.1 经端口 VIN 应并入父图 VCC")
        XCTAssertEqual(c1p1Flat?.net, "VCC")
        XCTAssertEqual(report.pins.first { $0.reference == "R1" && $0.pin == "2" }?.net, "GND")
        // 同名网络合并进同一个 HierNet
        XCTAssertTrue(report.nets.contains { $0.name == "VCC" && $0.pins.count >= 2 })
    }

    // MARK: 用户封装库

    func testFootprintJSONAndUserLibrary() {
        let tpl = PartTemplate(id: "user-sot23", name: "SOT-23", category: "用户封装", referencePrefix: "Q", defaultValue: "BC847", footprint: "SOT-23", body: Size2(3, 2.5), pads: [
            PadTemplate(number: "1", offset: Vec2(-1, 1), size: Size2(0.6, 1.0), shape: .rectangle),
            PadTemplate(number: "2", offset: Vec2(1, 1), size: Size2(0.6, 1.0), shape: .rectangle),
            PadTemplate(number: "3", offset: Vec2(0, -1), size: Size2(0.6, 1.0), shape: .rectangle)
        ])
        let data = FootprintJSON.encodeList([tpl])
        let decoded = FootprintJSON.decodeList(data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].pads.count, 3)
        XCTAssertEqual(decoded[0].pads[0].offset.x, -1)
        XCTAssertEqual(decoded[0].name, "SOT-23")
        FootprintLibrary.importUserJSON(data)
        XCTAssertNotNil(FootprintLibrary.template(id: "user-sot23"))
        XCTAssertGreaterThan(FootprintLibrary.allIncludingUser.count, FootprintLibrary.all.count)
        FootprintLibrary.removeUser(id: "user-sot23")
        XCTAssertNil(FootprintLibrary.template(id: "user-sot23"))
    }

    // MARK: 自动打孔换层 + 自动流程

    func testAutoViaRouter() {
        var d = Design(name: "autovia", board: BoardShape(width: 60, height: 40))
        let n1 = Net(name: "N1"), other = Net(name: "OTHER")
        d.nets = [n1, other]
        // 顶层在 y=20 有一条异网络横线挡路
        d.addTrack(from: Vec2(2, 20), to: Vec2(50, 20), layer: .topCopper, width: 0.4, netID: other.id)
        let ok = AutoViaRouter.route(design: &d, from: Vec2(10, 15), to: Vec2(10, 25), width: 0.3, netID: n1.id, startLayer: .topCopper)
        XCTAssertTrue(ok)
        XCTAssertEqual(d.vias.count, 2)
        XCTAssertEqual(d.tracks.filter { $0.layer == .bottomCopper }.count, 1)
        XCTAssertEqual(d.tracks.filter { $0.layer == .topCopper && $0.netID == n1.id }.count, 2)
        // 生成的走线不应有间距违规（其它网络）
        let clr = DRCEngine.check(d).filter { $0.kind == .clearance }
        XCTAssertTrue(clr.isEmpty, "自动打孔换层后应满足间距，实际：\(clr.map(\.message))")
    }

    func testAutoFlowEngineRoutesBoard() {
        var d = Design(name: "flow", board: BoardShape(width: 30, height: 20, cornerRadius: 0))
        let n = Net(name: "SIG")
        d.nets = [n]
        let p1 = Pad(number: "1", position: Vec2(5, 10), size: Size2(1, 1), netID: n.id)
        let p2 = Pad(number: "1", position: Vec2(25, 10), size: Size2(1, 1), netID: n.id)
        d.components = [
            Component(reference: "R1", value: "1k", footprint: "R0603", position: Vec2(5, 10), rotation: 0, body: Size2(2, 1), pads: [p1]),
            Component(reference: "R2", value: "1k", footprint: "R0603", position: Vec2(25, 10), rotation: 0, body: Size2(2, 1), pads: [p2])
        ]
        let report = AutoFlowEngine.run(&d, options: AutoFlowOptions(maxPasses: 2, maxConnections: 10))
        XCTAssertEqual(report.unroutedAfter, 0, report.summary)
        XCTAssertGreaterThan(report.autoroute.routed, 0)
        XCTAssertGreaterThan(report.presetNetClassesAdded, 0)
        XCTAssertFalse(d.tracks.isEmpty)
    }

    // MARK: 导出器

    func testSTEPExport() {
        var d = Design(name: "step-board", board: BoardShape(width: 20, height: 10))
        d.components = [Component(reference: "U1", value: "", footprint: "SOIC8", position: Vec2(10, 5), rotation: 0, body: Size2(5, 4), pads: [])]
        let step = STEPExporter.export(d)
        XCTAssertTrue(step.hasPrefix("ISO-10303-21;"))
        XCTAssertTrue(step.contains("END-ISO-10303-21;"))
        XCTAssertEqual(step.components(separatedBy: "MANIFOLD_SOLID_BREP").count - 1, 2, "板 + 1 个器件 = 2 个实体")
        XCTAssertTrue(step.contains("ADVANCED_BREP_SHAPE_REPRESENTATION"))
    }

    func testODBPPAndIPC2581() {
        var d = Design(name: "mfg", board: BoardShape(width: 20, height: 10))
        let n = Net(name: "N1"); d.nets = [n]
        d.addTrack(from: Vec2(2, 2), to: Vec2(10, 2), layer: .topCopper, width: 0.3, netID: n.id)
        d.vias = [Via(position: Vec2(5, 5), diameter: 0.7, drill: 0.35, netID: n.id)]
        d.components = [Component(reference: "R1", value: "1k", footprint: "R0603", position: Vec2(15, 5), rotation: 0, body: Size2(2, 1), pads: [Pad(number: "1", position: Vec2(15, 5), size: Size2(0.8, 0.9), netID: n.id)])]

        let files = ODBPlusPlusExporter.files(d)
        let paths = files.map(\.path)
        XCTAssertTrue(paths.contains("matrix/matrix"))
        XCTAssertTrue(paths.contains("misc/info"))
        XCTAssertTrue(paths.contains("steps/pcb/layers/F.Cu/features"))
        let f = files.first { $0.path == "steps/pcb/layers/F.Cu/features" }!.content
        XCTAssertTrue(f.contains("L 2.0 2.0 10.0 2.0"))
        XCTAssertTrue(f.contains("P 5.0 5.0"))

        let xml = IPC2581Exporter.export(d)
        XCTAssertTrue(xml.contains("<IPC-2581"))
        XCTAssertTrue(xml.contains("<LogicalNet name=\"N1\""))
        XCTAssertTrue(xml.contains("<Polyline>"))
        XCTAssertTrue(xml.contains("<BomItem"))
    }

    func testDrillTableFormats() {
        var d = Design(name: "drill", board: BoardShape(width: 20, height: 10))
        d.vias = [Via(position: Vec2(3, 3), diameter: 0.7, drill: 0.35), Via(position: Vec2(7, 3), diameter: 0.7, drill: 0.35), Via(position: Vec2(10, 3), diameter: 1.0, drill: 0.6)]
        let tools = DrillTableExporter.build(d)
        XCTAssertEqual(tools.count, 2)
        XCTAssertEqual(tools.reduce(0) { $0 + $1.count }, 3)
        let md = DrillTableExporter.render(tools, format: .markdown, columns: ["Tool", "Diameter(mm)", "Count", "X", "Y"])
        XCTAssertTrue(md.contains("| Tool | Diameter(mm) | Count | X | Y |"))
        XCTAssertTrue(md.contains("0.350"))
        let html = DrillTableExporter.render(tools, format: .html, columns: ["Tool", "Diameter(mm)", "Plated"])
        XCTAssertTrue(html.contains("<table") && html.contains("<th>Plated</th>"))
        let csv = DrillTableExporter.render(tools, format: .csv, columns: ["Tool", "Count"], delimiter: ";")
        XCTAssertTrue(csv.hasPrefix("Tool;Count\n"))
        let json = DrillTableExporter.render(tools, format: .json, columns: ["Tool", "Diameter(mm)"])
        XCTAssertTrue(json.contains("\"Diameter(mm)\""))
        XCTAssertTrue(DrillTableExporter.summaryMarkdown(tools).contains("T1"))
    }

    // MARK: 导入器

    func testGerberImportIntoEditableDesign() {
        var src = Design(name: "g", board: BoardShape(width: 20, height: 10))
        src.addTrack(from: Vec2(2, 2), to: Vec2(10, 2), layer: .topCopper, width: 0.3)
        let gbr = GerberExporter.export(src).first { $0.name.hasSuffix("F_Cu.gbr") }!.contents
        var dst = Design(name: "imported", board: BoardShape(width: 20, height: 10))
        XCTAssertNoThrow(try GerberImporter.importInto(design: &dst, gerberText: gbr, layer: .topCopper))
        XCTAssertEqual(dst.tracks.count, 1)
        XCTAssertEqual(dst.tracks[0].width, 0.3, accuracy: 0.02)
        XCTAssertEqual(dst.tracks[0].start.x, 2, accuracy: 0.001)
        XCTAssertEqual(dst.tracks[0].start.y, 2, accuracy: 0.001)
        XCTAssertEqual(dst.tracks[0].end.x, 10, accuracy: 0.001)
    }

    func testAltiumASCIIImport() {
        let ascii = """
        |RECORD=Net|NAME=GND|
        |RECORD=Component|SOURCEDESIGNATOR=U1|COMMENT=TEST|PATTERN=DIP-8|X=100|Y=200|
        |RECORD=Pad|COMPONENT=1|DESIGNATOR=1|X=100|Y=200|TOPWIDTH=60|TOPHEIGHT=60|HOLESIZE=30|SHAPE=1|LAYER=1|NET=GND|
        |RECORD=Track|LAYER=1|X1=100|Y1=200|X2=300|Y2=200|WIDTH=10|NET=GND|
        |RECORD=Via|X=200|Y=150|DIAMETER=24|HOLESIZE=12|LAYER_START=1|LAYER_END=32|NET=GND|
        """
        let d = try! AltiumImporter.parse(ascii, name: "altium")
        XCTAssertEqual(d.nets.count, 1)
        XCTAssertEqual(d.nets[0].name, "GND")
        XCTAssertEqual(d.components.count, 1)
        XCTAssertEqual(d.components[0].pads.count, 1)
        XCTAssertEqual(d.tracks.count, 1)
        XCTAssertEqual(d.tracks[0].width, 2.54, accuracy: 0.01)
        XCTAssertEqual(d.tracks[0].length, 50.8, accuracy: 0.01) // 200 单位 × 0.254
        XCTAssertEqual(d.vias.count, 1)
        XCTAssertEqual(d.vias[0].drill, 3.048, accuracy: 0.01)
        // GND 网络贯穿焊盘/走线/过孔
        let gnd = d.nets[0].id
        XCTAssertEqual(d.components[0].pads[0].netID, gnd)
        XCTAssertEqual(d.tracks[0].netID, gnd)
        XCTAssertEqual(d.vias[0].netID, gnd)
    }

    func testKiCadZoneAndTextImport() {
        let kicad = """
        (kicad_pcb (version 20221018) (generator pcbnew)
          (net 0 "")
          (net 1 "GND")
          (general (thickness 1.6))
          (layers (0 "F.Cu" signal) (31 "B.Cu" signal) (44 "Edge.Cuts" user))
          (gr_rect (start 0 0) (end 30 20) (stroke (width 0.1) (type default)) (layer "Edge.Cuts"))
          (gr_text "HELLO-PCB" (at 10 5) (layer "F.SilkS") (effects (font (size 1.5 1.5))))
          (zone (net 1) (net_name "GND") (layer "F.Cu") (polygon (pts (xy 1 1) (xy 29 1) (xy 29 19) (xy 1 19))))
          (segment (start 5 5) (end 15 5) (width 0.3) (layer "F.Cu") (net 1))
        )
        """
        let d = try! KiCADImporter.parse(kicad, name: "kicad")
        XCTAssertEqual(d.pours.count, 1, "zone 应导入为铺铜")
        XCTAssertEqual(d.pours[0].outline.count, 4)
        XCTAssertEqual(d.netName(for: d.pours[0].netID), "GND")
        XCTAssertTrue(d.pours[0].thermalRelief)
        XCTAssertEqual(d.texts.count, 1, "gr_text 应导入为丝印文字")
        XCTAssertEqual(d.texts[0].text, "HELLO-PCB")
        XCTAssertEqual(d.texts[0].layer, .topSilk)
        XCTAssertEqual(d.texts[0].size, 1.5, accuracy: 1e-9)
    }

    func testOBJMeshParse() {
        let obj = """
        # cube
        v 0 0 0
        v 1 0 0
        v 1 1 0
        v 0 1 0
        v 0 0 1
        f 1 2 3 4
        f 1/1/1 2/1/1 5/1/1
        """
        let mesh = OBJMesh.parse(obj)
        XCTAssertEqual(mesh.vertices.count, 5)
        XCTAssertEqual(mesh.triangles.count, 3)
        XCTAssertEqual(mesh.boundingBox.max.z, 1)
    }
}
