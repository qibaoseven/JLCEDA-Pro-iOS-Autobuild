import Foundation

/// 内置示例工程。
public enum SampleDesigns {

    /// 空白圆角矩形板。
    public static func blank(name: String = "空白板", width: Double = 60, height: Double = 40) -> Design {
        Design(
            name: name,
            board: BoardShape(width: width, height: height, cornerRadius: 2),
            rules: DesignRules()
        )
    }

    /// 示例：NE555 无稳态多谐振荡器 LED 闪烁灯。
    ///
    /// 双面板、全插件、已布通：
    /// - 顶层（红）：VCC 干线、信号走线
    /// - 底层（蓝）：GND 地母线、VCC→RESET 跨接
    /// - 3 个过孔切换层
    public static func blinky555() -> Design {
        var design = Design(
            name: "NE555 闪烁灯",
            board: BoardShape(width: 60, height: 42, cornerRadius: 2.5),
            rules: DesignRules(trackWidth: 0.3, clearance: 0.2, edgeClearance: 0.25, viaDiameter: 0.7, viaDrill: 0.35, grid: 0.5, minTrackWidth: 0.15, minDrill: 0.2)
        )

        let netNames = ["VCC", "GND", "N$1", "DIS", "OUT", "CTRL", "LED_A"]
        for n in netNames { design.nets.append(Net(name: n)) }

        func netID(_ name: String) -> UUID {
            if let existing = design.nets.first(where: { $0.name == name }) { return existing.id }
            let net = Net(name: name)
            design.nets.append(net)
            return net.id
        }

        func addPart(_ template: PartTemplate, reference: String, value: String? = nil, at position: Vec2, rotation: Double = 0, padNets: [String: String]) {
            var pads = template.makePads(at: position, rotation: rotation)
            for i in pads.indices {
                if let name = padNets[pads[i].number] {
                    pads[i].netID = netID(name)
                }
            }
            let comp = Component(
                reference: reference,
                value: value ?? template.defaultValue,
                footprint: template.footprint,
                position: position,
                rotation: normalizeAngle(rotation),
                body: template.rotatedBody(rotation: rotation),
                pads: pads
            )
            design.addComponent(comp)
        }

        // MARK: 器件布局

        // 电源端子：1 = VCC，2 = GND
        addPart(FootprintLibrary.powerHeader2P, reference: "J1", value: "VCC / GND", at: Vec2(7.5, 10.0), padNets: ["1": "VCC", "2": "GND"])

        // NE555（DIP-8）
        addPart(
            FootprintLibrary.dip8, reference: "U1", at: Vec2(30, 21),
            padNets: ["1": "GND", "2": "N$1", "3": "OUT", "4": "VCC", "5": "CTRL", "6": "N$1", "7": "DIS", "8": "VCC"]
        )

        // R1: VCC → DIS（10k）
        addPart(FootprintLibrary.axialResistor, reference: "R1", value: "10k", at: Vec2(42, 14.79), rotation: 90, padNets: ["1": "DIS", "2": "VCC"])
        // R2: DIS → THRES（68k）
        addPart(FootprintLibrary.axialResistor, reference: "R2", value: "68k", at: Vec2(47, 22.41), rotation: 90, padNets: ["1": "N$1", "2": "DIS"])
        // R3: OUT → LED 阳极（330Ω）
        addPart(FootprintLibrary.axialResistor, reference: "R3", value: "330Ω", at: Vec2(17, 24.5), rotation: 90, padNets: ["1": "LED_A", "2": "OUT"])
        // D1: LED，1 = 阳极（右），2 = 阴极（左）
        addPart(FootprintLibrary.ledTHT, reference: "D1", value: "LED 红", at: Vec2(11.5, 29.5), padNets: ["1": "LED_A", "2": "GND"])
        // C1: 定时电容 10uF（1 = GND，2 = THRES）
        addPart(FootprintLibrary.radialCapacitor, reference: "C1", value: "10uF", at: Vec2(44, 31.5), rotation: 90, padNets: ["1": "GND", "2": "N$1"])
        // C2: 控制电压滤波电容 10nF（1 = GND，2 = CTRL）
        addPart(FootprintLibrary.radialCapacitor, reference: "C2", value: "10nF", at: Vec2(38.5, 31.0), rotation: 90, padNets: ["1": "GND", "2": "CTRL"])

        // MARK: 走线

        func route(_ net: String, _ layer: LayerID, _ width: Double, _ points: [Vec2]) {
            let id = netID(net)
            for seg in RouteEngine.segments(of: points) {
                design.addTrack(from: seg.start, to: seg.end, layer: layer, width: width, netID: id)
            }
        }

        // --- 顶层 VCC（0.4mm）：J1.1 → 顶部干线 → R1 上端 / U1.8
        route("VCC", .topCopper, 0.4, [Vec2(7.5, 7.46), Vec2(7.5, 4.5), Vec2(42, 4.5), Vec2(42, 10.98)])
        route("VCC", .topCopper, 0.4, [Vec2(33.81, 4.5), Vec2(33.81, 17.19)])

        // --- 底层 VCC（0.4mm）：过孔 → 绕到左侧 → U1.4 RESET
        route("VCC", .bottomCopper, 0.4, [Vec2(33.81, 11.0), Vec2(24.0, 11.0), Vec2(24.0, 27.5), Vec2(26.19, 27.5), Vec2(26.19, 24.81)])
        design.addVia(at: Vec2(33.81, 11.0), diameter: 0.7, drill: 0.35, netID: netID("VCC"))

        // --- 顶层 GND（0.4mm）：J1.2 → U1.1；D1 阴极 → 过孔
        route("GND", .topCopper, 0.4, [Vec2(7.5, 12.54), Vec2(7.5, 17.19), Vec2(26.19, 17.19)])
        route("GND", .topCopper, 0.4, [Vec2(10.23, 29.5), Vec2(7.5, 29.5)])

        // --- 底层 GND（0.4mm）：地母线
        route("GND", .bottomCopper, 0.4, [Vec2(7.5, 17.19), Vec2(7.5, 37.0), Vec2(44.0, 37.0), Vec2(44.0, 32.77)])
        route("GND", .bottomCopper, 0.4, [Vec2(38.5, 37.0), Vec2(38.5, 32.27)])
        design.addVia(at: Vec2(7.5, 17.19), diameter: 0.7, drill: 0.35, netID: netID("GND"))
        design.addVia(at: Vec2(7.5, 29.5), diameter: 0.7, drill: 0.35, netID: netID("GND"))

        // --- 顶层信号线（0.3mm）
        // TRIG/THRES：U1.2 → U1.6
        route("N$1", .topCopper, 0.3, [Vec2(26.19, 19.73), Vec2(28.73, 22.27), Vec2(33.81, 22.27)])
        // THRES：U1.6 → C1 上端
        route("N$1", .topCopper, 0.3, [Vec2(33.81, 22.27), Vec2(36.04, 22.27), Vec2(44.0, 30.23)])
        // R2 下端 → C1 上端
        route("N$1", .topCopper, 0.3, [Vec2(47, 26.22), Vec2(44, 29.22), Vec2(44, 30.23)])
        // DIS：U1.7 → R1 下端 → R2 上端
        route("DIS", .topCopper, 0.3, [Vec2(33.81, 19.73), Vec2(33.81, 18.6), Vec2(47, 18.6)])
        // OUT：U1.3 → R3 上端
        route("OUT", .topCopper, 0.3, [Vec2(26.19, 22.27), Vec2(24.61, 20.69), Vec2(17, 20.69)])
        // CTRL：U1.5 → C2 上端
        route("CTRL", .topCopper, 0.3, [Vec2(33.81, 24.81), Vec2(35.5, 24.81), Vec2(38.5, 27.81), Vec2(38.5, 29.73)])
        // LED_A：R3 下端 → D1 阳极
        route("LED_A", .topCopper, 0.3, [Vec2(17, 28.31), Vec2(15.81, 29.5), Vec2(12.77, 29.5)])

        let now = Date()
        design.createdAt = now
        design.modifiedAt = now
        return design
    }

    /// App 新建工程时可选的内置模板。
    public static let templates: [(id: String, title: String, subtitle: String, make: () -> Design)] = [
        ("blinky555", "NE555 闪烁灯", "双面板 · 全插件 · 已布通", { SampleDesigns.blinky555() }),
        ("blank60x40", "空白板 60×40", "从零开始放置器件", { SampleDesigns.blank(name: "空白板", width: 60, height: 40) }),
        ("blank80x60", "空白板 80×60", "更大的布局空间", { SampleDesigns.blank(name: "空白板", width: 80, height: 60) })
    ]
}