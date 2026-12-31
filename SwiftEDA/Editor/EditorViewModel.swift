import Foundation
import SwiftUI
import SwiftEDACore

/// 自动识别的差分对候选。
struct DiffPairCandidate: Identifiable {
    let netA: Net
    let netB: Net
    var id: String { netA.id.uuidString + "|" + netB.id.uuidString }
}

/// 编辑器状态机：持有文档、视口、工具与撤销栈，供 SwiftUI 视图与画布 UIView 共同读写。
@MainActor
final class EditorViewModel: ObservableObject {

    // MARK: Document

    @Published var design: Design
    let url: URL?
    @Published var isDirty = false
    @Published var lastSavedAt: Date?

    // MARK: Tools & panels

    @Published var tool: EditorTool = .select
    @Published var activeLayer: LayerID = .topCopper
    @Published var layerVisibility: [LayerID: Bool] = Dictionary(uniqueKeysWithValues: LayerID.allCases.map { ($0, true) })
    @Published var selection: Selection?
    /// 多选（框选工具 / AI 批量操作）选中的器件 ID 集合。
    @Published var multiSelection: Set<UUID> = []
    /// 框选 / 铺铜 / 禁止区域拖拽中的矩形（板坐标 mm）。
    @Published var marqueeRect: Box?
    /// 内部剪贴板（复制 / 粘贴器件）。
    @Published var clipboard = ComponentClipboard()
    /// 差分对布线工具选择的两条网络。
    @Published var diffPairNetA: UUID?
    @Published var diffPairNetB: UUID?
    /// 自动布线进行中标记与最近一次报告。
    @Published var isAutorouting = false
    @Published var autorouteProgress: String?
    @Published var lastAutorouteReport: String?
    /// 铺铜填充线间距（0 = 实心）。
    @Published var pourHatchSpacing: Double = 0

    // MARK: Canvas state

    @Published var viewport = Viewport(center: Vec2(30, 20), pointsPerMM: 12)
    @Published var viewSize = Vec2(1000, 700)
    @Published var showGrid = true
    @Published var showRatsnest = true
    @Published var showDRC = true
    @Published var routingMode: RoutingMode = .angle45
    @Published var routeWidth: Double = 0.3
    @Published var pendingTemplateID: String?
    @Published var draftRoute: DraftRoute?
    @Published var measureDraft: Measurement?
    @Published var measurement: Measurement?
    @Published var hoverWorld: Vec2?
    @Published var cursorWorld: Vec2?

    // MARK: 0.5 新增状态
    /// 高亮同网络（选中焊盘/走线/过孔或右键菜单触发）
    @Published var highlightNetID: UUID?
    /// 板框顶点编辑模式（拖顶点改形 / 点边插顶点）
    @Published var editingBoardOutline = false
    @Published var showVersionHistory = false
    @Published var showStackupEditor = false
    @Published var showRulesEditor = false
    @Published var showPanelize = false
    @Published var showFootprintEditor = false
    private var boardVertexBaseline: Design?

    /// 批注模式是否允许手指绘制（关闭时仅 Apple Pencil 可写，手指只负责平移/缩放）。
    @Published var allowFingerAnnotation: Bool {
        didSet { UserDefaults.standard.set(allowFingerAnnotation, forKey: EditorViewModel.fingerAnnotationKey) }
    }
    /// Apple Pencil Pro 轻捏呼出的快捷面板。
    @Published var showQuickPalette = false

    static let fingerAnnotationKey = "editor.allowFingerAnnotation"

    // MARK: Feedback

    @Published var toast: Toast?
    @Published var canUndo = false
    @Published var canRedo = false

    // MARK: Private

    private var undoStack: [Design] = []
    private var redoStack: [Design] = []
    private var dragBaseline: Design?
    private var hasFitted = false
    private var previousToolBeforeAnnotate: EditorTool = .select
    private var toastTask: Task<Void, Never>?
    private var autosaveTask: Task<Void, Never>?
    private let maxUndoDepth = 60

    // MARK: Init

    init(design: Design, url: URL?) {
        self.design = design
        self.url = url
        self.routeWidth = design.rules.trackWidth
        Self.loadUserFootprints()
        // 默认开启：手指也能使用完整功能（含批注）；关闭则仅 Apple Pencil 可书写。
        self.allowFingerAnnotation = (UserDefaults.standard.object(forKey: EditorViewModel.fingerAnnotationKey) as? Bool) ?? true
        self.viewport = Viewport(center: design.board.box.center, pointsPerMM: 12)
    }

    // MARK: Derived

    var visibleLayers: Set<LayerID> {
        Set(LayerID.allCases.filter { layerVisibility[$0] ?? true })
    }

    var airwires: [Airwire] {
        design.airwires()
    }

    var drcViolations: [DRCViolation] {
        DRCEngine.check(design)
    }

    var activeTemplate: PartTemplate? {
        guard let id = pendingTemplateID else { return nil }
        return FootprintLibrary.template(id: id)
    }

    var zoomPercentText: String {
        // 以 10 pt/mm 作为 100% 参考
        "\(Int((viewport.pointsPerMM / 10.0 * 100).rounded()))%"
    }

    var saveStatusText: String {
        if isDirty { return "编辑中…" }
        if let lastSavedAt {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss"
            return "已自动保存 \(formatter.string(from: lastSavedAt))"
        }
        return "已保存"
    }

    // MARK: Tools

    func setTool(_ newTool: EditorTool) {
        guard newTool != tool else { return }
        if tool == .annotate && newTool != .annotate {
            // 离开批注工具前保持已有笔迹（数据已由画布实时写回）
        }
        if newTool != .select && newTool != .annotate {
            selection = nil
        }
        if newTool != .measure {
            measurement = nil
            measureDraft = nil
        }
        if newTool != .route {
            draftRoute = nil
        }
        if newTool != .annotate {
            previousToolBeforeAnnotate = newTool
        }
        marqueeRect = nil
        if newTool != .boxSelect && newTool != .select {
            multiSelection = []
        }
        if newTool == .place && pendingTemplateID == nil {
            pendingTemplateID = FootprintLibrary.resistor0603.id
        }
        tool = newTool
        hoverWorld = nil
    }

    func selectTemplate(_ template: PartTemplate) {
        pendingTemplateID = template.id
        selection = nil
        tool = .place
        showToast("放置模式：\(template.name)，点按画布放置")
    }

    /// Apple Pencil 双击：在批注 / 上一个工具之间切换。
    func handlePencilDoubleTap() {
        if tool == .annotate {
            let target = previousToolBeforeAnnotate == .annotate ? .select : previousToolBeforeAnnotate
            tool = target
            showToast("Apple Pencil 双击：已切回「\(target.title)」")
        } else {
            previousToolBeforeAnnotate = tool
            selection = nil
            draftRoute = nil
            measureDraft = nil
            tool = .annotate
            showToast("Apple Pencil 双击：已切到批注，再双击返回")
        }
    }

    func toggleLayer(_ layer: LayerID) {
        layerVisibility[layer] = !(layerVisibility[layer] ?? true)
    }

