import XCTest
import Foundation
@testable import SwiftEDACore

final class EasyEDAAndOpenRoutingTests: XCTestCase {

    // MARK: - ZIP / Inflate

    func testZipStoredRoundTrip() throws {
        let a = Data("hello 立创EDA".utf8)
        let b = Data((0..<1000).map { UInt8($0 & 0xFF) })
        let zip = ZipReader.makeStoredZip([(path: "dir/one.txt", data: a), (path: "two.bin", data: b)])
        let entries = try ZipReader.read(zip)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].path, "dir/one.txt")
        XCTAssertEqual(entries[0].data, a)
        XCTAssertEqual(entries[1].data, b)
    }

    func testInflateFixedVector() throws {
        // 由 zlib 生成的原始 DEFLATE 流：40 次重复文本
        let b64 = "c00srnR1cVQIKMpX0EstKMo3UsgsVkhUiPIMUCjPLMlQSMwDi5cq5OSn6ym4jiofVT6qfFT5qPJR5aPKcSsHAA=="
        let comp = [UInt8](Data(base64Encoded: b64)!)
        let out = try ZipReader.inflate(comp, expectedSize: 1880)
        let text = String(decoding: out, as: UTF8.self)
        XCTAssertEqual(out.count, 1880)
        XCTAssertEqual(text, String(repeating: "EasyEDA Pro .epro2 is a ZIP with an .epru log. ", count: 40))
    }

    // MARK: - 立创EDA 专业版

    /// 合成一个最小但结构完整的 .epru（含 PCB 与 FOOTPRINT 两个文档）
    private func makeProArchive() -> Data {
        func rec(_ type: String, id: String? = nil, ticket: Int = 1, inner: [String: Any]) -> String {
            var outer: [String: Any] = ["type": type, "ticket": ticket]
            if let id { outer["id"] = id }
            let o = String(decoding: try! JSONSerialization.data(withJSONObject: outer), as: UTF8.self)
            let i = String(decoding: try! JSONSerialization.data(withJSONObject: inner, options: [.sortedKeys]), as: UTF8.self)
            return o + "||" + i + "|"
        }
        func head(_ type: String, uuid: String) -> String {
            "{\"type\":\"DOCHEAD\",\"ticket\":1}||{\"docType\":\"\(type)\",\"uuid\":\"\(uuid)\"}|"
        }
        var lines: [String] = []
        // 封装：R0402，两个顶层贴片焊盘 + 一个带孔焊盘
        lines.append(head("FOOTPRINT", uuid: "fpR"))
        lines.append(rec("PAD", id: "p1", inner: [
            "num": "1", "centerX": -17.04, "centerY": 0, "layerId": 1, "padAngle": 0,
            "defaultPad": ["padType": "RECT", "width": 22.0, "height": 21.0, "radius": 0]
        ]))
        lines.append(rec("PAD", id: "p2", inner: [
            "num": "2", "centerX": 17.04, "centerY": 0, "layerId": 1, "padAngle": 0,
            "defaultPad": ["padType": "RECT", "width": 22.0, "height": 21.0, "radius": 0]
        ]))
        lines.append(rec("PAD", id: "p3", inner: [
            "num": "3", "centerX": 0, "centerY": 0, "layerId": 12, "padAngle": 0,
            "defaultPad": ["padType": "ELLIPSE", "width": 60.0, "height": 60.0, "radius": 0],
            "hole": ["width": 30.0, "height": 30.0]
        ]))
        // PCB 文档
        lines.append(head("PCB", uuid: "pcb1"))
        lines.append(rec("LAYER", id: "[\"LAYER\",1]", inner: ["layerType": "TOP", "layerName": "TOP"]))
        lines.append(rec("LAYER", id: "[\"LAYER\",2]", inner: ["layerType": "BOTTOM", "layerName": "BOTTOM"]))
        lines.append(rec("LAYER", id: "[\"LAYER\",11]", inner: ["layerType": "OUTLINE", "layerName": "OUTLINE"]))
        lines.append(rec("LAYER", id: "[\"LAYER\",12]", inner: ["layerType": "MULTI", "layerName": "MULTI"]))
        lines.append(rec("LAYER", id: "[\"LAYER\",15]", inner: ["layerType": "SIGNAL", "layerName": "GND02"]))
        lines.append(rec("LAYER_PHYS", id: "[\"LAYER_PHYS\",1]", inner: ["material": "外层铜厚1oz", "thickness": 1.378]))
        lines.append(rec("LAYER_PHYS", id: "[\"LAYER_PHYS\",15]", inner: ["material": "内层铜厚", "thickness": 0.598]))
        lines.append(rec("LAYER_PHYS", id: "[\"LAYER_PHYS\",2]", inner: ["material": "外层铜厚1oz", "thickness": 1.378]))
        // 顶层器件 R1，旋转 90°
        lines.append(rec("COMPONENT", id: "e1", inner: ["x": 1000, "y": 1000, "angle": 90, "layerId": 1]))
        lines.append(rec("ATTR", id: "a1", inner: ["parentId": "e1", "key": "Footprint", "value": "fpR"]))
        lines.append(rec("ATTR", id: "a2", inner: ["parentId": "e1", "key": "Designator", "value": "R1"]))
        lines.append(rec("PAD_NET", id: "[\"PAD_NET\",\"e1\",\"1\",\"p1\"]", inner: ["padNet": "NET_A"]))
        lines.append(rec("PAD_NET", id: "[\"PAD_NET\",\"e1\",\"2\",\"p2\"]", inner: ["padNet": "NET_B"]))
        // 底层器件 R2，不旋转
        lines.append(rec("COMPONENT", id: "e2", inner: ["x": 1500, "y": 1000, "angle": 0, "layerId": 2]))
        lines.append(rec("ATTR", id: "a3", inner: ["parentId": "e2", "key": "Footprint", "value": "fpR"]))
        lines.append(rec("ATTR", id: "a4", inner: ["parentId": "e2", "key": "Designator", "value": "R2"]))
        // 走线：顶层 NET_A，50 mil 长
        lines.append(rec("LINE", id: "l1", inner: ["layerId": 1, "netName": "NET_A", "width": 10, "startX": 1000, "startY": 1017.04, "endX": 1000, "endY": 1067.04]))
        // 内层走线 NET_B
        lines.append(rec("LINE", id: "l2", inner: ["layerId": 15, "netName": "NET_B", "width": 10, "startX": 1000, "startY": 982.96, "endX": 1000, "endY": 932.96]))
        // 过孔
        lines.append(rec("VIA", id: "v1", inner: ["centerX": 1000, "centerY": 1067.04, "viaDiameter": 14, "holeDiameter": 8, "netName": "NET_A"]))
        // 板框 POLY：2000mil x 1500mil 的矩形（另一条 -90 的杂散点应被过滤）
        lines.append(rec("POLY", id: "o1", inner: ["layerId": 11, "width": 2, "netName": "", "path": [0.0, 0.0, "L", 2000.0, 0.0, 2000.0, 1500.0, 0.0, 1500.0, 0.0, 0.0]]))
        let epru = lines.joined(separator: "\n")
        let pj = "{\"title\":\"测试板\"}"
        return ZipReader.makeStoredZip([
            (path: "project2.json", data: Data(pj.utf8)),
            (path: "测试板.epru", data: Data(epru.utf8))
        ])
    }

    func testEasyEDAProImport() throws {
        let zip = makeProArchive()
        XCTAssertTrue(EasyEDAProImporter.isProArchive(zip))
        let (design, report) = try EasyEDAProImporter.parse(zip, name: "ignored")

        XCTAssertEqual(report.title, "测试板")
        XCTAssertEqual(design.components.count, 2)
        XCTAssertEqual(design.nets.count, 2)
        XCTAssertEqual(design.vias.count, 1)
        XCTAssertEqual(design.rules.copperLayerCount, 4) // TOP + 1 个内层(SIGNAL) + BOTTOM
        XCTAssertEqual(report.widthMM, 50.8, accuracy: 0.01)   // 2000 mil
        XCTAssertEqual(report.heightMM, 38.1, accuracy: 0.01)   // 1500 mil

        // 顶层器件旋转 90°：焊盘 1 原在 (-17.04,0) → 旋转后 (1000, 1000-17.04)
        let r1 = try XCTUnwrap(design.components.first { $0.reference == "R1" })
        let p1 = try XCTUnwrap(r1.pads.first { $0.number == "1" })
        XCTAssertEqual(p1.position.x, (1000 - 0) * 0.0254, accuracy: 0.01)
        XCTAssertEqual(p1.position.y, (1000 - 17.04) * 0.0254, accuracy: 0.01)
        XCTAssertFalse(p1.isThroughHole)
        XCTAssertFalse(p1.isBottomSide)
        XCTAssertNotNil(p1.netID)
        XCTAssertEqual(design.nets.first { $0.id == p1.netID }?.name, "NET_A")
        // 3 号通孔焊盘：TH + drill
        let p3 = try XCTUnwrap(r1.pads.first { $0.number == "3" })
        XCTAssertTrue(p3.isThroughHole)
        XCTAssertEqual(p3.drill, 30 * 0.0254, accuracy: 0.001)

        // 底层器件：贴片焊盘应标记为底层（y 取反后再旋转 0°）
        let r2 = try XCTUnwrap(design.components.first { $0.reference == "R2" })
        let r2p1 = try XCTUnwrap(r2.pads.first { $0.number == "1" })
        XCTAssertTrue(r2p1.isBottomSide)
        XCTAssertTrue(r2p1.sits(on: .bottomCopper))
        XCTAssertFalse(r2p1.sits(on: .topCopper))
        // R2 位置 (1500,1000)，pad1 本地 (-17.04,0) 镜像 y 不变 → (1482.96, 1000)
        XCTAssertEqual(r2p1.position.x, (1482.96 - 0) * 0.0254, accuracy: 0.01)

        // 走线：2 段；NET_A 在顶层，NET_B 在内层（In1）
        let topTrack = try XCTUnwrap(design.tracks.first { $0.layer == .topCopper })
        XCTAssertEqual(topTrack.width, 10 * 0.0254, accuracy: 0.001)
        XCTAssertEqual(topTrack.start.y, 1017.04 * 0.0254, accuracy: 0.01)
        XCTAssertNotNil(design.tracks.first { $0.layer == .inner1 })
        // 过孔
        let via = try XCTUnwrap(design.vias.first)
        XCTAssertEqual(via.diameter, 14 * 0.0254, accuracy: 0.001)
        XCTAssertEqual(via.drill, 8 * 0.0254, accuracy: 0.001)
    }

    func testEasyEDAProRejectsNonArchive() {
        XCTAssertFalse(EasyEDAProImporter.isProArchive(Data("not a zip".utf8)))
        XCTAssertThrowsError(try EasyEDAProImporter.parse(Data("not a zip".utf8), name: "x"))
    }

    // MARK: - 立创EDA 标准版

    private func makeStandardJSON() -> Data {
        // 单位：1 单位 = 10 mil = 0.254 mm
        // 一个旋转 0° 的 LIB（两个顶层焊盘）、一个旋转 90° 的 LIB、一条顶层走线、一个过孔、四条板框
        let lib1 = "LIB~100~100~package`R0402`Designator`R1`~0~~gge1~0#@$PAD~RECT~95~100~5~5~1~NET_A~1~~0~gge11~0~~Y~0~0~0.2~95~100#@$PAD~RECT~105~100~5~5~1~NET_A~2~~0~gge12~0~~Y~0~0~0.2~105~100"
        // LIB2 位于 (200,200) 旋转 90°：子焊盘绝对坐标 (200,200) → 旋转后仍是 (200,200)
        let lib2 = "LIB~200~200~package`C0603`~90~~gge2~0#@$PAD~ELLIPSE~200~200~6~6~1~NET_B~1~~0~gge21~0~~Y~0~0~0.2~200~200"
        let shapes: [String] = [
            lib1,
            lib2,
            "TRACK~2~1~NET_A~95 100 95 150~gge31~0",
            "VIA~95~150~4~NET_A~0.8~gge41~0",
            "TRACK~1~10~~0 0 300 0~gge51~0",
            "TRACK~1~10~~300 0 300 200~gge52~0",
            "TRACK~1~10~~300 200 0 200~gge53~0",
            "TRACK~1~10~~0 200 0 0~gge54~0"
        ]
        let board: [String: Any] = [
            "head": ["docType": "5", "title": "STD 测试板"],
            "shape": shapes
        ]
        // 工程包装：pcbs[0].dataStr 是字符串化的文档
        let boardStr = String(decoding: try! JSONSerialization.data(withJSONObject: board), as: UTF8.self)
        let project: [String: Any] = [
            "title": "标准版工程",
            "pcbs": [["docType": "5", "dataStr": boardStr]]
        ]
        return try! JSONSerialization.data(withJSONObject: project)
    }

    func testEasyEDAStandardImport() throws {
        let data = makeStandardJSON()
        XCTAssertTrue(EasyEDAStandardImporter.isStandardJSON(data))
        let (design, report) = try EasyEDAStandardImporter.parse(data, name: "ignored")

        XCTAssertEqual(report.format, "立创EDA 标准版")
        XCTAssertEqual(design.components.count, 2)
        XCTAssertEqual(design.components.first { $0.reference == "R1" }?.pads.count, 2)
        XCTAssertEqual(design.components.first { $0.reference == "R1" }?.footprint, "R0402")
        // 板框 300 x 200 单位 * 0.254 = 76.2 x 50.8 mm
        XCTAssertEqual(report.widthMM, 76.2, accuracy: 0.05)
        XCTAssertEqual(report.heightMM, 50.8, accuracy: 0.05)
        XCTAssertEqual(design.rules.copperLayerCount, 2)
        // 走线 1 段（顶层），线宽 2 单位 = 0.508mm
        let t = try XCTUnwrap(design.tracks.first)
        XCTAssertEqual(t.layer, .topCopper)
        XCTAssertEqual(t.width, 2 * 0.254, accuracy: 0.001)
        XCTAssertEqual(design.nets.first { $0.id == t.netID }?.name, "NET_A")
        // 过孔 drill = 0.8*2 单位
        let v = try XCTUnwrap(design.vias.first)
        XCTAssertEqual(v.drill, 0.8 * 2 * 0.254, accuracy: 0.001)
        // 焊盘位置：pad1 在 (95,100) → 相对板框原点 (0,0) → (24.13, 25.4) mm
        let r1 = try XCTUnwrap(design.components.first { $0.reference == "R1" })
        let pad1 = try XCTUnwrap(r1.pads.first { $0.number == "1" })
        XCTAssertEqual(pad1.position.x, 95 * 0.254, accuracy: 0.01)
        XCTAssertEqual(pad1.position.y, 100 * 0.254, accuracy: 0.01)
    }

    func testStandardImporterErrors() {
        XCTAssertThrowsError(try EasyEDAStandardImporter.parse(Data("{\"hello\":1}".utf8), name: "x"))
        XCTAssertFalse(EasyEDAStandardImporter.isStandardJSON(Data("[]".utf8)))
    }

    // MARK: - OpenRouting 引擎

    func testOpenRoutingMultiPassWithProgress() {
        var d = Design(name: "route-test")
        d.board = BoardShape(width: 20, height: 10)
        d.rules.copperLayerCount = 2
        let net = Net(name: "N1")
        d.nets = [net]
        let p1 = Pad(number: "1", position: Vec2(2, 5), size: Size2(1, 1), netID: net.id)
        let p2 = Pad(number: "2", position: Vec2(16, 5), size: Size2(1, 1), netID: net.id)
        d.components = [
            Component(reference: "U1", value: "", footprint: "T", position: Vec2(2, 5), rotation: 0, body: Size2(1, 1), pads: [p1]),
            Component(reference: "U2", value: "", footprint: "T", position: Vec2(16, 5), rotation: 0, body: Size2(1, 1), pads: [p2])
        ]
        var events: [OpenRoutingProgressEvent] = []
        let report = OpenRoutingEngine.route(&d, options: .init(maxPasses: 2)) { events.append($0) }
        XCTAssertEqual(report.connections, 1)
        XCTAssertEqual(report.routed, 1, "简单两点连接应能布通：\(report.summary)")
        XCTAssertEqual(report.failed, 0)
        XCTAssertGreaterThan(d.tracks.count, 0)
        XCTAssertTrue(events.contains { $0.event == "stage_start" && $0.stage == "routing" })
        XCTAssertTrue(events.contains { $0.event == "pass_end" })
        XCTAssertTrue(events.contains { $0.event == "done" && $0.percent == 100.0 })
        // 进度事件 JSON 往返
        for e in events {
            let line = e.jsonLine
            let back = OpenRoutingProgressEvent.parse(line)
            XCTAssertNotNil(back, "无法解析进度事件：\(line)")
            XCTAssertEqual(back?.event, e.event)
            XCTAssertEqual(back?.unrouted, e.unrouted)
        }
        // 这条连接应已从飞线里消失
        XCTAssertEqual(d.airwires().count, 0)
    }
}
