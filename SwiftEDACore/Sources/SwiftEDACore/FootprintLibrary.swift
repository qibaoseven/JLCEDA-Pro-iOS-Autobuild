import Foundation

/// 焊盘模板（相对器件原点的偏移）。
public struct PadTemplate: Equatable, Sendable {
    public var number: String
    public var offset: Vec2
    public var size: Size2
    public var shape: PadShape
    public var isThroughHole: Bool
    public var drill: Double
    public var cornerRadius: Double

    public init(number: String, offset: Vec2, size: Size2, shape: PadShape, isThroughHole: Bool = false, drill: Double = 0, cornerRadius: Double = 0) {
        self.number = number
        self.offset = offset
        self.size = size
        self.shape = shape
        self.isThroughHole = isThroughHole
        self.drill = drill
        self.cornerRadius = cornerRadius
    }
}

/// 可在 App 内直接放置的器件模板。
public struct PartTemplate: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    /// 位号前缀，如 R / C / U / J / D
    public var referencePrefix: String
    public var defaultValue: String
    public var footprint: String
    /// 未旋转时的丝印本体尺寸
    public var body: Size2
    public var pads: [PadTemplate]

    public init(id: String, name: String, category: String, referencePrefix: String, defaultValue: String, footprint: String, body: Size2, pads: [PadTemplate]) {
        self.id = id
        self.name = name
        self.category = category
        self.referencePrefix = referencePrefix
        self.defaultValue = defaultValue
        self.footprint = footprint
        self.body = body
        self.pads = pads
    }

    public var padCount: Int { pads.count }
    public var isThroughHole: Bool { pads.contains { $0.isThroughHole } }
    public var mountLabel: String { isThroughHole ? "插件 THT" : "贴片 SMD" }

    public func rotatedBody(rotation: Double) -> Size2 {
        let steps = Int((rotation / 90).rounded())
        return steps % 2 == 0 ? body : body.swapped
    }

    /// 生成绝对坐标下的焊盘（尚未分配网络）。
    public func makePads(at position: Vec2, rotation: Double = 0) -> [Pad] {
        let swap = Int((rotation / 90).rounded()) % 2 != 0
        return pads.map { t in
            Pad(
                number: t.number,
                position: position + t.offset.rotated(byDegrees: rotation),
                size: swap ? t.size.swapped : t.size,
                shape: t.shape,
                isThroughHole: t.isThroughHole,
                drill: t.drill,
                cornerRadius: t.cornerRadius,
                netID: nil
            )
        }
    }
}

/// 内置基础封装库（单位为 mm，尺寸取常见 IPC 标称值）。
public enum FootprintLibrary {

    // MARK: SMD 被动器件

    public static let resistor0603 = PartTemplate(
        id: "R0603",
        name: "电阻 0603",
        category: "贴片无源",
        referencePrefix: "R",
        defaultValue: "10k",
        footprint: "R0603",
        body: Size2(1.7, 0.9),
        pads: [
            PadTemplate(number: "1", offset: Vec2(-0.8, 0), size: Size2(0.8, 0.9), shape: .rectangle),
            PadTemplate(number: "2", offset: Vec2(0.8, 0), size: Size2(0.8, 0.9), shape: .rectangle)
        ]
    )

    public static let capacitor0603 = PartTemplate(
        id: "C0603",
        name: "电容 0603",
        category: "贴片无源",
        referencePrefix: "C",
        defaultValue: "100nF",
        footprint: "C0603",
        body: Size2(1.7, 0.9),
        pads: [
            PadTemplate(number: "1", offset: Vec2(-0.8, 0), size: Size2(0.8, 0.9), shape: .rectangle),
            PadTemplate(number: "2", offset: Vec2(0.8, 0), size: Size2(0.8, 0.9), shape: .rectangle)
        ]
    )

    public static let led0805 = PartTemplate(
        id: "LED0805",
        name: "LED 0805",
        category: "贴片无源",
        referencePrefix: "D",
        defaultValue: "LED 红",
        footprint: "LED0805",
        body: Size2(2.1, 1.3),
        pads: [
            PadTemplate(number: "1", offset: Vec2(-0.95, 0), size: Size2(1.0, 1.25), shape: .rectangle),
            PadTemplate(number: "2", offset: Vec2(0.95, 0), size: Size2(1.0, 1.25), shape: .rectangle)
        ]
    )

    // MARK: SMD IC