    func setGrid(_ value: Double) {
        guard value > 0, abs(design.rules.grid - value) > 1e-9 else { return }
        var d = design
        d.rules.grid = value
        design = d
        markDirty()
        showToast("栅格已设为 \(value.fixed(2)) mm")
    }

    // MARK: Viewport

    func updateViewSize(_ size: Vec2) {
        guard size.x > 1, size.y > 1 else { return }
        let changed = abs(size.x - viewSize.x) > 0.5 || abs(size.y - viewSize.y) > 0.5
        guard changed else { return }
        viewSize = size
        if !hasFitted {
            hasFitted = true
            fitBoard()
        }
    }

    func fitBoard() {
        var vp = viewport
        let padded = design.board.box.expanded(by: 2.5)
        vp.fit(box: padded, viewSize: viewSize, padding: 96)
        viewport = vp
    }

    func zoomBy(factor: Double, aroundScreen anchor: Vec2) {
        var vp = viewport
        vp.zoom(by: factor, aroundScreen: anchor, viewSize: viewSize)
        viewport = vp
    }

    func zoomIn() {
        zoomBy(factor: 1.3, aroundScreen: Vec2(viewSize.x / 2, viewSize.y / 2))
    }

    func zoomOut() {
        zoomBy(factor: 1 / 1.3, aroundScreen: Vec2(viewSize.x / 2, viewSize.y / 2))
    }

    func panByScreen(dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        var vp = viewport
        vp.pan(byScreenDelta: Vec2(dx, dy))
        viewport = vp
    }

    func worldPoint(fromScreen point: CGPoint) -> Vec2 {
        viewport.worldPoint(Vec2(Double(point.x), Double(point.y)), viewSize: viewSize)
    }

    func screenPoint(forWorld world: Vec2) -> CGPoint {
        let p = viewport.screenPoint(world, viewSize: viewSize)
        return CGPoint(x: p.x, y: p.y)
    }

    /// 屏幕点 → 板坐标（mm）。
    func mm(_ points: Double) -> Double {
        points / viewport.pointsPerMM
    }

    func hitTolerance(points: Double = 14) -> Double {
        points / viewport.pointsPerMM
    }

    func updateHover(world: Vec2?) {
        if hoverWorld != world { hoverWorld = world }
    }

    func updateCursor(world: Vec2?) {
        cursorWorld = world
    }

    // MARK: Hit testing / selection

    func hit(at world: Vec2, tolerancePoints: Double = 14) -> DesignHit? {
        design.hitTest(world, tolerance: hitTolerance(points: tolerancePoints), visibleLayers: visibleLayers)
    }

    func componentID(for hit: DesignHit) -> UUID? {
        switch hit {
        case .component(let id): return id
        case .pad(let componentID, _): return componentID
        case .track, .via: return nil
        }
    }

    /// 纯点按选中。
    func tapSelect(_ hit: DesignHit?) {
        if tool == .boxSelect {
            guard let hit else {
                multiSelection.removeAll()
                return
            }
            if let cid = componentID(for: hit) {
                if multiSelection.contains(cid) { multiSelection.remove(cid) } else { multiSelection.insert(cid) }
                selection = nil
            }
            return
        }
        guard let hit else {
            selection = nil
            return
        }
        switch hit {
        case .component(let id): selection = .component(id)
        case .pad(let componentID, let padID): selection = .pad(componentID: componentID, padID: padID)
        case .track(let id): selection = .track(id)
        case .via(let id): selection = .via(id)
        }
    }

    func clearSelection() {
        selection = nil
        multiSelection.removeAll()
        marqueeRect = nil
    }

    // MARK: Multi-select / marquee / copy / array / align

    private var marqueeAnchorStorage: Vec2 = .zero

    /// 框选起点。
    func beginMarquee(at world: Vec2) {
        marqueeAnchorStorage = world
        marqueeRect = Box(world, world)
    }

    /// 框选拖动。
    func updateMarquee(to world: Vec2) {
        marqueeRect = Box(marqueeAnchorStorage, world)
    }

    /// 区域起点（铺铜 / 禁止区域 / 框选共用）。
    func beginRegion(at world: Vec2) {
        marqueeAnchorStorage = world
        marqueeRect = Box(world, world)
    }

    func updateRegion(to world: Vec2) {
        marqueeRect = Box(marqueeAnchorStorage, world)
    }

    /// 结束框选：选中包围盒与选框相交的所有器件。
    func endMarquee() {
        guard let rect = marqueeRect else { return }
        marqueeRect = nil
        guard rect.width > 0.2 || rect.height > 0.2 else { return }
        let hits = design.components.filter { $0.boundingBox.intersects(rect) }.map { $0.id }
        multiSelection = Set(hits)
        selection = nil
        if hits.isEmpty {
            showToast("框选范围内没有器件")
        } else {
            showToast("已框选 \(hits.count) 个器件")
        }
    }

    func cancelMarquee() {
        marqueeRect = nil
    }

    /// 结束铺铜 / 禁止区域拖拽并提交。
    func finishRegion(asPour: Bool) {
        guard let rect = marqueeRect else { return }
        marqueeRect = nil
        guard rect.width >= 1.0, rect.height >= 1.0 else {
            showToast("区域太小（至少 1×1 mm）", error: true)
            return
        }
        let clamped = Box(
            minX: max(0, min(rect.minX, rect.maxX)), minY: max(0, min(rect.minY, rect.maxY)),
            maxX: min(design.board.width, max(rect.minX, rect.maxX)), maxY: min(design.board.height, max(rect.minY, rect.maxY))
        )
        guard clamped.width >= 1.0, clamped.height >= 1.0 else { return }
        let outline = [Vec2(clamped.minX, clamped.minY), Vec2(clamped.maxX, clamped.minY), Vec2(clamped.maxX, clamped.maxY), Vec2(clamped.minX, clamped.maxY)]
        if asPour {
            let layer = activeLayer.isCopper ? activeLayer : .topCopper
            applyDesignChange("已添加铺铜 \(layer.shortName) · \(Int(Geometry.polygonArea(outline).rounded())) mm²") { d in
                let net: UUID
                if let gnd = d.net(withName: "GND") {
                    net = gnd.id
                } else {
                    let n = Net(name: "GND")
                    d.nets.append(n)
                    net = n.id
                }
                let pour = CopperPour(
                    netID: net, layer: layer, outline: outline,
                    clearance: d.rules.clearance + 0.1,
                    hatchSpacing: self.pourHatchSpacing,
                    hatchWidth: max(self.routeWidth, 0.25)
                )
                d.pours.append(pour)
            }
        } else {
            applyDesignChange("已添加禁止区域（\(Int(clamped.width))×\(Int(clamped.height)) mm）") { d in
                let ko = KeepoutZone(name: "禁布区 \(d.keepouts.count + 1)", outline: outline, layers: [], noTracks: true, noVias: true, noPours: true)
                d.keepouts.append(ko)
            }
        }
    }

