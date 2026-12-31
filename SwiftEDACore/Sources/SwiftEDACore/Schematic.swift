import Foundation

// MARK: - 原理图模型

/// 原理图符号引脚（offset 相对符号原点，单位 mm；左侧引脚 x 为负，右侧为正）。
public struct SchematicPin: Codable, Equatable, Hashable, Sendable {
    public var number: String
    public var offset: Vec2

    public init(number: String, offset: Vec2) {
        self.number = number
        self.offset = offset
    }
}

/// 原理图符号实例。
public struct SchematicSymbol: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var reference: String
    public var value: String
    public var footprint: String
    /// 对应的 PartTemplate.id（用于同步时在 PCB 上补建器件）。
    public var libraryID: String
    /// 器件类型前缀（R / C / U / J / D），用于显示。
    public var prefix: String
    public var position: Vec2
    public var body: Size2
    public var pins: [SchematicPin]

    public init(
        id: UUID = UUID(),
        reference: String,
        value: String = "",
        footprint: String = "",
        libraryID: String = "",
        prefix: String = "U",
        position: Vec2,
        body: Size2 = Size2(7.62, 7.62),
        pins: [SchematicPin] = []
    ) {
        self.id = id
        self.reference = reference
        self.value = value
        self.footprint = footprint
        self.libraryID = libraryID
        self.prefix = prefix
        self.position = position
        self.body = body
        self.pins = pins
    }

    public func pinPosition(_ number: String) -> Vec2? {
        pins.first(where: { $0.number == number }).map { position + $0.offset }
    }

    public var pinPositions: [(number: String, position: Vec2)] {
        pins.map { ($0.number, position + $0.offset) }
    }

    public var bodyBox: Box { Box(center: position, size: body) }
}

/// 原理图导线（两引脚之间的一段直线，端点可落在引脚或其它导线上形成 T 型连接）。
public struct SchematicWire: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var start: Vec2
    public var end: Vec2

    public init(id: UUID = UUID(), start: Vec2, end: Vec2) {
        self.id = id
        self.start = start
        self.end = end
    }
}

/// 网络标签：放在引脚或导线上，用于命名网络并显式连接同名网络。
public struct SchematicNetLabel: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var position: Vec2

    public init(id: UUID = UUID(), name: String, position: Vec2) {
        self.id = id
        self.name = name
        self.position = position
    }
}

/// 原理图（0.3）。
public struct Schematic: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var symbols: [SchematicSymbol]
    public var wires: [SchematicWire]
    public var labels: [SchematicNetLabel]

    public init(formatVersion: Int = 1, symbols: [SchematicSymbol] = [], wires: [SchematicWire] = [], labels: [SchematicNetLabel] = []) {
        self.formatVersion = formatVersion
        self.symbols = symbols
        self.wires = wires
        self.labels = labels
    }

    public func symbol(withID id: UUID) -> SchematicSymbol? { symbols.first(where: { $0.id == id }) }
    public func symbol(withReference ref: String) -> SchematicSymbol? { symbols.first(where: { $0.reference == ref }) }
}

/// 原理图符号库：为每种封装模板生成通用矩形符号（2 脚水平排列，多脚左右两侧排列）。
public enum SymbolLibrary {

    public static func pins(forPadNumbers numbers: [String]) -> (pins: [SchematicPin], body: Size2) {
        let count = numbers.count
        if count <= 2 {
            let body = Size2(7.62, 3.81)
            let pins = numbers.enumerated().map { (i, n) in
                SchematicPin(number: n, offset: Vec2(i == 0 ? -body.width / 2 : body.width / 2, 0))
            }
            return (pins, body)
        }
        let leftCount = (count + 1) / 2
        let rightCount = count - leftCount
        let rows = max(leftCount, rightCount)
        let span = Double(rows - 1) * 2.54
        let bodyH = max(span + 5.08, 7.62)
        let body = Size2(7.62, bodyH)
        var pins: [SchematicPin] = []
        // 左侧：1..leftCount 从上到下；右侧：leftCount+1..count 从下到上（DIP 风格）
        for i in 0..<leftCount {
            let y = -span / 2 + Double(i) * 2.54
            pins.append(SchematicPin(number: numbers[i], offset: Vec2(-body.width / 2, y)))
        }
        for i in 0..<rightCount {
            let y = span / 2 - Double(i) * 2.54
            pins.append(SchematicPin(number: numbers[leftCount + i], offset: Vec2(body.width / 2, y)))
        }
        return (pins, body)
    }

