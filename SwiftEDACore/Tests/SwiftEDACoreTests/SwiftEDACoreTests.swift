import XCTest
@testable import SwiftEDACore

final class SwiftEDACoreTests: XCTestCase {

    // MARK: - Geometry

    func testVecRotateAndSnap() {
        let v = Vec2(1, 0).rotated(byDegrees: 90)
        XCTAssertEqual(v.x, 0, accuracy: 1e-9)
        XCTAssertEqual(v.y, 1, accuracy: 1e-9) // y 向下坐标系中正角度为顺时针
        let p = Vec2(1.26, 2.74).snapped(grid: 0.5)
        XCTAssertEqual(p.x, 1.5, accuracy: 1e-9)
        XCTAssertEqual(p.y, 2.5, accuracy: 1e-9)
        XCTAssertEqual(Vec2(3, 4).length, 5, accuracy: 1e-9)
    }

    func testPointSegmentAndSegmentSegmentDistance() {
        let r1 = Geometry.pointSegmentDistance(Vec2(0, 5), Vec2(-10, 0), Vec2(10, 0))
        XCTAssertEqual(r1.distance, 5, accuracy: 1e-9)
        XCTAssertEqual(r1.closest.y, 0, accuracy: 1e-9)

        // 平行线段相距 2
        let r2 = Geometry.segmentSegmentDistance(Vec2(0, 0), Vec2(10, 0), Vec2(0, 2), Vec2(10, 2))
        XCTAssertEqual(r2.distance, 2, accuracy: 1e-9)

        // 相交线段距离为 0
        let r3 = Geometry.segmentSegmentDistance(Vec2(0, 0), Vec2(10, 10), Vec2(0, 10), Vec2(10, 0))
        XCTAssertEqual(r3.distance, 0, accuracy: 1e-9)
        XCTAssertEqual(r3.pointA.x, 5, accuracy: 1e-9)

        // 端点最近
        let r4 = Geometry.segmentSegmentDistance(Vec2(0, 0), Vec2(1, 0), Vec2(4, 0), Vec2(4, 3))
        XCTAssertEqual(r4.distance, 3, accuracy: 1e-9)

        XCTAssertTrue(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(4, 0), Vec2(2, 0), Vec2(6, 0)))
        XCTAssertFalse(Geometry.segmentsIntersect(Vec2(0, 0), Vec2(4, 0), Vec2(2, 1), Vec2(6, 1)))
    }

    func testPadContainsShapes() {
        // 圆形
        let circle = Pad(number: "1", position: Vec2(0, 0), size: Size2(2, 2), shape: .circle)
        XCTAssertTrue(circle.contains(Vec2(1.0, 0)))
        XCTAssertFalse(circle.contains(Vec2(1.01, 0)))
        XCTAssertTrue(circle.contains(Vec2(1.05, 0), tolerance: 0.1))
        XCTAssertFalse(circle.contains(Vec2(0.8, 0.8))) // 方形角落在圆外

        // 矩形
        let rect = Pad(number: "1", position: Vec2(0, 0), size: Size2(2, 1), shape: .rectangle)
        XCTAssertTrue(rect.contains(Vec2(0.99, 0.49)))
        XCTAssertFalse(rect.contains(Vec2(1.01, 0)))
        XCTAssertFalse(rect.contains(Vec2(0, 0.51)))

        // 圆角矩形：角的尖点不应命中，但中心区域命中
        let round = Pad(number: "1", position: Vec2(0, 0), size: Size2(2, 2), shape: .roundRect, cornerRadius: 0.5)
        XCTAssertTrue(round.contains(Vec2(0.4, 0.4)))
        XCTAssertFalse(round.contains(Vec2(0.98, 0.98))) // 尖角被倒圆切掉
        XCTAssertTrue(round.contains(Vec2(0.95, 0)))

        // 椭圆（胶囊）
        let oval = Pad(number: "1", position: Vec2(0, 0), size: Size2(4, 2), shape: .oval)
        XCTAssertTrue(oval.contains(Vec2(1.5, 0)))
        XCTAssertFalse(oval.contains(Vec2(2.0, 0.8))) // 胶囊端部外侧
        XCTAssertTrue(oval.contains(Vec2(1.99, 0)))
    }

    // MARK: - Viewport

    func testViewportRoundTripAndZoomAnchor() {
        let view = Vec2(1000, 700)
        var vp = Viewport(center: Vec2(30, 20), pointsPerMM: 10)
        let world = Vec2(12.5, 33.25)
        let screen = vp.screenPoint(world, viewSize: view)
        let back = vp.worldPoint(screen, viewSize: view)
        XCTAssertEqual(back.x, world.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, world.y, accuracy: 1e-9)

        // 围绕锚点缩放后，锚点下的板坐标保持不变
        let anchor = Vec2(200, 150)
        let before = vp.worldPoint(anchor, viewSize: view)
        vp.zoom(by: 2.5, aroundScreen: anchor, viewSize: view)
        let after = vp.worldPoint(anchor, viewSize: view)
        XCTAssertEqual(before.x, after.x, accuracy: 1e-9)
        XCTAssertEqual(before.y, after.y, accuracy: 1e-9)
        XCTAssertEqual(vp.pointsPerMM, 25, accuracy: 1e-9)

        // 平移：内容跟随手指移动
        let s1 = vp.screenPoint(world, viewSize: view)
        vp.pan(byScreenDelta: Vec2(40, -30))
        let s2 = vp.screenPoint(world, viewSize: view)
        XCTAssertEqual(s2.x - s1.x, 40, accuracy: 1e-9)
        XCTAssertEqual(s2.y - s1.y, -30, accuracy: 1e-9)
    }

    func testViewportFitAndLimits() {
        let view = Vec2(800, 600)
        var vp = Viewport()
        vp.fit(box: Box(minX: 0, minY: 0, maxX: 60, maxY: 42), viewSize: view, padding: 50)
        XCTAssertEqual(vp.center.x, 30, accuracy: 1e-9)
        XCTAssertEqual(vp.center.y, 21, accuracy: 1e-9)
        // 板框四角都应落在视口内
        for corner in [Vec2(0, 0), Vec2(60, 0), Vec2(60, 42), Vec2(0, 42)] {
            let s = vp.screenPoint(corner, viewSize: view)
            XCTAssertTrue(s.x >= 49 && s.x <= 751)
            XCTAssertTrue(s.y >= 49 && s.y <= 551)
        }
        vp.zoom(by: 1_000_000, aroundScreen: Vec2(400, 300), viewSize: view)
        XCTAssertEqual(vp.pointsPerMM, Viewport.maxPointsPerMM, accuracy: 1e-9)
        vp.zoom(by: 0.0000001, aroundScreen: Vec2(400, 300), viewSize: view)
        XCTAssertEqual(vp.pointsPerMM, Viewport.minPointsPerMM, accuracy: 1e-9)
    }

    // MARK: - Routing

    func testRoute45Modes() {
        // 横向为主：先 45° 斜线，再水平
        let a = RouteEngine.path45(from: Vec2(0, 0), to: Vec2(10, 4))
        XCTAssertEqual(a.count, 3)
        XCTAssertEqual(a[1].x, 4, accuracy: 1e-9)
        XCTAssertEqual(a[1].y, 4, accuracy: 1e-9)
        XCTAssertEqual(a[2].x, 10, accuracy: 1e-9)

        // 纵向为主
        let b = RouteEngine.path45(from: Vec2(0, 0), to: Vec2(-3, -10))
        XCTAssertEqual(b.count, 3)
        XCTAssertEqual(b[1].x, -3, accuracy: 1e-9)
        XCTAssertEqual(b[1].y, -3, accuracy: 1e-9)

        // 正好 45°
        let c = RouteEngine.path45(from: Vec2(0, 0), to: Vec2(5, 5))
        XCTAssertEqual(c.count, 2)

        // 纯水平
        let d = RouteEngine.path45(from: Vec2(0, 0), to: Vec2(8, 0))
        XCTAssertEqual(d.count, 2)

        // 线段长度之和 = 曼哈顿距离（45° 模式先斜后直）
        let total = RouteEngine.length(of: a)
        XCTAssertEqual(total, 4 * 2.0.squareRoot() + 6, accuracy: 1e-9)
    }

    func testRoutePreviewSnapping() {
        let path = RouteEngine.previewPath(from: Vec2(0, 0), to: Vec2(4.13, 2.9), mode: .angle45, grid: 0.5)
        // 终点吸附到 (4.0, 3.0)
        XCTAssertEqual(path.last!.x, 4.0, accuracy: 1e-9)
        XCTAssertEqual(path.last!.y, 3.0, accuracy: 1e-9)

        let free = RouteEngine.previewPath(from: Vec2(0, 0), to: Vec2(4.13, 2.9), mode: .free, grid: 0.5)
        XCTAssertEqual(free.count, 2)

        let noSnap = RouteEngine.previewPath(from: Vec2(0, 0), to: Vec2(4.13, 2.9), mode: .free, grid: 0)
        XCTAssertEqual(noSnap.last!.x, 4.13, accuracy: 1e-9)
    }

    // MARK: - Sample design integrity

    func testBlinky555Structure() {
        let d = SampleDesigns.blinky555()
        XCTAssertEqual(d.components.count, 8)
        XCTAssertEqual(d.stats.padCount, 22)
        XCTAssertEqual(d.tracks.count, 30)
        XCTAssertEqual(d.vias.count, 3)
        XCTAssertEqual(d.nets.count, 7)
        XCTAssertEqual(d.board.width, 60)
        XCTAssertEqual(d.board.height, 42)

        // 关键引脚坐标核对
        let u1 = d.components.first { $0.reference == "U1" }!
        XCTAssertEqual(u1.pad(number: "1")!.position.x, 26.19, accuracy: 1e-9)
        XCTAssertEqual(u1.pad(number: "1")!.position.y, 17.19, accuracy: 1e-9)
        XCTAssertEqual(u1.pad(number: "5")!.position.x, 33.81, accuracy: 1e-9)
        XCTAssertEqual(u1.pad(number: "5")!.position.y, 24.81, accuracy: 1e-9)
        XCTAssertEqual(u1.pad(number: "8")!.position.x, 33.81, accuracy: 1e-9)
        XCTAssertEqual(u1.pad(number: "8")!.position.y, 17.19, accuracy: 1e-9)

        let r1 = d.components.first { $0.reference == "R1" }!
        XCTAssertEqual(r1.rotation, 90, accuracy: 1e-9)
        XCTAssertEqual(r1.pad(number: "1")!.position.y, 18.6, accuracy: 1e-9)
        XCTAssertEqual(r1.pad(number: "2")!.position.y, 10.98, accuracy: 1e-9)

        // 所有走线都带网络，且网络 id 都存在于 nets 中
        let netIDs = Set(d.nets.map { $0.id })
        for t in d.tracks {
            XCTAssertNotNil(t.netID)
            XCTAssertTrue(netIDs.contains(t.netID!))
            XCTAssertTrue(t.layer == .topCopper || t.layer == .bottomCopper)
        }
    }

    func testBlinky555FullyRoutedAndDRCClean() {
        let d = SampleDesigns.blinky555()

        // 所有网络均已布通
        let airwires = d.airwires()
        XCTAssertTrue(airwires.isEmpty, "示例工程应无飞线，实际剩余：\(airwires.map { "\($0.netName) \($0.from)->\($0.to) len=\($0.length)" })")
        XCTAssertEqual(d.unroutedConnectionCount(), 0)

        // 设计规则检查零违规
        let violations = DRCEngine.check(d)
        XCTAssertTrue(violations.isEmpty, "示例工程应通过 DRC，实际违规：\n" + violations.map { "\($0.kind.title): \($0.message)" }.joined(separator: "\n"))
    }

    // MARK: - Hit testing

    func testHitTestPriorities() {
        let d = SampleDesigns.blinky555()

        // 焊盘
        let padHit = d.hitTest(Vec2(30 - 3.81, 21 - 3.81), tolerance: 0.2)
        XCTAssertEqual(padHit, .pad(componentID: d.components.first { $0.reference == "U1" }!.id, padID: d.components.first { $0.reference == "U1" }!.pad(number: "1")!.id))

        // 过孔
        let via = d.vias.first { $0.position == Vec2(7.5, 17.19) }!
        XCTAssertEqual(d.hitTest(Vec2(7.5, 17.19), tolerance: 0.1), .via(via.id))

        // 走线（VCC 干线中间，远离其它铜箔）
        let trackHit = d.hitTest(Vec2(20, 4.5), tolerance: 0.1)
        guard case .track(let tid)? = trackHit else {
            return XCTFail("应命中走线，实际 \(String(describing: trackHit))")
        }
        XCTAssertEqual(d.track(withID: tid)?.layer, .topCopper)

        // 空白区域不命中
        XCTAssertNil(d.hitTest(Vec2(57, 39), tolerance: 0.1))

        // 隐藏铜层后，顶层走线不可命中
        let hidden = d.hitTest(Vec2(20, 4.5), tolerance: 0.1, visibleLayers: [.boardOutline, .bottomCopper])
        XCTAssertNotEqual(hidden, trackHit)

        // 底层走线只在底层可见时命中（底层 GND 母线 y = 37）
        let bottomHit = d.hitTest(Vec2(25, 37.0), tolerance: 0.1)
        guard case .track(let bid)? = bottomHit else {
            return XCTFail("应命中底层走线，实际 \(String(describing: bottomHit))")
        }
        XCTAssertEqual(d.track(withID: bid)?.layer, .bottomCopper)
        let bottomHidden = d.hitTest(Vec2(25, 37.0), tolerance: 0.1, visibleLayers: [.boardOutline, .topCopper])
        if case .track(let hbid)? = bottomHidden {
            XCTAssertNotEqual(d.track(withID: hbid)?.layer, .bottomCopper)
        }
    }

    func testNetLookup() {
        let d = SampleDesigns.blinky555()
        let u1 = d.components.first { $0.reference == "U1" }!
        XCTAssertEqual(d.netName(for: u1.pad(number: "1")!.netID), "GND")
        XCTAssertEqual(d.netName(for: u1.pad(number: "8")!.netID), "VCC")
        XCTAssertEqual(d.netName(for: nil), "未分配网络")

        // 过孔位置应能查到所属网络
        XCTAssertEqual(d.netName(for: d.netID(at: Vec2(33.81, 11.0), tolerance: 0.05)), "VCC")
        // 走线中间也能查到网络
        XCTAssertEqual(d.netName(for: d.netID(at: Vec2(25, 37.0), tolerance: 0.05)), "GND")
        // 焊盘位置查到焊盘网络
        XCTAssertEqual(d.netName(for: d.netID(at: Vec2(26.19, 17.19), tolerance: 0.05)), "GND")
        // 空白处无网络
        XCTAssertNil(d.netID(at: Vec2(57, 39), tolerance: 0.05))
    }

    // MARK: - Editing

    func testMoveComponentUpdatesPads() {
        var d = SampleDesigns.blinky555()
        let u1 = d.components.first { $0.reference == "U1" }!
        let pin1Before = u1.pad(number: "1")!.position
        d.translateComponent(u1.id, by: Vec2(2.0, -3.0))
        let moved = d.component(withID: u1.id)!
        XCTAssertEqual(moved.position.x, 32.0, accuracy: 1e-9)
        XCTAssertEqual(moved.position.y, 18.0, accuracy: 1e-9)
        XCTAssertEqual(moved.pad(number: "1")!.position.x, pin1Before.x + 2.0, accuracy: 1e-9)
        XCTAssertEqual(moved.pad(number: "1")!.position.y, pin1Before.y - 3.0, accuracy: 1e-9)
    }

    func testRotateComponent() {
        var d = SampleDesigns.blinky555()
        let u1 = d.components.first { $0.reference == "U1" }!
        d.rotateComponent(u1.id, byDegrees: 90)
        let rotated = d.component(withID: u1.id)!
        XCTAssertEqual(rotated.rotation, 90, accuracy: 1e-9)
        // pin1 相对原点 (-3.81, -3.81) 顺时针 90° 后到 (+3.81, -3.81)
        XCTAssertEqual(rotated.pad(number: "1")!.position.x, 33.81, accuracy: 1e-9)
        XCTAssertEqual(rotated.pad(number: "1")!.position.y, 17.19, accuracy: 1e-9)
        XCTAssertEqual(rotated.body.width, 9.4, accuracy: 1e-9)
        XCTAssertEqual(rotated.body.height, 6.2, accuracy: 1e-9)

        // 再转 3 次回到原位
        d.rotateComponent(u1.id, byDegrees: 270)
        let back = d.component(withID: u1.id)!
        XCTAssertEqual(back.rotation, 0, accuracy: 1e-9)
        XCTAssertEqual(back.pad(number: "1")!.position.x, 26.19, accuracy: 1e-9)
        XCTAssertEqual(back.pad(number: "1")!.position.y, 17.19, accuracy: 1e-9)

        // 贴片器件旋转后矩形焊盘宽高互换
        var d2 = Design(name: "t")
        let id = d2.place(template: FootprintLibrary.resistor0603, at: Vec2(10, 10))
        let before = d2.component(withID: id)!.pad(number: "1")!
        XCTAssertEqual(before.size.width, 0.8, accuracy: 1e-9)
        XCTAssertEqual(before.size.height, 0.9, accuracy: 1e-9)
        d2.rotateComponent(id, byDegrees: 90)
        let after = d2.component(withID: id)!.pad(number: "1")!
        XCTAssertEqual(after.size.width, 0.9, accuracy: 1e-9)
        XCTAssertEqual(after.size.height, 0.8, accuracy: 1e-9)
        // 原偏移 (-0.8, 0) 旋转 90° → (0, -0.8)，位置 (10, 9.2)
        XCTAssertEqual(after.position.x, 10, accuracy: 1e-9)
        XCTAssertEqual(after.position.y, 9.2, accuracy: 1e-9)
    }

    func testPlaceTemplateGeneratesReferenceAndNets() {
        var d = Design(name: "place")
        let id1 = d.place(template: FootprintLibrary.resistor0603, at: Vec2(10, 10))
        let id2 = d.place(template: FootprintLibrary.resistor0603, at: Vec2(20, 10))
        let c1 = d.component(withID: id1)!
        let c2 = d.component(withID: id2)!
        XCTAssertEqual(c1.reference, "R1")
        XCTAssertEqual(c2.reference, "R2")
        XCTAssertEqual(c1.pads.count, 2)
        XCTAssertEqual(c1.pads[0].number, "1")
        XCTAssertEqual(d.nets.count, 4)
        XCTAssertEqual(d.nets.filter { $0.name.hasPrefix("Net-(R1-") }.count, 2)
        XCTAssertNotEqual(c1.pads[0].netID, c1.pads[1].netID)
        XCTAssertNotNil(c1.pads[0].netID)

        // 位号不复用：删掉 R1 后再放，仍然分配 R3
        d.removeComponent(id1)
        let id3 = d.place(template: FootprintLibrary.resistor0603, at: Vec2(30, 10))
        XCTAssertEqual(d.component(withID: id3)!.reference, "R3")
    }

    func testLibraryCoordinates() {
        let pads = FootprintLibrary.dip8.makePads(at: Vec2(30, 21), rotation: 0)
        XCTAssertEqual(pads.count, 8)
        // 引脚 1 在左上，引脚 5 在右下
        XCTAssertEqual(pads[0].number, "1")
        XCTAssertEqual(pads[0].position.x, 26.19, accuracy: 1e-9)
        XCTAssertEqual(pads[0].position.y, 17.19, accuracy: 1e-9)
        let p5 = pads.first { $0.number == "5" }!
        XCTAssertEqual(p5.position.x, 33.81, accuracy: 1e-9)
        XCTAssertEqual(p5.position.y, 24.81, accuracy: 1e-9)

        let vCap = FootprintLibrary.radialCapacitor.makePads(at: Vec2(44, 31.5), rotation: 90)
        XCTAssertEqual(vCap[0].position.x, 44, accuracy: 1e-9)
        XCTAssertEqual(vCap[0].position.y, 32.77, accuracy: 1e-9)
        XCTAssertEqual(vCap[1].position.y, 30.23, accuracy: 1e-9)
    }

    func testDeleteAndPruneNets() {
        var d = SampleDesigns.blinky555()
        let r1 = d.components.first { $0.reference == "R1" }!
        let padID = r1.pads[0].id
        d.delete(.pad(componentID: r1.id, padID: padID))
        XCTAssertEqual(d.component(withID: r1.id)!.pads.count, 1)

        d.delete(.component(r1.id))
        XCTAssertNil(d.component(withID: r1.id))
        XCTAssertEqual(d.components.count, 7)

        let via = d.vias[0]
        d.delete(.via(via.id))
        XCTAssertEqual(d.vias.count, 2)

        let track = d.tracks[0]
        d.delete(.track(track.id))
        XCTAssertEqual(d.tracks.count, 29)

        // 删除后应产生飞线（网络不再完整）
        XCTAssertGreaterThan(d.unroutedConnectionCount(), 0)

        // 剪枝：不再被引用的网络被清理，被引用的保留
        let ids = d.components.flatMap { $0.pads }.compactMap { $0.netID }
        let trackIDs = d.tracks.compactMap { $0.netID }
        let viaIDs = d.vias.compactMap { $0.netID }
        d.pruneUnusedNets()
        let used = Set(ids + trackIDs + viaIDs)
        XCTAssertEqual(Set(d.nets.map { $0.id }), used)
    }

    // MARK: - Ratsnest

    func testAirwireAppearsWhenTrackMissing() {
        var d = SampleDesigns.blinky555()
        // 删除 CTRL 网络的一条走线（竖直段 38.5,27.81 → 38.5,29.73）
        let ctrlID = d.net(withName: "CTRL")!.id
        let victim = d.tracks.first { $0.netID == ctrlID && $0.start == Vec2(38.5, 27.81) }!
        d.removeTrack(victim.id)

        let wires = d.airwires()
        XCTAssertEqual(wires.count, 1)
        XCTAssertEqual(wires[0].netName, "CTRL")
        // 飞线两端：C2 上端焊盘 (38.5, 29.73) 与 走线断点 (38.5, 27.81)
        XCTAssertEqual(wires[0].length, 1.92, accuracy: 1e-9)
        XCTAssertEqual(d.airwireCountByNet()[ctrlID], 1)
    }

    func testRatsnestOnBlankNets() {
        // 两个焊盘同一网络、无走线 → 一条飞线
        var d = Design(name: "rats")
        let net = Net(name: "SIG")
        d.nets.append(net)
        var p1 = FootprintLibrary.resistor0603.makePads(at: Vec2(10, 10))[0]
        p1.netID = net.id
        var p2 = FootprintLibrary.resistor0603.makePads(at: Vec2(20, 10))[1]
        p2.netID = net.id
        d.addComponent(Component(reference: "R1", value: "", footprint: "", position: Vec2(10, 10), body: Size2(1, 1), pads: [p1]))
        d.addComponent(Component(reference: "R2", value: "", footprint: "", position: Vec2(20, 10), body: Size2(1, 1), pads: [p2]))
        XCTAssertEqual(d.unroutedConnectionCount(), 1)
        XCTAssertEqual(d.airwires()[0].length, 11.6, accuracy: 0.0001) // (10-0.8,10) → (20+0.8,10)
    }

    // MARK: - DRC

    func testDRCDetectsViolations() {
        var d = Design(name: "drc", board: BoardShape(width: 30, height: 20, cornerRadius: 0), rules: DesignRules(trackWidth: 0.2, clearance: 0.2, edgeClearance: 0.25, viaDiameter: 0.6, viaDrill: 0.3, grid: 0.5, minTrackWidth: 0.15, minDrill: 0.2))
        let n1 = Net(name: "A")
        let n2 = Net(name: "B")
        d.nets = [n1, n2]

        // 1) 两条不同网络的走线间距不足（平行相距 0.4，半宽各 0.15 → gap = 0.1 < 0.2）
        d.addTrack(from: Vec2(5, 8), to: Vec2(15, 8), layer: .topCopper, width: 0.3, netID: n1.id)
        d.addTrack(from: Vec2(5, 8.4), to: Vec2(15, 8.4), layer: .topCopper, width: 0.3, netID: n2.id)
        // 2) 线宽过细
        d.addTrack(from: Vec2(5, 12), to: Vec2(15, 12), layer: .topCopper, width: 0.1, netID: n1.id)
        // 3) 距板边过近
        d.addTrack(from: Vec2(2, 0.3), to: Vec2(10, 0.3), layer: .topCopper, width: 0.3, netID: n1.id)
        // 4) 过孔焊环过小 & 钻孔过小
        d.addVia(at: Vec2(20, 10), diameter: 0.30, drill: 0.15, netID: n1.id)

        let violations = DRCEngine.check(d)
        let kinds = Set(violations.map { $0.kind })
        XCTAssertTrue(kinds.contains(.clearance), "应检出间距违规")
        XCTAssertTrue(kinds.contains(.trackWidth), "应检出线宽违规")
        XCTAssertTrue(kinds.contains(.boardEdge), "应检出板边违规")
        XCTAssertTrue(kinds.contains(.annularRing), "应检出焊环违规")
        XCTAssertTrue(kinds.contains(.drillSize), "应检出孔径违规")

        // 同层相同网络的走线重叠不会误报
        var d2 = Design(name: "ok", board: BoardShape(width: 30, height: 20, cornerRadius: 0))
        let n = Net(name: "A")
        d2.nets = [n]
        d2.addTrack(from: Vec2(5, 8), to: Vec2(15, 8), layer: .topCopper, width: 0.3, netID: n.id)
        d2.addTrack(from: Vec2(10, 8), to: Vec2(20, 8), layer: .topCopper, width: 0.3, netID: n.id)
        XCTAssertTrue(DRCEngine.check(d2).isEmpty)

        // 不同层交叉不算违规（顶层 vs 底层）
        let m = Net(name: "B")
        d2.nets.append(m)
        d2.addTrack(from: Vec2(12, 2), to: Vec2(12, 18), layer: .bottomCopper, width: 0.3, netID: m.id)
        XCTAssertTrue(DRCEngine.check(d2).isEmpty)

        // 不同网络焊盘与走线间距不足
        var d3 = Design(name: "pad", board: BoardShape(width: 30, height: 20, cornerRadius: 0))
        let a = Net(name: "A")
        let b = Net(name: "B")
        d3.nets = [a, b]
        var pads = FootprintLibrary.resistor0603.makePads(at: Vec2(10, 10))
        pads[0].netID = a.id
        pads[1].netID = b.id
        d3.addComponent(Component(reference: "R1", value: "", footprint: "", position: Vec2(10, 10), body: Size2(1.7, 0.9), pads: pads))
        // B 网络走线从 A 焊盘正上方经过（y = 9.75 穿过 pad1 中心区域）
        d3.addTrack(from: Vec2(5, 10), to: Vec2(15, 10), layer: .topCopper, width: 0.2, netID: b.id)
        let v3 = DRCEngine.check(d3)
        XCTAssertTrue(v3.contains { $0.kind == .clearance && $0.message.contains("R1.1") })
    }

    // MARK: - Gerber / Drill

    func testGerberExport() {
        let d = SampleDesigns.blinky555()
        let files = GerberExporter.export(d)
        XCTAssertEqual(files.map { $0.name }, ["NE555_闪烁灯-F_Cu.gbr", "NE555_闪烁灯-B_Cu.gbr", "NE555_闪烁灯-Edge_Cuts.gbr", "NE555_闪烁灯-PTH.drl"])

        let top = files[0].contents
        let bottom = files[1].contents
        let edge = files[2].contents
        let drill = files[3].contents

        // 标准头部
        for g in [top, bottom, edge] {
            XCTAssertTrue(g.contains("%FSLAX46Y46*%"))
            XCTAssertTrue(g.contains("%MOMM*%"))
            XCTAssertTrue(g.contains("M02*"))
        }
        XCTAssertTrue(top.contains("%TF.FileFunction,Copper,L1,Top*%"))
        XCTAssertTrue(bottom.contains("%TF.FileFunction,Copper,L2,Bot*%"))
        XCTAssertTrue(edge.contains("%TF.FileFunction,Profile,NP*%"))

        // 顶层焊盘 J1.1 (7.5, 7.46) → X7500000 Y(42-7.46)=34540000，圆形光圈 C,2.0
        XCTAssertTrue(top.contains("%ADD10C,2.000000*%") || top.contains("C,2.000000*%"))
        XCTAssertTrue(top.contains("X7500000Y34540000D03*"), "顶层应包含 J1.1 焊盘 flash")
        // 底层镜像后 X = 60 - 7.5 = 52.5
        XCTAssertTrue(bottom.contains("X52500000Y34540000D03*"), "底层应包含镜像后的 J1.1 焊盘 flash")
        XCTAssertTrue(bottom.contains("R,0.800000X0.900000") == false) // 0603 不应出现（示例全是插件）
        // 顶层走线：VCC 干线 (7.5,4.5) → (42,4.5): Y = 42 - 4.5 = 37.5
        XCTAssertTrue(top.contains("X7500000Y37500000D02*"))
        XCTAssertTrue(top.contains("X42000000Y37500000D01*"))
        // 底层走线：GND 母线 (7.5,37) → (44,37): Y = 5
        // 底层水平镜像：X' = 60 - X，所以 (7.5,37) → (52.5, 5)，(44,37) → (16, 5)
        XCTAssertTrue(bottom.contains("X52500000Y5000000D02*"))
        XCTAssertTrue(bottom.contains("X16000000Y5000000D01*"))

        // D01 / D03 次数统计：顶层走线 30 段中的 top 段 + 焊盘 + 过孔
        let topTrackCount = d.tracks.filter { $0.layer == .topCopper }.count
        let topPadCount = d.components.flatMap { $0.pads }.filter { $0.sits(on: .topCopper) }.count
        XCTAssertEqual(top.components(separatedBy: "D01*").count - 1, topTrackCount)
        XCTAssertEqual(top.components(separatedBy: "D03*").count - 1, topPadCount + d.vias.count)
        let bottomTrackCount = d.tracks.filter { $0.layer == .bottomCopper }.count
        XCTAssertEqual(bottom.components(separatedBy: "D01*").count - 1, bottomTrackCount)
        // 底层：所有插件焊盘 + 过孔
        XCTAssertEqual(bottom.components(separatedBy: "D03*").count - 1, d.components.flatMap { $0.pads }.count + d.vias.count)

        // 板框：闭合路径的 D01 数量 = 轮廓点数
        let outlineCount = d.board.outlinePoints(cornerSegments: 8).count
        XCTAssertEqual(edge.components(separatedBy: "D01*").count - 1, outlineCount)

        // 钻孔文件
        XCTAssertTrue(drill.hasPrefix("M48\n"))
        XCTAssertTrue(drill.contains("METRIC\n"))
        XCTAssertTrue(drill.contains("M30\n"))
        // 工具：0.35(过孔 x3), 0.8(电阻/电容/IC), 0.9(LED), 1.1(J1)
        XCTAssertTrue(drill.contains("T1C0.350\n"))
        XCTAssertTrue(drill.contains("T2C0.800\n"))
        XCTAssertTrue(drill.contains("T3C0.900\n"))
        XCTAssertTrue(drill.contains("T4C1.100\n"))
        let holeLines = drill.split(separator: "\n").filter { $0.hasPrefix("X") }
        XCTAssertEqual(holeLines.count, 22 + 3)
        // J1.1 钻孔坐标
        XCTAssertTrue(drill.contains("X7.500Y34.540"))
        // 过孔 (33.81, 11.0) → Y = 42 - 11 = 31
        XCTAssertTrue(drill.contains("X33.810Y31.000"))
    }

    // MARK: - Codec

    func testCodecRoundTrip() throws {
        var d = SampleDesigns.blinky555()
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        d.createdAt = fixed
        d.modifiedAt = fixed
        d.annotationData = Data([1, 2, 3, 4])

        let data = try DesignCodec.encode(d)
        let decoded = try DesignCodec.decode(data)
        XCTAssertEqual(decoded, d)

        let json = String(data: data, encoding: .utf8)!
        XCTAssertTrue(json.contains("\"formatVersion\" : 1"))
        XCTAssertTrue(json.contains("\"name\" : \"NE555 闪烁灯\""))
        XCTAssertTrue(json.contains("2023-11-14T22:13:20Z"))
    }

    func testDecodeToleratesMissingFields() throws {
        let json = "{\"name\":\"旧版本工程\"}"
        let d = try DesignCodec.decode(Data(json.utf8))
        XCTAssertEqual(d.name, "旧版本工程")
        XCTAssertEqual(d.formatVersion, 1)
        XCTAssertEqual(d.board.width, 60)
        XCTAssertTrue(d.components.isEmpty)
        XCTAssertTrue(d.tracks.isEmpty)
        XCTAssertNil(d.annotationData)
    }

    func testBlankDesign() {
        let b = SampleDesigns.blank()
        XCTAssertTrue(b.components.isEmpty)
        XCTAssertTrue(b.airwires().isEmpty)
        XCTAssertTrue(DRCEngine.check(b).isEmpty)
        XCTAssertEqual(b.stats, DesignStats())
    }

    func testPerformanceOfSampleChecks() {
        let d = SampleDesigns.blinky555()
        measure {
            _ = d.airwires()
            _ = DRCEngine.check(d)
        }
    }

    func testBOMExport() {
        let d = SampleDesigns.blinky555()
        let csv = BOMExporter.csv(d)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "Comment,Designator,Footprint,Quantity")
        // 表头 + 至少 5 组（8 个器件中 C/R 可能同值同封装）
        XCTAssertGreaterThanOrEqual(lines.count, 6)
        // 每个器件只出现一次，且分组数量之和 == 器件总数
        var total = 0
        for line in lines.dropFirst() {
            let cols = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(cols.count, 4)
            let qty = Int(cols[3]) ?? 0
            XCTAssertGreaterThan(qty, 0)
            XCTAssertEqual(cols[1].split(separator: " ").count, qty)
            total += qty
        }
        XCTAssertEqual(total, d.components.count)
        // 自然排序：R2 在 R10 前面
        XCTAssertTrue(BOMExporter.naturalReferenceCompare("R2", "R10"))
        XCTAssertFalse(BOMExporter.naturalReferenceCompare("R10", "R2"))
        XCTAssertTrue(BOMExporter.naturalReferenceCompare("C1", "R1"))
    }

    func testPlacementExport() {
        let d = SampleDesigns.blinky555()
        let csv = PlacementExporter.csv(d)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "Designator,Val,Package,Mid X,Mid Y,Layer,Rotation")
        XCTAssertEqual(lines.count - 1, d.components.count)
        // J1 是 2P 电源座，位置应等于其模型坐标换算（y 翻转）
        if let j1 = d.components.first(where: { $0.reference == "J1" }) {
            let row = lines.dropFirst().first { $0.hasPrefix("J1,") }
            XCTAssertNotNil(row)
            let cols = (row ?? "").split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(cols.count, 7)
            XCTAssertEqual(Double(cols[3]) ?? -1, j1.position.x, accuracy: 0.002)
            XCTAssertEqual(Double(cols[4]) ?? -1, d.board.height - j1.position.y, accuracy: 0.002)
            XCTAssertEqual(cols[5], "Top")
        } else {
            XCTFail("示例工程缺少 J1")
        }
    }
}