    /// 当前参与批量操作的器件 ID：优先多选，其次单选器件。
    var batchComponentIDs: [UUID] {
        if !multiSelection.isEmpty { return Array(multiSelection) }
        switch selection {
        case .component(let id)?: return [id]
        case .pad(let cid, _)?: return [cid]
        default: return []
        }
    }

    func copySelection() {
        let ids = batchComponentIDs
        guard !ids.isEmpty else {
            showToast("请先选中要复制的器件", error: true)
            return
        }
        clipboard = ComponentClipboard(components: design.copyComponents(ids))
        showToast("已复制 \(clipboard.components.count) 个器件")
    }

    func pasteClipboard() {
        guard !clipboard.isEmpty else {
            showToast("剪贴板为空", error: true)
            return
        }
        let copied = clipboard.components
        var newIDs: [UUID] = []
        let ok = applyDesignChange("已粘贴 \(copied.count) 个器件") { d in
            newIDs = d.pasteComponents(copied, offset: Vec2(2.5, 2.5))
        }
        guard ok else { return }
        multiSelection = Set(newIDs)
        selection = nil
    }

    func duplicateSelection() {
        let ids = batchComponentIDs
        guard !ids.isEmpty else { return }
        var newIDs: [UUID] = []
        let ok = applyDesignChange("已复制 \(ids.count) 个器件（偏移 2.5 mm）") { d in
            newIDs = d.duplicateComponents(ids, offset: Vec2(2.5, 2.5))
        }
        guard ok else { return }
        multiSelection = Set(newIDs)
        selection = nil
    }

    func arraySelection(columns: Int, rows: Int, dx: Double, dy: Double) {
        let ids = batchComponentIDs
        guard !ids.isEmpty else {
            showToast("请先选中器件", error: true)
            return
        }
        var newIDs: [UUID] = []
        let ok = applyDesignChange("阵列复制 \(columns)×\(rows)（间距 \(dx.fixed(1)) / \(dy.fixed(1)) mm）") { d in
            newIDs = d.arrayComponents(ids, columns: columns, rows: rows, dx: dx, dy: dy)
        }
        if ok {
            multiSelection = Set(newIDs)
            selection = nil
        }
    }

    func alignSelection(_ mode: AlignMode) {
        let ids = batchComponentIDs
        guard ids.count >= 2 else {
            showToast("至少选中 2 个器件才能对齐", error: true)
            return
        }
        applyDesignChange("已\(mode.title)") { d in
            d.alignComponents(ids, mode: mode)
        }
    }

    func distributeSelection(_ axis: DistributeAxis) {
        let ids = batchComponentIDs
        guard ids.count >= 3 else {
            showToast("至少选中 3 个器件才能等距分布", error: true)
            return
        }
        applyDesignChange(axis == .horizontal ? "已水平等距分布" : "已垂直等距分布") { d in
            d.distributeComponents(ids, axis: axis)
        }
    }

    func flipSelection(horizontal: Bool) {
        let ids = batchComponentIDs
        guard !ids.isEmpty else { return }
        applyDesignChange(horizontal ? "已水平翻转选中器件位置" : "已垂直翻转选中器件位置") { d in
            d.flipComponents(ids, horizontal: horizontal)
        }
    }

    /// 选中全部器件（⌘A）。
    func selectAllComponents() {
        tool = .boxSelect
        multiSelection = Set(design.components.map { $0.id })
        selection = nil
        showToast("已选中全部 \(multiSelection.count) 个器件")
    }

    // MARK: Component drag

    func beginComponentDrag() {
        dragBaseline = design
    }

    func liveMoveComponent(id: UUID, to proposed: Vec2) {
        guard let c = design.component(withID: id) else { return }
        let clamped = clampedComponentPosition(for: c, proposed: proposed)
        let delta = clamped - c.position
        guard delta.lengthSquared > 1e-12 else { return }
        var d = design
        d.setComponentPosition(id, to: clamped)
        design = d
        selection = .component(id)
    }

    /// 把器件包围盒限制在板框内（留 0.5mm 边距）。
    private func clampedComponentPosition(for c: Component, proposed: Vec2) -> Vec2 {
        let box = c.boundingBox
        let margin = 0.5
        let rawDX = proposed.x - c.position.x
        let rawDY = proposed.y - c.position.y
        let minDX = margin - box.minX
        let maxDX = design.board.width - margin - box.maxX
        let minDY = margin - box.minY
        let maxDY = design.board.height - margin - box.maxY
        let dx: Double
        let dy: Double
        if minDX <= maxDX {
            dx = min(max(rawDX, minDX), maxDX)
        } else {
            dx = 0
        }
        if minDY <= maxDY {
            dy = min(max(rawDY, minDY), maxDY)
        } else {
            dy = 0
        }
        return Vec2(c.position.x + dx, c.position.y + dy)
    }

    func endComponentDrag() {
        defer { dragBaseline = nil }
        guard let base = dragBaseline, base != design else { return }
        undoStack.append(base)
        if undoStack.count > maxUndoDepth { undoStack.removeFirst() }
        redoStack.removeAll()
        updateUndoFlags()
        markDirty()
    }

    func cancelComponentDrag() {
        guard let base = dragBaseline else { return }
        dragBaseline = nil
        design = base
    }

    // MARK: Route

    func updateRoutePreview(start: Vec2, current: Vec2, layer: LayerID, width: Double, netID: UUID?, mode: RoutingMode) {
        let path = RouteEngine.previewPath(from: start, to: current, mode: mode, grid: design.rules.grid)
        draftRoute = DraftRoute(start: start, end: current, layer: layer, width: width, netID: netID, path: path)
    }