    public static func symbol(for template: PartTemplate, reference: String, value: String? = nil, at position: Vec2) -> SchematicSymbol {
        let nums = template.pads.map { $0.number }
        let layout = pins(forPadNumbers: nums)
        return SchematicSymbol(
            reference: reference,
            value: value ?? template.defaultValue,
            footprint: template.footprint,
            libraryID: template.id,
            prefix: template.referencePrefix,
            position: position,
            body: layout.body,
            pins: layout.pins
        )
    }

    public static func template(for symbol: SchematicSymbol) -> PartTemplate? {
        if let t = FootprintLibrary.template(id: symbol.libraryID) { return t }
        return FootprintLibrary.all.first(where: { $0.footprint == symbol.footprint && $0.padCount == symbol.pins.count })
    }
}

// MARK: - 网表 / 同步 / ERC

public struct SchematicPinRef: Equatable, Hashable, Sendable {
    public var symbolID: UUID
    public var reference: String
    public var pinNumber: String

    public init(symbolID: UUID, reference: String, pinNumber: String) {
        self.symbolID = symbolID
        self.reference = reference
        self.pinNumber = pinNumber
    }
}

public struct SchematicNet: Equatable, Sendable {
    /// 显式网络标签名（没有标签时为 nil）。
    public var label: String?
    public var pins: [SchematicPinRef]
    public var isNamed: Bool { label != nil }
}

public struct SchematicSyncReport: Equatable, Sendable {
    public var addedComponents: [String] = []
    public var updatedPads: Int = 0
    public var createdNets: [String] = []
    public var missingFootprints: [String] = []
    public var designOnlyComponents: [String] = []
    public var valueChanges: [String] = []

    public init() {}
}

public struct ERCIssue: Identifiable, Equatable, Sendable {
    public enum Severity: String, Sendable {
        case error, warning

        public var title: String { self == .error ? "错误" : "警告" }
    }

    public enum Kind: String, Sendable {
        case unconnectedPin
        case singlePinNet
        case duplicateReference
        case missingValue
        case floatingWire
        case isolatedSymbol

        public var title: String {
            switch self {
            case .unconnectedPin: return "引脚未连接"
            case .singlePinNet: return "单引脚网络"
            case .duplicateReference: return "位号重复"
            case .missingValue: return "缺少参数值"
            case .floatingWire: return "悬空导线"
            case .isolatedSymbol: return "器件未连接"
            }
        }
    }

    public let id: UUID
    public let kind: Kind
    public let severity: Severity
    public let message: String
    public let location: Vec2

    public init(id: UUID = UUID(), kind: Kind, severity: Severity, message: String, location: Vec2) {
        self.id = id
        self.kind = kind
        self.severity = severity
        self.message = message
        self.location = location
    }
}

public enum SchematicEngine {

    static let touchTolerance = 0.15

    // MARK: 并查集

