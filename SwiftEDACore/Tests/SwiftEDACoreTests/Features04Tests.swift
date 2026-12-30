import XCTest
@testable import SwiftEDACore

final class Features04Tests: XCTestCase {

    func testImpedanceRoundTrip() {
        // 微带：给定 50Ω 求线宽，再代回公式应回到 50Ω
        let w = ImpedanceEngine.width(forTarget: 50, height: 1.53, er: 4.3)
        let z = ImpedanceEngine.microstrip(width: w, height: 1.53, er: 4.3)
        XCTAssertEqual(z, 50, accuracy: 0.5, "外层微带 50Ω 线宽 \(w) mm 反算 \(z)Ω")
        let wInner = ImpedanceEngine.width(forTarget: 50, height: 0.2, er: 4.3, isStripline: true)
        let zi = ImpedanceEngine.stripline(width: wInner, height: 0.2, er: 4.3)
        XCTAssertEqual(zi, 50, accuracy: 1.0, "内层带状线 50Ω 线宽 \(wInner) mm 反算 \(zi)Ω")
        XCTAssertGreaterThan(w, 0.5)
        // 线越宽阻抗越低
        XCTAssertLessThan(ImpedanceEngine.microstrip(width: 0.5, height: 1.53, er: 4.3), ImpedanceEngine.microstrip(width: 0.2, height: 1.53, er: 4.3))
    }

    func testDefaultStackupThickness() {
        let two = Stackup.defaultStackup(copperLayers: 2)
        XCTAssertEqual(two.layers.count, 2)
        XCTAssertEqual(two.totalThickness, 1.6, accuracy: 0.01)
        let four = Stackup.defaultStackup(copperLayers: 4)
        XCTAssertEqual(four.layers.count, 4)
        XCTAssertEqual(four.totalThickness, 1.6, accuracy: 0.01)
        let six = Stackup.defaultStackup(copperLayers: 6)
        XCTAssertEqual(six.layers.count, 6)
        XCTAssertEqual(six.totalThickness, 1.6, accuracy: 0.01)
    }

    func testNetClassMatchingAndRules() {
        var rules = DesignRules()
        rules.netClasses = NetClass.presets()
        XCTAssertEqual(rules.netClass(for: "VCC3V3_SYS")?.name, "电源")
        XCTAssertEqual(rules.netClass(for: "USB_D_P")?.name, "差分")
        XCTAssertEqual(rules.netClass(for: "SYS_CLK_24M")?.name, "时钟")
        XCTAssertNil(rules.netClass(for: "RANDOM"))
        XCTAssertEqual(rules.trackWidth(for: "VCC5V0"), 0.5)
        XCTAssertEqual(rules.trackWidth(for: "RANDOM"), rules.trackWidth)
        XCTAssertEqual(rules.clearance(for: "USB_D_N"), 0.2) // max(默认 0.2, 类 0.15)
        // 编解码往返（含旧存档缺字段的兼容）
        let data = try! JSONEncoder().encode(rules)
        let back = try! JSONDecoder().decode(DesignRules.self, from: data)
        XCTAssertEqual(back.netClasses.count, 3)
        XCTAssertEqual(back.clearance(for: "USB_D_N"), 0.2)
    }

    func testDFMChecks() {
        var d = Design(name: "dfm")
        d.board = BoardShape(width: 20, height: 10)
        let net = Net(name: "N")
        d.nets = [net]
        // 焊环不足的过孔
        d.vias = [
            Via(position: Vec2(2, 2), diameter: 0.4, drill: 0.3, netID: net.id),      // ring 0.05 < 0.08
            Via(position: Vec2(2.1, 2), diameter: 0.7, drill: 0.35, netID: net.id)    // 孔距过近
        ]
        let pad = Pad(number: "1", position: Vec2(19.95, 5), size: Size2(1, 1), shape: .circle, isThroughHole: true, drill: 0.5, netID: net.id)
        d.components = [Component(reference: "U1", value: "", footprint: "T", position: Vec2(19.95, 5), rotation: 0, body: Size2(1, 1), pads: [pad])]
        let v = DFMEngine.check(d)
        XCTAssertTrue(v.contains { $0.kind == .annularRing })
        XCTAssertTrue(v.contains { $0.kind == .holeToHole })
        XCTAssertTrue(v.contains { $0.kind == .holeToEdge || $0.kind == .componentOutsideBoard })
    }