    func finishRoute() {
        guard let draft = draftRoute else { return }
        draftRoute = nil
        let segs = RouteEngine.segments(of: draft.path)
        guard !segs.isEmpty else { return }
        let path = draft.path
        let layer = draft.layer
        let netID = draft.netID
        // 0.5：网络类自动线宽（未定义网络类时沿用当前线宽）
        let classWidth = netID.flatMap { id in design.nets.first(where: { $0.id == id }) }.flatMap { design.rules.netClass(for: $0.name)?.trackWidth }
        let width = classWidth ?? draft.width
        let length = draft.length
        let netName = design.netName(for: netID)

        // 差分对布线：沿中心线生成两条等距走线
        if tool == .diffPair, let netA = diffPairNetA, let netB = diffPairNetB {
            let gap = design.rules.clearance
            let pair = DifferentialPairEngine.routePair(path: path, width: width, gap: gap)
            pushUndo()
            var d = design
            d.addTrackPath(pair.netA, layer: layer, width: width, netID: netA)
            d.addTrackPath(pair.netB, layer: layer, width: width, netID: netB)
            if !d.diffPairs.contains(where: { ($0.netA == netA && $0.netB == netB) || ($0.netA == netB && $0.netB == netA) }) {
                let names = "\(d.netName(for: netA))/\(d.netName(for: netB))"
                d.diffPairs.append(DifferentialPair(name: names, netA: netA, netB: netB, width: width, gap: gap, layer: layer))
            }
            design = d
            markDirty()
            showToast(String(format: "差分对已布线 %.2f mm · 间距 %.2f mm · %@", length, gap, layer.shortName))
            return
        }

        pushUndo()
        var d = design
        var added = d.addTrackPath(path, layer: layer, width: width, netID: netID)
        var shoveText = ""
        // 0.5：遇阻挡自动打孔换层（规则 autoViaEnabled，默认开）
        if d.rules.autoViaEnabled, let first = path.first, let last = path.last, added.count == 1,
           layer == .topCopper || layer == .bottomCopper {
            let created = added
            let newTracks = d.tracks.filter { created.contains($0.id) }
            let conflict = DRCEngine.check(d).contains { v in
                v.kind == .clearance && newTracks.contains { t in
                    Geometry.pointSegmentDistance(v.location, t.start, t.end).distance < t.width + 0.4
                }
            }
            if conflict {
                let ids = Set(created)
                d.tracks.removeAll { ids.contains($0.id) }
                if AutoViaRouter.route(design: &d, from: first, to: last, width: width, netID: netID, startLayer: layer) {
                    added = d.tracks.suffix(3).map(\.id)
                    shoveText = " · 遇阻挡已自动打孔换层"
                } else {
                    added = d.addTrackPath(path, layer: layer, width: width, netID: netID)
                }
            }
        }
        if d.rules.pushShoveEnabled && !added.isEmpty {
            let moved = PushShoveEngine.shove(design: &d, movedTrackIDs: added)
            if moved > 0 { shoveText += " · 推挤了 \(moved) 段挡路线" }
        }
        design = d
        markDirty()
        showToast(String(format: "已布线 %.2f mm · %@ · %@ · 线宽 %.2f mm", length, netName, layer.shortName, width) + shoveText)
    }

    /// 添加差分对（不布线，仅登记）。
    func registerDifferentialPair(netA: UUID, netB: UUID, width: Double, gap: Double, layer: LayerID) {
        applyDesignChange("已登记差分对 \(design.netName(for: netA))/\(design.netName(for: netB))") { d in
            if !d.diffPairs.contains(where: { ($0.netA == netA && $0.netB == netB) || ($0.netA == netB && $0.netB == netA) }) {
                d.diffPairs.append(DifferentialPair(name: "\(d.netName(for: netA))/\(d.netName(for: netB))", netA: netA, netB: netB, width: width, gap: gap, layer: layer))
            }
        }
    }

    /// 从网络名自动识别候选差分对（_P/_N、+/-、_DP/_DM 等）。
    var diffPairCandidates: [DiffPairCandidate] {
        var result: [DiffPairCandidate] = []
        var used = Set<UUID>()
        let nets = design.nets
        for a in nets where !used.contains(a.id) {
            let name = a.name
            var partnerName: String?
            if name.hasSuffix("_P") { partnerName = String(name.dropLast(2)) + "_N" }
            else if name.hasSuffix("_N") { partnerName = String(name.dropLast(2)) + "_P" }
            else if name.hasSuffix("+") { partnerName = String(name.dropLast(1)) + "-" }
            else if name.hasSuffix("-") { partnerName = String(name.dropLast(1)) + "+" }
            else if name.hasSuffix("_DP") { partnerName = String(name.dropLast(3)) + "_DM" }
            else if name.hasSuffix("_DM") { partnerName = String(name.dropLast(3)) + "_DP" }
            if let pn = partnerName, let b = nets.first(where: { $0.name == pn && $0.id != a.id && !used.contains($0.id) }) {
                result.append(DiffPairCandidate(netA: a, netB: b))
                used.insert(a.id); used.insert(b.id)
            }
        }
        return result
    }

    /// OpenRouting 引擎（Swift 版，多轮拆线重布）自动布线：后台线程执行，带进度事件，完成后入撤销栈。
    func runAutoroute() {
        guard !isAutorouting else { return }
        guard !airwires.isEmpty else {
            showToast("没有未布通的飞线，无需自动布线")
            return
        }
        let base = design
        isAutorouting = true
        autorouteProgress = "OpenRouting 引擎：准备中…"
        showToast("OpenRouting 引擎布线中…（多轮拆线重布）")
        Task.detached(priority: .userInitiated) { [weak self] in
            var work = base
            let report = OpenRoutingEngine.route(&work) { event in
                guard event.event != "net" else { return }
                let total = event.total.map { "\($0)" } ?? "-"
                let pct = event.percent.map { String(format: "%.0f%%", $0) } ?? ""
                let text: String
                switch event.event {
                case "stage_start":
                    text = "第 \(event.pass) 轮布线：待布 \(event.unrouted)/\(total) 条连接"
                case "pass_end":
                    text = "第 \(event.pass) 轮完成：已布通 \(pct)，还剩 \(event.unrouted) 条"
                case "ripup":
                    text = event.message ?? "拆线重布…"
                default:
                    text = event.message ?? "完成"
                }
                let label = text
                Task { @MainActor [weak self] in self?.autorouteProgress = label }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isAutorouting = false
                self.autorouteProgress = nil
                if report.tracksAdded > 0 || report.viasAdded > 0 {
                    self.pushUndoSnapshot(base)
                    self.design = work
                    self.validateSelection()
                    self.markDirty()
                }
                self.lastAutorouteReport = report.summary
                self.showToast(report.summary, error: report.routed == 0)
            }
        }
    }

    func setCopperLayerCount(_ count: Int) {
        guard [2, 4, 6].contains(count), count != design.rules.copperLayerCount else { return }
        applyDesignChange("铜层数已设为 \(count) 层") { d in
            d.rules.copperLayerCount = count
            if !d.rules.activeCopperLayers.contains(self.activeLayer), self.activeLayer.isCopper {
                self.activeLayer = .topCopper
            }
        }
    }

    func setTeardrops(_ enabled: Bool) {
        applyDesignChange(enabled ? "已开启泪滴（导出与预览生效）" : "已关闭泪滴") { d in
            d.rules.teardropsEnabled = enabled
        }
    }

    func setPushShove(_ enabled: Bool) {
        applyDesignChange(enabled ? "已开启推挤布线" : "已关闭推挤布线") { d in
            d.rules.pushShoveEnabled = enabled
        }
    }

    /// 添加一条贯穿全板的任意多边形/矩形板框（简化：由 4 个顶点定义 / 直接给轮廓）。
    func setBoardOutline(_ outline: [Vec2]?) {
        guard let outline, outline.count >= 3 else { return }
        let area = Geometry.polygonArea(outline)
        applyDesignChange("已设置多边形板框（\(outline.count) 个顶点，\(Int(area.rounded())) mm²）") { d in
            var box = Box(outline[0], outline[0])
            for p in outline.dropFirst() { box = box.union(Box(p, p)) }
            d.board.width = box.width
            d.board.height = box.height
            d.board.outline = outline
        }
    }


    func cancelRoute() {
        draftRoute = nil
    }

    // MARK: Via / Place

