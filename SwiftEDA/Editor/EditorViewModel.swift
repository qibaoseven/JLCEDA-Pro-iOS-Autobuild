import Foundation
import SwiftUI
import SwiftEDACore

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
        let width = draft.width
        let netID = draft.netID
        let length = draft.length
        let netName = design.netName(for: netID)

        pushUndo()
        var d = design
        d.addTrackPath(path, layer: layer, width: width, netID: netID)
        design = d
        markDirty()
        showToast(String(format: "已布线 %.2f mm · %@ · %@ · 线宽 %.2f mm", length, netName, layer.shortName, width))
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
        showToast(String(format: "距离 %.2f mm（%.0f mil） Δx %.2f  Δy %.2f", draft.distance, draft.mil, draft.dx, draft.dy))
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
                actions: [.rotate, .delete, .deselect]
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
            return InspectorContent(kind: "焊盘 \(p.number)", title: "\(c.reference).\(p.number)", accentHex: 0xE3B341, rows: rows, actions: [.rotate, .deselect])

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
}