    public static let soic8 = PartTemplate(
        id: "SOIC8",
        name: "SOIC-8",
        category: "贴片 IC",
        referencePrefix: "U",
        defaultValue: "SOIC-8",
        footprint: "SOIC-8_3.9x4.9mm_P1.27mm",
        body: Size2(3.9, 4.9),
        pads: [
            PadTemplate(number: "1", offset: Vec2(-2.7, -1.905), size: Size2(0.6, 1.55), shape: .rectangle),
            PadTemplate(number: "2", offset: Vec2(-2.7, -0.635), size: Size2(0.6, 1.55), shape: .rectangle),
            PadTemplate(number: "3", offset: Vec2(-2.7, 0.635), size: Size2(0.6, 1.55), shape: .rectangle),
            PadTemplate(number: "4", offset: Vec2(-2.7, 1.905), size: Size2(0.6, 1.55), shape: .rectangle),
            PadTemplate(number: "5", offset: Vec2(2.7, 1.905), size: Size2(0.6, 1.55), shape: .rectangle),
            PadTemplate(number: "6", offset: Vec2(2.7, 0.635), size: Size2(0.6, 1.55), shape: .rectangle),
            PadTemplate(number: "7", offset: Vec2(2.7, -0.635), size: Size2(0.6, 1.55), shape: .rectangle),
            PadTemplate(number: "8", offset: Vec2(2.7, -1.905), size: Size2(0.6, 1.55), shape: .rectangle)
        ]
    )

    // MARK: 插件器件

    public static let dip8 = PartTemplate(
        id: "DIP8",
        name: "DIP-8（NE555）",
        category: "插件 IC",
        referencePrefix: "U",
        defaultValue: "NE555",
        footprint: "DIP-8_W7.62mm",
        body: Size2(6.2, 9.4),
        pads: [
            PadTemplate(number: "1", offset: Vec2(-3.81, -3.81), size: Size2(1.6, 1.6), shape: .roundRect, isThroughHole: true, drill: 0.8, cornerRadius: 0.35),
            PadTemplate(number: "2", offset: Vec2(-3.81, -1.27), size: Size2(1.6, 1.6), shape: .roundRect, isThroughHole: true, drill: 0.8, cornerRadius: 0.35),
            PadTemplate(number: "3", offset: Vec2(-3.81, 1.27), size: Size2(1.6, 1.6), shape: .roundRect, isThroughHole: true, drill: 0.8, cornerRadius: 0.35),
            PadTemplate(number: "4", offset: Vec2(-3.81, 3.81), size: Size2(1.6, 1.6), shape: .roundRect, isThroughHole: true, drill: 0.8, cornerRadius: 0.35),
            PadTemplate(number: "5", offset: Vec2(3.81, 3.81), size: Size2(1.6, 1.6), shape: .roundRect, isThroughHole: true, drill: 0.8, cornerRadius: 0.35),
            PadTemplate(number: "6", offset: Vec2(3.81, 1.27), size: Size2(1.6, 1.6), shape: .roundRect, isThroughHole: true, drill: 0.8, cornerRadius: 0.35),
            PadTemplate(number: "7", offset: Vec2(3.81, -1.27), size: Size2(1.6, 1.6), shape: .roundRect, isThroughHole: true, drill: 0.8, cornerRadius: 0.35),
            PadTemplate(number: "8", offset: Vec2(3.81, -3.81), size: Size2(1.6, 1.6), shape: .roundRect, isThroughHole: true, drill: 0.8, cornerRadius: 0.35)
        ]
    )

    public static let axialResistor = PartTemplate(
        id: "AXIAL-R",
        name: "插件电阻（轴向）",
        category: "插件无源",
        referencePrefix: "R",
        defaultValue: "10k",
        footprint: "R_Axial_DIN0207_P7.62mm",
        body: Size2(6.2, 2.4),
        pads: [
            // 旋转 90° 后：1 号焊盘在下方，2 号焊盘在上方
            PadTemplate(number: "1", offset: Vec2(3.81, 0), size: Size2(1.6, 1.6), shape: .circle, isThroughHole: true, drill: 0.8),
            PadTemplate(number: "2", offset: Vec2(-3.81, 0), size: Size2(1.6, 1.6), shape: .circle, isThroughHole: true, drill: 0.8)
        ]
    )