    func placeVia(at world: Vec2) {
        let pos = world.snapped(grid: design.rules.grid)
        guard design.board.box.contains(pos) else {
            showToast("板框外不能放置过孔", error: true)
            return
        }
        let netID = design.netID(at: pos, tolerance: 0.05)
        pushUndo()
        var d = design
        let id = d.addVia(at: pos, diameter: d.rules.viaDiameter, drill: d.rules.viaDrill, netID: netID)
        design = d
        selection = .via(id)
        markDirty()
        let netText = netID == nil ? "未分配网络" : design.netName(for: netID)
        showToast(String(format: "已放置过孔 (%.2f, %.2f) · %@", pos.x, pos.y, netText))
    }

    func placePart(at world: Vec2) {
        guard let template = activeTemplate else { return }
        let pos = world.snapped(grid: design.rules.grid)
        pushUndo()
        var d = design
        let id = d.place(template: template, at: pos, rotation: 0)
        design = d
        selection = .component(id)
        markDirty()
        if let c = design.component(withID: id) {
            showToast("已放置 \(c.reference) · \(template.name)")
        }
    }

    // MARK: Measure

    func beginMeasure(at world: Vec2) {
        let snapped: Vec2
        if let padHit = design.padHit(at: world, tolerance: hitTolerance(points: 12)) {
            snapped = padHit.pad.position
        } else if let via = design.vias.first(where: { $0.position.distance(to: world) <= $0.diameter / 2 + hitTolerance(points: 10) }) {
            snapped = via.position
        } else {
            snapped = design.rules.grid > 0 ? world.snapped(grid: design.rules.grid) : world
        }
        measureDraft = Measurement(start: snapped, end: snapped)
    }

    func updateMeasure(to world: Vec2) {
        guard var draft = measureDraft else { return }
        let snapped: Vec2
        if let padHit = design.padHit(at: world, tolerance: hitTolerance(points: 12)) {
            snapped = padHit.pad.position
        } else {
            snapped = design.rules.grid > 0 ? world.snapped(grid: design.rules.grid) : world
        }
        draft.end = snapped
        measureDraft = draft
    }

    func finishMeasure() {
        guard let draft = measureDraft else { return }
        measureDraft = nil
        guard draft.distance > 1e-6 else { return }
        measurement = draft
        // 0.5：测量同时沉淀为工程内的尺寸标注（随工程保存/导出）
        let exists = design.dimensions.contains {
            ($0.start.distance(to: draft.start) < 1e-3 && $0.end.distance(to: draft.end) < 1e-3) ||
            ($0.start.distance(to: draft.end) < 1e-3 && $0.end.distance(to: draft.start) < 1e-3)
        }
        if !exists {
            var d = design
            d.dimensions.append(DimensionAnnotation(start: draft.start, end: draft.end, offset: 2.5))
            design = d
            markDirty()
        }
        showToast(String(format: "距离 %.2f mm（%.0f mil）· 已存为标注", draft.distance, draft.mil))
    }

    func cancelMeasure() {
        measureDraft = nil
    }

    // MARK: Editing actions

    private func pushUndo() {
        pushUndoSnapshot(design)
    }

    private func pushUndoSnapshot(_ snapshot: Design) {
        undoStack.append(snapshot)
        if undoStack.count > maxUndoDepth { undoStack.removeFirst() }
        redoStack.removeAll()
        updateUndoFlags()
    }

    /// 程序化编辑入口（供 AI 工具接口等使用）：整体替换设计，自动记录一步撤销并触发自动保存。
    /// - Returns: 设计确实发生变化时返回 true。
    @discardableResult
    func applyDesignChange(_ label: String, toast: Bool = true, _ mutate: (inout Design) -> Void) -> Bool {
        let before = design
        var after = design
        mutate(&after)
        guard after != before else { return false }
        pushUndoSnapshot(before)
        design = after
        validateSelection()
        markDirty()
        if toast { showToast(label) }
        return true
    }

    /// 恢复一份恢复出来的设计（如从备份还原）：当前状态进入撤销栈。
    func restoreDesign(_ restored: Design, label: String = "已从备份还原") {
        pushUndoSnapshot(design)
        design = restored
        validateSelection()
        markDirty()
        showToast(label)
    }

    /// 把视口聚焦到板内某点，可选修改缩放比例（pt/mm）。
    func focusViewport(at center: Vec2, pointsPerMM: Double? = nil) {
        var vp = viewport
        vp.center = center
        if let s = pointsPerMM {
            vp.pointsPerMM = Viewport.clampScale(s)
        }
        viewport = vp
    }

    /// 设置页修改了 UserDefaults 后，把「手指批注」开关同步到当前编辑器会话。
    func syncFingerAnnotationSetting() {
        let stored = (UserDefaults.standard.object(forKey: EditorViewModel.fingerAnnotationKey) as? Bool) ?? true
        if stored != allowFingerAnnotation { allowFingerAnnotation = stored }
    }

    /// Apple Pencil Pro 轻捏：呼出 / 收起快捷面板。
    func handlePencilSqueeze() {
        showQuickPalette.toggle()
        if showQuickPalette {
            showToast("Apple Pencil 轻捏：已打开快捷面板")
        }
    }