    func testPourCutoutThermalAndIsland() {
        var d = Design(name: "pour")
        d.board = BoardShape(width: 20, height: 20)
        let net = Net(name: "GND")
        d.nets = [net]
        // 同网络通孔焊盘在 (5,5)，直径 1mm，孔 0.5mm
        let pad = Pad(number: "1", position: Vec2(5, 5), size: Size2(1, 1), shape: .circle, isThroughHole: true, drill: 0.5, netID: net.id)
        d.components = [Component(reference: "J1", value: "", footprint: "T", position: Vec2(5, 5), rotation: 0, body: Size2(1, 1), pads: [pad])]
        let pour = CopperPour(
            netID: net.id, layer: .topCopper, outline: [Vec2(0, 0), Vec2(20, 0), Vec2(20, 20), Vec2(0, 20)],
            clearance: 0.3, hatchSpacing: 0.5, hatchWidth: 0.3, priority: 0,
            cutouts: [[Vec2(10, 8), Vec2(15, 8), Vec2(15, 12), Vec2(10, 12)]],
            thermalRelief: true, islandRemoval: true
        )
        d.pours = [pour]
        let strokes = CopperPourEngine.fillStrokes(design: d, pour: pour)
        XCTAssertFalse(strokes.isEmpty, "铺铜应生成填充线")
        // 挖空区中部不应有填充线（y 在 8~12、x 在 10~15 内）
        let inCutout = strokes.filter { ($0.start.y > 8.4 && $0.start.y < 11.6) && ($0.end.x > 10.2 && $0.start.x < 14.8) }
        XCTAssertTrue(inCutout.isEmpty, "挖空多边形内不应有填充线")
        // 热焊盘：十字辐条存在（从焊盘边缘到 gap 半径的水平/垂直线）
        let spokes = strokes.filter { abs($0.start.y - 5) < 1e-9 && abs($0.end.y - 5) < 1e-9 && $0.width > 0.3 }
        XCTAssertFalse(spokes.isEmpty, "热焊盘应有水平辐条")
    }

    func testPourIslandRemovalDropsDisconnectedFill() {
        var d = Design(name: "island")
        d.board = BoardShape(width: 20, height: 20)
        let net = Net(name: "GND")
        d.nets = [net]
        let pad = Pad(number: "1", position: Vec2(2, 2), size: Size2(1, 1), shape: .circle, isThroughHole: true, drill: 0.5, netID: net.id)
        d.components = [Component(reference: "J1", value: "", footprint: "T", position: Vec2(2, 2), rotation: 0, body: Size2(1, 1), pads: [pad])]
        // 两块不相连的铺铜：左边接焊盘，右边孤岛
        let pourA = CopperPour(netID: net.id, layer: .topCopper, outline: [Vec2(0, 0), Vec2(5, 0), Vec2(5, 20), Vec2(0, 20)], clearance: 0.3, hatchSpacing: 0.5, hatchWidth: 0.3, thermalRelief: true, islandRemoval: true)
        let pourB = CopperPour(netID: net.id, layer: .topCopper, outline: [Vec2(12, 0), Vec2(19, 0), Vec2(19, 20), Vec2(12, 20)], clearance: 0.3, hatchSpacing: 0.5, hatchWidth: 0.3, islandRemoval: true)
        let sb = CopperPourEngine.fillStrokes(design: d, pour: pourB)
        XCTAssertTrue(sb.isEmpty, "没有同网络锚点的铺铜块应被当作孤岛移除")
        let sa = CopperPourEngine.fillStrokes(design: d, pour: pourA)
        XCTAssertFalse(sa.isEmpty, "连着同网络焊盘的铺铜块应保留")
    }

    func testSchematicGeneratedWiresFromNets() {
        var d = Design(name: "sch")
        d.board = BoardShape(width: 30, height: 20)
        let net = Net(name: "SIG_A")
        d.nets = [net]
        let p1 = Pad(number: "1", position: Vec2(2, 5), size: Size2(1, 1), netID: net.id)
        let p2 = Pad(number: "1", position: Vec2(20, 5), size: Size2(1, 1), netID: net.id)
        d.components = [
            Component(reference: "R1", value: "10k", footprint: "R0603", position: Vec2(2, 5), rotation: 0, body: Size2(1, 1), pads: [p1]),
            Component(reference: "R2", value: "10k", footprint: "R0603", position: Vec2(20, 5), rotation: 0, body: Size2(1, 1), pads: [p2])
        ]
        let sch = SchematicEngine.generated(from: d)
        XCTAssertEqual(sch.symbols.count, 2)
        XCTAssertFalse(sch.wires.isEmpty, "同一网络的两个引脚应自动生成一条连接导线")
        XCTAssertTrue(sch.wires.contains { wire in
            let a = sch.symbols[0].pinPosition("1"), b = sch.symbols[1].pinPosition("1")
            guard let a, let b else { return false }
            return (wire.start == a && wire.end == b) || (wire.start == b && wire.end == a)
        })
    }

    func testLengthMatchTune() {
        var d = Design(name: "len")
        d.board = BoardShape(width: 60, height: 30)
        let a = Net(name: "DP_P"), b = Net(name: "DP_N")
        d.nets = [a, b]
        _ = d.addTrack(from: Vec2(5, 20), to: Vec2(25, 20), layer: .topCopper, width: 0.2, netID: a.id) // 20mm
        _ = d.addTrack(from: Vec2(5, 10), to: Vec2(20, 10), layer: .topCopper, width: 0.2, netID: b.id) // 15mm
        let pair = DifferentialPair(name: "USB", netA: a.id, netB: b.id, width: 0.2, gap: 0.2)
        d.diffPairs = [pair]
        let before = try! XCTUnwrap(LengthMatchEngine.skewReport(design: d).first)
        XCTAssertEqual(before.skew, 5.0, accuracy: 0.01)
        let tuned = LengthMatchEngine.tune(design: &d, pair: pair)
        XCTAssertEqual(tuned, 1)
        let after = try! XCTUnwrap(LengthMatchEngine.skewReport(design: d).first)
        XCTAssertLessThan(after.skew, before.skew, "蛇形等长后偏差应减小：\(before.skew) → \(after.skew)")
        XCTAssertGreaterThan(LengthMatchEngine.trackLength(design: d, netID: b.id), 15.0)
    }
}