    public static let radialCapacitor = PartTemplate(
        id: "CAP-RADIAL",
        name: "直插电容（径向）",
        category: "插件无源",
        referencePrefix: "C",
        defaultValue: "10uF",
        footprint: "CP_Radial_D5.0mm_P2.54mm",
        body: Size2(4.4, 2.6),
        pads: [
            // 旋转 90° 后：1 号焊盘在下方（正极），2 号焊盘在上方
            PadTemplate(number: "1", offset: Vec2(1.27, 0), size: Size2(1.6, 1.6), shape: .circle, isThroughHole: true, drill: 0.8),
            PadTemplate(number: "2", offset: Vec2(-1.27, 0), size: Size2(1.6, 1.6), shape: .circle, isThroughHole: true, drill: 0.8)
        ]
    )

    public static let ledTHT = PartTemplate(
        id: "LED-THT5",
        name: "直插 LED 5mm",
        category: "插件无源",
        referencePrefix: "D",
        defaultValue: "LED 红",
        footprint: "LED_D5.0mm_P2.54mm",
        body: Size2(5.0, 5.0),
        pads: [
            // 1 = 阳极（+），2 = 阴极（-）
            PadTemplate(number: "1", offset: Vec2(1.27, 0), size: Size2(1.8, 1.8), shape: .circle, isThroughHole: true, drill: 0.9),
            PadTemplate(number: "2", offset: Vec2(-1.27, 0), size: Size2(1.8, 1.8), shape: .circle, isThroughHole: true, drill: 0.9)
        ]
    )

    public static let pinHeader1x4 = PartTemplate(
        id: "HDR-1X4",
        name: "排针 1×4（2.54mm）",
        category: "接插件",
        referencePrefix: "J",
        defaultValue: "PinHeader_1x04",
        footprint: "PinHeader_1x04_P2.54mm",
        body: Size2(10.4, 2.6),
        pads: (0..<4).map { i in
            PadTemplate(
                number: "\(i + 1)",
                offset: Vec2(-3.81 + Double(i) * 2.54, 0),
                size: Size2(1.7, 1.7),
                shape: .circle,
                isThroughHole: true,
                drill: 1.0
            )
        }
    )

    public static let powerHeader2P = PartTemplate(
        id: "PWR-2P",
        name: "电源接线端子 2P",
        category: "接插件",
        referencePrefix: "J",
        defaultValue: "PWR 2P",
        footprint: "TerminalBlock_P5.08mm_1x02",
        body: Size2(4.6, 3.0),
        pads: [
            PadTemplate(number: "1", offset: Vec2(0, -2.54), size: Size2(2.0, 2.0), shape: .circle, isThroughHole: true, drill: 1.1),
            PadTemplate(number: "2", offset: Vec2(0, 2.54), size: Size2(2.0, 2.0), shape: .circle, isThroughHole: true, drill: 1.1)
        ]
    )

    public static let all: [PartTemplate] = [
        resistor0603,
        capacitor0603,
        led0805,
        soic8,
        dip8,
        axialResistor,
        radialCapacitor,
        ledTHT,
        pinHeader1x4,
        powerHeader2P
    ]

    public static let categories: [String] = ["贴片无源", "贴片 IC", "插件 IC", "插件无源", "接插件"]

    /// 用户自定义封装（0.5）：由 App 启动时从 Documents/Footprints.json 载入并注册。
    public static var userTemplates: [PartTemplate] = []

    /// 全部模板（内置 + 用户）。
    public static var allIncludingUser: [PartTemplate] { all + userTemplates }

    public static func template(id: String) -> PartTemplate? {
        all.first { $0.id == id } ?? userTemplates.first { $0.id == id }
    }

    public static func templates(in category: String) -> [PartTemplate] {
        allIncludingUser.filter { $0.category == category }
    }

    /// 注册（或覆盖同 id）一个用户封装。
    public static func registerUser(_ template: PartTemplate) {
        if let i = userTemplates.firstIndex(where: { $0.id == template.id }) {
            userTemplates[i] = template
        } else {
            userTemplates.append(template)
        }
    }

    /// 删除用户封装。
    public static func removeUser(id: String) {
        userTemplates.removeAll { $0.id == id }
    }

    /// 用 JSON 批量导入用户封装，返回导入数量。
    @discardableResult
    public static func importUserJSON(_ data: Data) -> Int {
        let list = FootprintJSON.decodeList(data)
        for t in list { registerUser(t) }
        return list.count
    }

    /// 导出现有全部用户封装为 JSON。
    public static func exportUserJSON() -> Data {
        FootprintJSON.encodeList(userTemplates)
    }
}