    private func updateUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(design)
        design = previous
        validateSelection()
        updateUndoFlags()
        markDirty()
        showToast("已撤销")
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(design)
        design = next
        validateSelection()
        updateUndoFlags()
        markDirty()
        showToast("已重做")
    }

    private func validateSelection() {
        if !multiSelection.isEmpty {
            multiSelection = multiSelection.filter { design.component(withID: $0) != nil }
        }
        guard let selection else { return }
        switch selection {
        case .component(let id):
            if design.component(withID: id) == nil { self.selection = nil }
        case .pad(let componentID, let padID):
            if design.component(withID: componentID)?.pad(withID: padID) == nil { self.selection = nil }
        case .track(let id):
            if design.track(withID: id) == nil { self.selection = nil }
        case .via(let id):
            if design.via(withID: id) == nil { self.selection = nil }
        }
    }

    func deleteSelection() {
        if !multiSelection.isEmpty {
            let ids = multiSelection
            multiSelection.removeAll()
            selection = nil
            let ok = applyDesignChange("已删除 \(ids.count) 个器件") { d in
                for id in ids { d.removeComponent(id) }
                d.pruneUnusedNets()
            }
            if ok { showToast("已删除 \(ids.count) 个器件") }
            return
        }
        guard let selection else { return }
        let hit: DesignHit
        switch selection {
        case .component(let id): hit = .component(id)
        case .pad(let componentID, let padID): hit = .pad(componentID: componentID, padID: padID)
        case .track(let id): hit = .track(id)
        case .via(let id): hit = .via(id)
        }
        pushUndo()
        var d = design
        d.delete(hit)
        d.pruneUnusedNets()
        design = d
        self.selection = nil
        markDirty()
        showToast("已删除")
    }

    func rotateSelection() {
        let componentID: UUID?
        switch selection {
        case .component(let id)?: componentID = id
        case .pad(let id, _)?: componentID = id
        default: componentID = nil
        }
        guard let id = componentID, let comp = design.component(withID: id) else { return }
        pushUndo()
        var d = design
        d.rotateComponent(id, byDegrees: 90)
        design = d
        markDirty()
        let newRotation = Int(design.component(withID: id)?.rotation.rounded() ?? 0)
        showToast("\(comp.reference) 已顺时针旋转 90°（当前 \(newRotation)°）")
    }

    // MARK: 0.4 新增：自由旋转 / 翻面 / 蛇形等长 / DFM

    /// 当前选中的器件（含多选，去重）。
    private var selectedComponentIDs: [UUID] {
        var ids = Array(multiSelection)
        switch selection {
        case .component(let id)?: ids.append(id)
        case .pad(let id, _)?: ids.append(id)
        default: break
        }
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// 任意角度旋转选中器件（正数顺时针，负数逆时针）。
    func rotateSelection(byDegrees degrees: Double) {
        let ids = selectedComponentIDs
        guard !ids.isEmpty, abs(degrees) > 1e-6 else { return }
        let ok = applyDesignChange("旋转器件") { d in
            for id in ids { d.rotateComponent(id, byDegrees: degrees) }
        }
        guard ok else { return }
        let deg = degrees.rounded()
        showToast("已旋转 \(deg >= 0 ? "+" : "")\(Int(deg))°（当前 \(Int((design.component(withID: ids[0])?.rotation ?? 0).rounded()))°）")
    }

    /// 翻转器件到另一面：沿器件中心竖直镜像焊盘，并把焊盘切到顶/底层（顶层 ↔ 底层）。
    func flipSelectedComponentsSide() {
        let ids = selectedComponentIDs
        guard !ids.isEmpty else { return }
        var flipped = 0
        let ok = applyDesignChange("翻转器件") { d in
            for id in ids {
                guard let idx = d.components.firstIndex(where: { $0.id == id }) else { continue }
                var c = d.components[idx]
                let cx = c.position.x
                for i in c.pads.indices {
                    c.pads[i].position.x = 2 * cx - c.pads[i].position.x
                    c.pads[i].isBottomSide.toggle()
                }
                d.components[idx] = c
                flipped += 1
            }
        }
        guard ok, let first = design.component(withID: ids[0]) else { return }
        let onBottom = first.pads.contains { $0.isBottomSide }
        showToast("已翻转 \(flipped) 个器件到\(onBottom ? "底层 B.Cu" : "顶层 F.Cu")")
    }

    /// 对已登记的所有差分对做蛇形等长（自动绕长较短的那根）。
    func tuneLengths() {
        guard !design.diffPairs.isEmpty else {
            showToast("还没有登记差分对：先在「差分对」工具里登记", error: true)
            return
        }
        var added = 0
        let ok = applyDesignChange("蛇形等长") { d in
            added = LengthMatchEngine.tuneAll(design: &d)
        }
        guard ok else { return }
        if added > 0 {
            showToast("已为 \(added) 对差分线添加蛇形绕线")
        } else {
            showToast("差分对长度已匹配（容差 0.1mm），无需调整")
        }
    }

    // MARK: DFM（可制造性）

    @Published var dfmViolations: [DFMViolation] = []
    @Published var showDFMSheet = false

    var currentStackup: Stackup { design.rules.effectiveStackup }

    func runDFM() {
        dfmViolations = DFMEngine.check(design)
        showDFMSheet = true
    }

    // MARK: Inspector

    var inspectorContent: InspectorContent? {
        guard let selection else { return nil }
        switch selection {
        case .component(let id):
            guard let c = design.component(withID: id) else { return nil }
            return InspectorContent(
                kind: "元器件",
                title: "\(c.reference) · \(c.value)",
                accentHex: 0x2DD4BF,
                rows: [
                    InfoRow(label: "封装", value: c.footprint),
                    InfoRow(label: "类型", value: c.typeLabel),
                    InfoRow(label: "位置", value: String(format: "X %.2f  Y %.2f mm", c.position.x, c.position.y)),
                    InfoRow(label: "旋转", value: "\(Int(c.rotation.rounded()))°"),
                    InfoRow(label: "焊盘", value: "\(c.pads.count) 个"),
                    InfoRow(label: "尺寸", value: String(format: "%.1f × %.1f mm", c.body.width, c.body.height))
                ],
                actions: [.rotate, .flipSide, .delete, .deselect]
            )

        case .pad(let componentID, let padID):
            guard let c = design.component(withID: componentID), let p = c.pad(withID: padID) else { return nil }
            var rows: [InfoRow] = [
                InfoRow(label: "所属器件", value: "\(c.reference)（\(c.value)）"),
                InfoRow(label: "网络", value: design.netName(for: p.netID)),
                InfoRow(label: "类型", value: p.isThroughHole ? "插件 THT（双面）" : "贴片 SMD（顶层）"),
                InfoRow(label: "尺寸", value: String(format: "%.2f × %.2f mm", p.size.width, p.size.height)),
                InfoRow(label: "坐标", value: String(format: "X %.2f  Y %.2f mm", p.position.x, p.position.y))
            ]
            if p.isThroughHole {
                rows.insert(InfoRow(label: "钻孔", value: String(format: "⌀ %.2f mm", p.drill)), at: 4)
            }
            return InspectorContent(kind: "焊盘 \(p.number)", title: "\(c.reference).\(p.number)", accentHex: 0xE3B341, rows: rows, actions: [.rotate, .flipSide, .deselect])

        case .track(let id):
            guard let t = design.track(withID: id) else { return nil }
            return InspectorContent(
                kind: "走线",
                title: "\(t.layer.displayName) · \(design.netName(for: t.netID))",
                accentHex: t.layer == .topCopper ? 0xE5484D : 0x3B82F6,
                rows: [
                    InfoRow(label: "网络", value: design.netName(for: t.netID)),
                    InfoRow(label: "层", value: "\(t.layer.displayName)（\(t.layer.shortName)）"),
                    InfoRow(label: "线宽", value: String(format: "%.2f mm（%.1f mil）", t.width, t.width / 0.0254)),
                    InfoRow(label: "长度", value: String(format: "%.2f mm", t.length)),
                    InfoRow(label: "起点", value: String(format: "X %.2f  Y %.2f", t.start.x, t.start.y)),
                    InfoRow(label: "终点", value: String(format: "X %.2f  Y %.2f", t.end.x, t.end.y))
                ],
                actions: [.delete, .deselect]
            )

        case .via(let id):
            guard let v = design.via(withID: id) else { return nil }
            return InspectorContent(
                kind: "过孔",
                title: "过孔 · \(design.netName(for: v.netID))",
                accentHex: 0xE3B341,
                rows: [
                    InfoRow(label: "网络", value: design.netName(for: v.netID)),
                    InfoRow(label: "坐标", value: String(format: "X %.2f  Y %.2f mm", v.position.x, v.position.y)),
                    InfoRow(label: "外径", value: String(format: "%.2f mm", v.diameter)),
                    InfoRow(label: "钻孔", value: String(format: "%.2f mm", v.drill)),
                    InfoRow(label: "焊环", value: String(format: "%.2f mm", v.annularRing)),
                    InfoRow(label: "连接", value: "顶层 F.Cu ↔ 底层 B.Cu")
                ],
                actions: [.delete, .deselect]
            )
        }
    }

    func perform(_ action: InspectorAction) {
        switch action {
        case .rotate: rotateSelection()
        case .flipSide: flipSelectedComponentsSide()
        case .delete: deleteSelection()
        case .deselect: clearSelection()
        }
    }

    // MARK: Annotation

    func updateAnnotationData(_ data: Data) {
        if design.annotationData == data { return }
        var d = design
        d.annotationData = data
        design = d
        markDirty()
    }

    // MARK: Persistence

    func markDirty() {
        isDirty = true
        scheduleAutosave()
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled else { return }
            self.save()
        }
    }

    func save() {
        guard let url, isDirty else { return }
        var d = design
        let now = Date()
        d.modifiedAt = now
        do {
            try DesignCodec.encode(d).write(to: url, options: .atomic)
            design.modifiedAt = now
            isDirty = false
            lastSavedAt = now
            VersionStore.shared.snapshot(d, projectName: url.deletingPathExtension().lastPathComponent)
        } catch {
            showToast("保存失败：\(error.localizedDescription)", error: true)
        }
    }

    // MARK: Toast

    func showToast(_ text: String, error: Bool = false) {
        let t = Toast(text: text, isError: error)
        toast = t
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.toast?.id == t.id { self.toast = nil }
        }
    }

    // MARK: - 0.5：板框顶点编辑

    /// 当前可编辑的板框顶点（自定义多边形用 outline；圆角矩形先按 4 个角点编辑，拖动即转为多边形）。
    var boardEditPoints: [Vec2] {
        if let o = design.board.outline, o.count >= 3 { return o }
        let b = design.board
        return [Vec2(0, 0), Vec2(b.width, 0), Vec2(b.width, b.height), Vec2(0, b.height)]
    }

    func toggleBoardOutlineEdit() {
        editingBoardOutline.toggle()
        showToast(editingBoardOutline ? "板框编辑：拖动顶点改形，点边线插入顶点" : "已退出板框编辑")
    }

    /// 命中顶点则返回下标；否则若点在边附近则在该边上插入顶点并返回新下标。两者都不满足返回 nil（交给普通选择）。
    func beginBoardVertex(at world: Vec2, tolerance: Double) -> Int? {
        let pts = boardEditPoints
        guard !pts.isEmpty else { return nil }
        var bestIdx: Int?
        var bestDist = tolerance
        for (i, p) in pts.enumerated() {
            let d = p.distance(to: world)
            if d < bestDist { bestDist = d; bestIdx = i }
        }
        if let bestIdx {
            boardVertexBaseline = design
            return bestIdx
        }
        // 点边插入顶点
        var edgeIdx: Int?
        var edgeT = 0.0
        var edgeDist = tolerance
        for i in 0..<pts.count {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let r = Geometry.pointSegmentDistance(world, a, b)
            if r.distance < edgeDist {
                edgeDist = r.distance
                let len2 = (b - a).length * (b - a).length
                edgeT = len2 > 1e-12 ? max(0, min(1, ((world - a).x * (b - a).x + (world - a).y * (b - a).y) / len2)) : 0.5
                edgeIdx = i
            }
        }
        guard let edge = edgeIdx else { return nil }
        let a = pts[edge], b = pts[(edge + 1) % pts.count]
        let np = Vec2(a.x + (b.x - a.x) * edgeT, a.y + (b.y - a.y) * edgeT)
        pushUndo()
        var d = design
        if d.board.outline == nil || (d.board.outline?.count ?? 0) < 3 { d.board.outline = pts }
        d.board.outline?.insert(np, at: edge + 1)
        design = d
        boardVertexBaseline = design
        markDirty()
        showToast("已插入板框顶点（拖动调整，可撤销）")
        return edge + 1
    }

    func moveBoardVertex(_ index: Int, to world: Vec2) {
        guard index >= 0, index < boardEditPoints.count else { return }
        let grid = design.rules.grid
        let target = grid > 0 ? world.snapped(grid: grid) : world
        var d = design
        if d.board.outline == nil || (d.board.outline?.count ?? 0) < 3 { d.board.outline = boardEditPoints }
        guard d.board.outline != nil, index < (d.board.outline?.count ?? 0) else { return }
        d.board.outline?[index] = target
        design = d
    }

    func endBoardVertexDrag() {
        guard let base = boardVertexBaseline else { return }
        boardVertexBaseline = nil
        if base != design {
            pushUndoSnapshot(base)
            markDirty()
            showToast("板框已更新")
        }
    }

    func cancelBoardVertexDrag() {
        if let base = boardVertexBaseline {
            design = base
            boardVertexBaseline = nil
        }
    }

    // MARK: - 0.5：高亮同网络 / 网络类线宽

    func netID(for hit: DesignHit?) -> UUID? {
        guard let hit else { return nil }
        switch hit {
        case .pad(let cid, let pid):
            return design.component(withID: cid)?.pad(withID: pid)?.netID
        case .track(let id):
            return design.track(withID: id)?.netID
        case .via(let id):
            return design.via(withID: id)?.netID
        case .component(let id):
            return design.component(withID: id)?.pads.compactMap(\.netID).first
        }
    }

    func toggleHighlight(netID id: UUID?) {
        guard let id else {
            if highlightNetID != nil { highlightNetID = nil }
            return
        }
        highlightNetID = (highlightNetID == id) ? nil : id
        if let h = highlightNetID { showToast("高亮网络：\(design.netName(for: h))") }
    }

    /// 当前选中对象所属网络高亮切换。
    func toggleHighlightForSelection() {
        let id: UUID?
        switch selection {
        case .pad(let cid, let pid)?: id = design.component(withID: cid)?.pad(withID: pid)?.netID
        case .track(let tid)?: id = design.track(withID: tid)?.netID
        case .via(let vid)?: id = design.via(withID: vid)?.netID
        case .component(let cid)?: id = design.component(withID: cid)?.pads.compactMap(\.netID).first
        default: id = nil
        }
        if let id {
            toggleHighlight(netID: id)
        } else {
            showToast("先选中焊盘 / 走线 / 过孔 / 器件", error: true)
        }
    }

    /// 网络类自动线宽：命中网络类且设了线宽时返回该类线宽，否则返回当前线宽。
    func widthForNet(_ netID: UUID?) -> Double {
        guard let netID, let net = design.nets.first(where: { $0.id == netID }),
              let w = design.rules.netClass(for: net.name)?.trackWidth else { return routeWidth }
        return w
    }

    // MARK: - 0.5：丝印文字 / 标注 / 盲埋孔

    @discardableResult
    func addBoardText(_ text: String, at position: Vec2, size: Double = 1.5, layer: LayerID = .topSilk) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return applyDesignChange("添加丝印文字") { d in
            d.texts.append(BoardText(text: trimmed, position: position, size: size, layer: layer))
        }
    }

    @discardableResult
    func addDimension(from start: Vec2, to end: Vec2, offset: Double = 3.0) -> Bool {
        applyDesignChange("添加尺寸标注") { d in
            d.dimensions.append(DimensionAnnotation(start: start, end: end, offset: offset))
        }
    }

    @discardableResult
    func addBlindVia(at position: Vec2, spanStart: LayerID, spanEnd: LayerID, netID: UUID? = nil, diameter: Double? = nil, drill: Double? = nil) -> Bool {
        applyDesignChange("添加盲埋孔") { d in
            let v = Via(position: position, diameter: diameter ?? d.rules.viaDiameter, drill: drill ?? d.rules.viaDrill, netID: netID ?? d.netID(at: position, tolerance: 0.05), spanStart: spanStart, spanEnd: spanEnd)
            d.vias.append(v)
        }
    }

    // MARK: - 0.5：层叠 / 规则

    func updateStackup(_ stackup: Stackup) {
        applyDesignChange("修改层叠", toast: false) { d in
            d.rules.stackup = stackup
            d.rules.copperLayerCount = max(2, min(6, stackup.layers.count))
        }
        showToast("层叠已更新（总厚 \(String(format: "%.2f", design.rules.effectiveStackup.totalThickness)) mm）")
    }

    func setCustomDRCRules(_ rules: [DRCRule]) {
        applyDesignChange("自定义 DRC 规则", toast: false) { d in d.rules.customRules = rules }
        showToast("自定义 DRC 规则已更新（\(rules.filter(\.enabled).count) 条启用）")
    }

    func setERCRules(_ rules: ERCRuleSet) {
        applyDesignChange("ERC 规则", toast: false) { d in d.rules.ercRules = rules }
    }

    func setAutoVia(_ enabled: Bool) {
        applyDesignChange(enabled ? "开启自动打孔" : "关闭自动打孔", toast: false) { d in d.rules.autoViaEnabled = enabled }
    }

    func setDiffPairMaxSkew(_ value: Double) {
        applyDesignChange("差分对等长容差", toast: false) { d in d.rules.diffPairMaxSkew = max(0, value) }
    }

    func setNetClass(_ nc: NetClass) {
        applyDesignChange("网络类") { d in
            if let i = d.rules.netClasses.firstIndex(where: { $0.id == nc.id }) {
                d.rules.netClasses[i] = nc
            } else {
                d.rules.netClasses.append(nc)
            }
        }
    }

    func deleteNetClass(id: UUID) {
        applyDesignChange("删除网络类", toast: false) { d in d.rules.netClasses.removeAll { $0.id == id } }
    }

    // MARK: - 0.5：拼板

    func panelize(config: PanelConfig) {
        let result = PanelEngine.panelize(design, config: config)
        pushUndoSnapshot(design)
        design = result.design
        markDirty()
        showToast("已拼板 \(config.columns)×\(config.rows) · V-Cut \(result.vCuts.count) 条 · 邮票孔 \(result.stampHoles.count) 个（可撤销）")
    }

    func restoreVersion(_ snap: VersionStore.Snapshot) {
        guard let d = VersionStore.shared.load(snap) else {
            showToast("版本文件读取失败", error: true)
            return
        }
        pushUndoSnapshot(design)
        design = d
        markDirty()
        showToast("已还原到 \(snap.projectName) 的版本快照")
    }

    // MARK: - 0.5：Gerber 导入 / 一键自动流程

    func importGerber(text: String, layer: LayerID) throws {
        let before = design
        var d = design
        try GerberImporter.importInto(design: &d, gerberText: text, layer: layer)
        pushUndoSnapshot(before)
        design = d
        markDirty()
        let tracks = d.tracks.filter { $0.layer == layer }.count - before.tracks.filter { $0.layer == layer }.count
        showToast("Gerber 已导入 \(layer.shortName)：新增走线 \(max(0, tracks)) 段")
    }

    private var autoFlowTask: Task<Void, Never>?

    /// 0.5：一键自动流程（网络类预设 → 差分对识别 → OpenRouting 自动布线 → 等长 → DRC/DFM 统计）。
    func runAutoFlow() {
        guard autoFlowTask == nil else { return }
        isAutorouting = true
        autorouteProgress = "自动流程启动…"
        let source = design
        autoFlowTask = Task { [weak self] in
            let result: (Design, AutoFlowReport) = await Task.detached(priority: .userInitiated) {
                var d = source
                let rep = AutoFlowEngine.run(&d) { event in
                    Task { @MainActor [weak self] in self?.autorouteProgress = event.message ?? "第 \(event.pass) 轮 · 未布通 \(event.unrouted)" }
                }
                return (d, rep)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.autoFlowTask = nil
            self.isAutorouting = false
            self.autorouteProgress = nil
            if result.0 != self.design {
                self.pushUndoSnapshot(self.design)
                self.design = result.0
                self.markDirty()
            }
            self.lastAutorouteReport = result.1.summary
            self.showToast(result.1.summary)
        }
    }

    /// 0.5：切换当前走线层（含内层）或操作其它 0.4 快捷动作时使用；供工具栏封装。
    func setActiveLayer(_ layer: LayerID) {
        activeLayer = layer
        showToast("当前布线层：\(layer.displayName)")
    }

    // MARK: - 0.5：用户封装库持久化

    static var userFootprintFile: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Footprints.json")
    }

    static func loadUserFootprints() {
        guard let data = try? Data(contentsOf: userFootprintFile) else { return }
        let list = FootprintJSON.decodeList(data)
        for t in list { FootprintLibrary.registerUser(t) }
    }

    func saveUserFootprint(_ template: PartTemplate) {
        FootprintLibrary.registerUser(template)
        if let data = try? FootprintJSON.encodeList(FootprintLibrary.userTemplates) {
            try? data.write(to: Self.userFootprintFile, options: .atomic)
        }
    }

    func deleteUserFootprint(id: String) {
        FootprintLibrary.removeUser(id: id)
        if let data = try? FootprintJSON.encodeList(FootprintLibrary.userTemplates) {
            try? data.write(to: Self.userFootprintFile, options: .atomic)
        }
    }

    func importUserFootprints(json: String) throws {
        guard let data = json.data(using: .utf8) else {
            throw NSError(domain: "Footprint", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 中没有有效的封装模板"])
        }
        let list = FootprintJSON.decodeList(data)
        guard !list.isEmpty else {
            throw NSError(domain: "Footprint", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON 中没有有效的封装模板"])
        }
        for t in list {
            FootprintLibrary.registerUser(t)
            saveUserFootprint(t)
        }
        showToast("已导入 \(list.count) 个封装模板")
    }

    func exportUserFootprintsJSON() -> String {
        guard let data = try? FootprintJSON.encodeList(FootprintLibrary.userTemplates),
              let s = String(data: data, encoding: .utf8) else { return "[]" }
        return s
    }

}