    struct UnionFind {
        var parent: [String: String] = [:]
        mutating func add(_ x: String) { if parent[x] == nil { parent[x] = x } }
        mutating func find(_ x: String) -> String {
            guard let p = parent[x] else { parent[x] = x; return x }
            if p == x { return x }
            let r = find(p)
            parent[x] = r
            return r
        }
        mutating func union(_ a: String, _ b: String) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[ra] = rb }
        }
    }

    static func key(_ p: Vec2) -> String {
        "W:\(Int((p.x * 100).rounded())):\(Int((p.y * 100).rounded()))"
    }

    static func samePoint(_ a: Vec2, _ b: Vec2) -> Bool {
        a.distance(to: b) <= touchTolerance
    }

    /// 计算原理图连接关系（基于端点接触与 T 型搭接；同名网络标签互通）。
    public static func netlist(_ schematic: Schematic) -> [SchematicNet] {
        var uf = UnionFind()
        var pinNodes: [(node: String, ref: SchematicPinRef, position: Vec2)] = []
        for s in schematic.symbols {
            for p in s.pins {
                let node = "P:\(s.id.uuidString):\(p.number)"
                uf.add(node)
                pinNodes.append((node, SchematicPinRef(symbolID: s.id, reference: s.reference, pinNumber: p.number), s.position + p.offset))
            }
        }
        for w in schematic.wires {
            uf.add(key(w.start)); uf.add(key(w.end))
            uf.union(key(w.start), key(w.end))
        }
        for l in schematic.labels {
            uf.add(key(l.position))
            uf.add("L:\(l.name)")
            uf.union(key(l.position), "L:\(l.name)")
        }
        // 导线端点 ↔ 引脚 / 其它导线
        for w in schematic.wires {
            for pt in [w.start, w.end] {
                for p in pinNodes where samePoint(pt, p.position) {
                    uf.union(key(pt), p.node)
                }
                for other in schematic.wires where other.id != w.id {
                    if Geometry.pointSegmentDistance(pt, other.start, other.end).distance <= touchTolerance {
                        uf.add(key(other.start)); uf.add(key(other.end))
                        uf.union(key(pt), key(other.start))
                    }
                }
                for l in schematic.labels where samePoint(pt, l.position) {
                    uf.union(key(pt), "L:\(l.name)")
                }
            }
        }
        // 引脚 ↔ 引脚直接贴合 / 标签贴在引脚上
        for i in pinNodes.indices {
            for j in pinNodes.indices where j > i {
                if samePoint(pinNodes[i].position, pinNodes[j].position) {
                    uf.union(pinNodes[i].node, pinNodes[j].node)
                }
            }
            for l in schematic.labels where samePoint(pinNodes[i].position, l.position) {
                uf.union(pinNodes[i].node, "L:\(l.name)")
            }
        }
        // 标签位置落在导线上
        for l in schematic.labels {
            for w in schematic.wires where Geometry.pointSegmentDistance(l.position, w.start, w.end).distance <= touchTolerance {
                uf.add(key(w.start)); uf.add(key(w.end))
                uf.union(key(w.start), "L:\(l.name)")
            }
        }

        // 归组
        var groups: [String: (pins: [SchematicPinRef], labels: [String])] = [:]
        for p in pinNodes {
            let root = uf.find(p.node)
            var g = groups[root] ?? ([], [])
            if !g.pins.contains(where: { $0.symbolID == p.ref.symbolID && $0.pinNumber == p.ref.pinNumber }) {
                g.pins.append(p.ref)
            }
            groups[root] = g
        }
        for l in schematic.labels {
            let root = uf.find("L:\(l.name)")
            var g = groups[root] ?? ([], [])
            if !g.labels.contains(l.name) { g.labels.append(l.name) }
            groups[root] = g
        }
        var nets: [SchematicNet] = []
        for (_, g) in groups where !g.pins.isEmpty {
            nets.append(SchematicNet(label: g.labels.first, pins: g.pins.sorted { ($0.reference, $0.pinNumber) < ($1.reference, $1.pinNumber) }))
        }
        nets.sort { a, b in
            let ka = "\(a.label ?? "~")\(a.pins.first?.reference ?? "")"
            let kb = "\(b.label ?? "~")\(b.pins.first?.reference ?? "")"
            return ka < kb
        }
        return nets
    }

    /// 从 PCB 生成初始原理图：每个器件一个符号，排成网格，引脚悬空待连线。
    public static func generated(from design: Design) -> Schematic {
        var schematic = Schematic()
        let perRow = 6
        let dx = 22.0, dy = 26.0
        for (i, c) in design.components.enumerated() {
            let col = i % perRow
            let row = i / perRow
            let pos = Vec2(20 + Double(col) * dx, 20 + Double(row) * dy)
            if let tpl = FootprintLibrary.all.first(where: { $0.footprint == c.footprint && $0.padCount == c.pads.count }) {
                var sym = SymbolLibrary.symbol(for: tpl, reference: c.reference, value: c.value, at: pos)
                // 用 PCB 实际焊盘号覆盖（保持编号一致）
                let nums = c.pads.map { $0.number }
                let layout = SymbolLibrary.pins(forPadNumbers: nums)
                sym.pins = layout.pins
                sym.body = layout.body
                schematic.symbols.append(sym)
            } else {
                let layout = SymbolLibrary.pins(forPadNumbers: c.pads.map { $0.number })
                schematic.symbols.append(SchematicSymbol(
                    reference: c.reference, value: c.value, footprint: c.footprint,
                    libraryID: "", prefix: Design.referencePrefix(of: c.reference),
                    position: pos, body: layout.body, pins: layout.pins
                ))
            }
        }

        // 0.4：按 PCB 已有网络（焊盘 netID，含走线/过孔连通后的网络）反推连接，自动生成导线与网络标签
        let netNameByID = Dictionary(uniqueKeysWithValues: design.nets.map { ($0.id, $0.name) })
        var netPins: [UUID: [(symbol: Int, pin: String, position: Vec2)]] = [:]
        for (i, c) in design.components.enumerated() where i < schematic.symbols.count {
            let sym = schematic.symbols[i]
            for p in c.pads {
                guard let netID = p.netID, let pos = sym.pinPosition(p.number) else { continue }
                netPins[netID, default: []].append((i, p.number, pos))
            }
        }
        for (netID, pins) in netPins.sorted(by: { (netNameByID[$0.key] ?? "") < (netNameByID[$1.key] ?? "") }) where pins.count >= 2 {
            let anchor = pins[0]
            for k in 1..<pins.count {
                let other = pins[k]
                schematic.wires.append(SchematicWire(start: anchor.position, end: other.position))
            }
            if let name = netNameByID[netID], !name.isEmpty, !name.hasPrefix("$") && name != "GND" {
                let mid = Vec2((anchor.position.x + pins[1].position.x) / 2, (anchor.position.y + pins[1].position.y) / 2)
                schematic.labels.append(SchematicNetLabel(name: name, position: mid))
            }
        }
        return schematic
    }

    /// 原理图 → PCB 同步：按网表为 PCB 焊盘分配网络；为 PCB 缺失的符号补建器件；更新参数值。
    @discardableResult
    public static func sync(schematic: Schematic, into design: inout Design) -> SchematicSyncReport {
        var report = SchematicSyncReport()
        let nets = netlist(schematic)

        // 1) 补建缺失器件
        for s in schematic.symbols {
            if design.components.contains(where: { $0.reference == s.reference }) { continue }
            guard let tpl = SymbolLibrary.template(for: s) else {
                report.missingFootprints.append(s.reference)
                continue
            }
            // 放在板框内的空位（按符号顺序简单排布）
            let idx = design.components.count
            let pos = Vec2(12 + Double(idx % 5) * 12, 12 + Double(idx / 5) * 10)
            let id = design.place(template: tpl, at: pos, rotation: 0, autoNets: false)
            if let i = design.componentIndex(withID: id) {
                design.components[i].reference = s.reference
                design.components[i].value = s.value
            }
            report.addedComponents.append(s.reference)
        }
        // 2) 同步参数值
        for s in schematic.symbols {
            guard let i = design.componentIndex(reference: s.reference) else { continue }
            if !s.value.isEmpty && design.components[i].value != s.value {
                design.components[i].value = s.value
                report.valueChanges.append(s.reference)
            }
        }
        // 3) 分配网络
        var serial = 1
        func nextName() -> String {
            while true {
                let name = "N$\(serial)"
                serial += 1
                if design.net(withName: name) == nil { return name }
            }
        }
        for net in nets where net.pins.count >= 1 {
            // 确定网络 ID
            var netID: UUID?
            if let label = net.label, !label.isEmpty {
                if let existing = design.net(withName: label) {
                    netID = existing.id
                } else {
                    let n = Net(name: label)
                    design.nets.append(n)
                    report.createdNets.append(label)
                    netID = n.id
                }
            } else {
                var existingIDs = Set<UUID>()
                for p in net.pins {
                    if let c = design.component(reference: p.reference), let pad = c.pad(number: p.pinNumber), let nid = pad.netID {
                        existingIDs.insert(nid)
                    }
                }
                if existingIDs.count == 1 {
                    netID = existingIDs.first
                } else if net.pins.count >= 2 {
                    let name = nextName()
                    let n = Net(name: name)
                    design.nets.append(n)
                    report.createdNets.append(name)
                    netID = n.id
                }
            }
            guard let nid = netID else { continue }
            for p in net.pins {
                guard let ci = design.componentIndex(reference: p.reference),
                      let pi = design.components[ci].pads.firstIndex(where: { $0.number == p.pinNumber }) else { continue }
                if design.components[ci].pads[pi].netID != nid {
                    design.components[ci].pads[pi].netID = nid
                    report.updatedPads += 1
                }
            }
        }
        // 4) 仅 PCB 存在的器件
        let symRefs = Set(schematic.symbols.map { $0.reference })
        report.designOnlyComponents = design.components.map { $0.reference }.filter { !symRefs.contains($0) }
        return report
    }

    /// 电气规则检查（ERC）。
    public static func runERC(_ schematic: Schematic, rules: ERCRuleSet = ERCRuleSet()) -> [ERCIssue] {
        var issues: [ERCIssue] = []
        // 位号重复
        var seen: [String: Int] = [:]
        for s in schematic.symbols { seen[s.reference, default: 0] += 1 }
        for (ref, count) in (rules.checkDuplicateReferences ? seen.sorted(by: { $0.key < $1.key }) : []) where count > 1 {
            let loc = schematic.symbols.first(where: { $0.reference == ref })?.position ?? .zero
            issues.append(ERCIssue(kind: .duplicateReference, severity: .error, message: "位号 \(ref) 重复出现 \(count) 次", location: loc))
        }
        // 缺少参数值
        for s in schematic.symbols where rules.checkMissingValues && s.value.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(ERCIssue(kind: .missingValue, severity: .warning, message: "\(s.reference) 缺少参数值", location: s.position))
        }

        let nets = netlist(schematic)
        var connectedPins = Set<String>()
        for net in nets {
            if net.pins.count >= 2 {
                for p in net.pins { connectedPins.insert("\(p.symbolID.uuidString):\(p.pinNumber)") }
            } else if let p = net.pins.first {
                // 单引脚但带有显式网络标签（例如接到了板外接口 / 测试点）：给出警告而不是错误
                if let label = net.label, rules.checkSinglePinNets {
                    let pos = schematic.symbol(withID: p.symbolID)?.pinPosition(p.pinNumber) ?? .zero
                    issues.append(ERCIssue(kind: .singlePinNet, severity: .warning, message: "\(label) 网络只有 1 个引脚（\(p.reference).\(p.pinNumber)）", location: pos))
                }
            }
        }
        // 引脚未连接
        for s in schematic.symbols {
            for p in s.pins {
                let k = "\(s.id.uuidString):\(p.number)"
                if !connectedPins.contains(k) && rules.checkUnconnectedPins {
                    issues.append(ERCIssue(kind: .unconnectedPin, severity: .error, message: "\(s.reference).\(p.number) 引脚未连接", location: s.position + p.offset))
                }
            }
        }
        // 悬空导线（不接触任何引脚）
        let allPins = schematic.symbols.flatMap { $0.pinPositions }
        for w in (rules.checkFloatingWires ? schematic.wires : []) {
            let touchesPin = allPins.contains { Geometry.pointSegmentDistance($0.position, w.start, w.end).distance <= touchTolerance }
            if !touchesPin {
                let touchesOther = schematic.wires.contains { other in
                    other.id != w.id && (Geometry.pointSegmentDistance(other.start, w.start, w.end).distance <= touchTolerance || Geometry.pointSegmentDistance(other.end, w.start, w.end).distance <= touchTolerance)
                }
                if !touchesOther {
                    issues.append(ERCIssue(kind: .floatingWire, severity: .warning, message: "存在一段悬空导线（未连接到任何引脚）", location: (w.start + w.end) / 2))
                }
            }
        }
        return issues
    }
}

extension Design {
    /// 按位号查找器件下标。
    public func componentIndex(reference: String) -> Int? {
        components.firstIndex(where: { $0.reference == reference })
    }

    /// 按位号查找器件。
    public func component(reference: String) -> Component? {
        components.first(where: { $0.reference == reference })
    }
}