import SwiftUI
import UIKit
import SwiftEDACore

// MARK: - SwiftUI wrapper

/// 承载 PCB 画布的 UIViewRepresentable。
struct BoardCanvasView: UIViewRepresentable {
    @ObservedObject var model: EditorViewModel

    func makeUIView(context: Context) -> BoardCanvasUIView {
        let view = BoardCanvasUIView()
        view.model = model
        return view
    }

    func updateUIView(_ uiView: BoardCanvasUIView, context: Context) {
        uiView.model = model
        uiView.refreshFromModel()
    }
}

// MARK: - Canvas UIView

/// 直接处理触摸 / Apple Pencil 的画布视图：
/// - 单指（或笔）按当前工具执行操作，单指在空白处拖动可平移画布
/// - 双指拖动平移、双指捏合缩放
/// - Apple Pencil 悬停显示落点预览，双击在「批注」与上一个工具之间切换
final class BoardCanvasUIView: UIView, UIGestureRecognizerDelegate, UIPencilInteractionDelegate, UIContextMenuInteractionDelegate {

    weak var model: EditorViewModel?

    private var pinchGesture: UIPinchGestureRecognizer!
    private var twoFingerPan: UIPanGestureRecognizer!
    private var hoverGesture: UIHoverGestureRecognizer!
    /// 鼠标滚轮 / 触控板双指滚动（allowedScrollTypesMask = .all，maximumNumberOfTouches = 0 只接收滚动事件，不拦截触摸）。
    private var scrollGesture: UIPanGestureRecognizer!
    /// 鼠标右键 / 长按弹出的上下文菜单。
    private var contextMenuInteraction: UIContextMenuInteraction!

    private enum Interaction {
        case none
        case select(hit: DesignHit?, startLocation: CGPoint, componentID: UUID?, didStartDrag: Bool, lastPanLocation: CGPoint?)
        case routing(start: Vec2)
        case measuring
        case tap
        case marquee(startLocation: CGPoint, hit: DesignHit?)
        case region(isPour: Bool)
        case boardVertex(index: Int)
    }

    private var interaction: Interaction = .none
    private var dragAnchor: Vec2 = .zero

    // MARK: Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = BoardRenderer.background
        isOpaque = true
        isMultipleTouchEnabled = true
        contentMode = .redraw
        setupGestures()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupGestures() {
        pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinchGesture.delegate = self
        pinchGesture.cancelsTouchesInView = false
        addGestureRecognizer(pinchGesture)

        twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.delegate = self
        twoFingerPan.cancelsTouchesInView = false
        addGestureRecognizer(twoFingerPan)

        hoverGesture = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        hoverGesture.delegate = self
        hoverGesture.cancelsTouchesInView = false
        addGestureRecognizer(hoverGesture)

        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)

        // 鼠标滚轮 / 触控板滚动：竖直缩放、水平平移
        scrollGesture = UIPanGestureRecognizer(target: self, action: #selector(handleScroll(_:)))
        scrollGesture.allowedScrollTypesMask = .all
        scrollGesture.maximumNumberOfTouches = 0
        scrollGesture.delegate = self
        scrollGesture.cancelsTouchesInView = false
        addGestureRecognizer(scrollGesture)

        // 鼠标右键 / 长按：上下文菜单
        contextMenuInteraction = UIContextMenuInteraction(delegate: self)
        addInteraction(contextMenuInteraction)
    }

    // MARK: Keyboard & first responder

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        let list: [UIKeyCommand] = [
            UIKeyCommand(title: "撤销", action: #selector(keyUndo), input: "z", modifierFlags: .command),
            UIKeyCommand(title: "重做", action: #selector(keyRedo), input: "z", modifierFlags: [.command, .shift]),
            UIKeyCommand(title: "旋转 90°", action: #selector(keyRotate), input: "r", modifierFlags: .command),
            UIKeyCommand(title: "删除所选", action: #selector(keyDelete), input: UIKeyCommand.inputDelete),
            UIKeyCommand(title: "取消", action: #selector(keyEscape), input: UIKeyCommand.inputEscape),
            UIKeyCommand(title: "放大", action: #selector(keyZoomIn), input: "=", modifierFlags: .command),
            UIKeyCommand(title: "缩小", action: #selector(keyZoomOut), input: "-", modifierFlags: .command),
            UIKeyCommand(title: "适应画布", action: #selector(keyFit), input: "f", modifierFlags: [.command, .shift]),
            UIKeyCommand(title: "显示/隐藏栅格", action: #selector(keyGrid), input: "g", modifierFlags: .command),
            UIKeyCommand(title: "显示/隐藏飞线", action: #selector(keyRatsnest), input: "l", modifierFlags: .command),
            UIKeyCommand(title: "切换顶层/底层", action: #selector(keyFlipLayer), input: "b", modifierFlags: .command),
            UIKeyCommand(title: "复制所选", action: #selector(keyCopy), input: "c", modifierFlags: .command),
            UIKeyCommand(title: "粘贴器件", action: #selector(keyPaste), input: "v", modifierFlags: .command),
            UIKeyCommand(title: "直接复制一份", action: #selector(keyDuplicate), input: "d", modifierFlags: .command),
            UIKeyCommand(title: "全选器件", action: #selector(keySelectAll), input: "a", modifierFlags: .command),
            UIKeyCommand(title: "自动布线", action: #selector(keyAutoroute), input: "e", modifierFlags: [.command, .shift])
        ]
        return list
    }

    @objc private func keyCopy() { model?.copySelection() }
    @objc private func keyPaste() { model?.pasteClipboard() }
    @objc private func keyDuplicate() { model?.duplicateSelection() }
    @objc private func keySelectAll() { model?.selectAllComponents() }
    @objc private func keyAutoroute() { model?.runAutoroute() }

    @objc private func keyUndo() { model?.undo() }
    @objc private func keyRedo() { model?.redo() }
    @objc private func keyRotate() { model?.rotateSelection() }
    @objc private func keyDelete() { model?.deleteSelection() }
    @objc private func keyZoomIn() { model?.zoomIn() }
    @objc private func keyZoomOut() { model?.zoomOut() }
    @objc private func keyFit() { model?.fitBoard() }
    @objc private func keyGrid() { model?.showGrid.toggle() }
    @objc private func keyRatsnest() { model?.showRatsnest.toggle() }
    @objc private func keyFlipLayer() {
        guard let model else { return }
        model.activeLayer = model.activeLayer == .topCopper ? .bottomCopper : .topCopper
        model.showToast("当前布线层：\(model.activeLayer.displayName)")
    }
    @objc private func keyEscape() {
        guard let model else { return }
        model.cancelRoute()
        model.cancelMeasure()
        model.clearSelection()
        model.showQuickPalette = false
        interaction = .none
    }

    // MARK: Layout & drawing

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = Vec2(Double(bounds.width), Double(bounds.height))
        guard size.x > 1, size.y > 1 else { return }
        Task { @MainActor [weak self] in
            self?.model?.updateViewSize(size)
        }
    }

    /// SwiftUI 状态变化时由 updateUIView 调用。
    func refreshFromModel() {
        setNeedsDisplay()
    }

    private var currentViewSize: Vec2 {
        Vec2(Double(bounds.width), Double(bounds.height))
    }

    private func worldPoint(_ location: CGPoint) -> Vec2 {
        guard let model else { return .zero }
        return model.viewport.worldPoint(Vec2(Double(location.x), Double(location.y)), viewSize: currentViewSize)
    }

    override func draw(_ rect: CGRect) {
        guard let model, let ctx = UIGraphicsGetCurrentContext(), bounds.width > 1, bounds.height > 1 else { return }
        let showRatsnest = model.showRatsnest
        let showDRC = model.showDRC
        let state = RenderState(
            visibleLayers: model.visibleLayers,
            activeLayer: model.activeLayer,
            selection: model.selection,
            draftRoute: model.draftRoute,
            measurement: model.measurement,
            measureDraft: model.measureDraft,
            hoverWorld: model.hoverWorld,
            showGrid: model.showGrid,
            showRatsnest: showRatsnest,
            showDRC: showDRC,
            airwires: showRatsnest ? model.airwires : [],
            violations: showDRC ? model.drcViolations : [],
            grid: model.design.rules.grid,
            tool: model.tool,
            multiSelection: model.multiSelection,
            marqueeRect: model.marqueeRect,
            highlightNetID: model.highlightNetID,
            boardVertices: model.editingBoardOutline ? model.boardEditPoints : []
        )
        BoardRenderer.draw(design: model.design, viewport: model.viewport, viewSize: currentViewSize, state: state, in: ctx)
    }

    // MARK: Touch handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let model, let touch = touches.first else { return }
        // 成为第一响应者以接收硬件键盘快捷键（⌘Z / ⇧⌘Z / ⌘R / Delete / Esc …）
        if !isFirstResponder { becomeFirstResponder() }
        let activeCount = (event?.allTouches ?? touches).filter { $0.phase != .ended && $0.phase != .cancelled }.count
        if activeCount > 1 {
            // 第二根手指落下：放弃单指操作，交给双指手势
            cancelInteraction()
            return
        }

        let location = touch.location(in: self)
        let world = worldPoint(location)
        let grid = model.design.rules.grid

        switch model.tool {
        case .select:
            // 0.5：板框编辑模式下优先拖拽/添加板框顶点（鼠标与 Apple Pencil 通用）
            if model.editingBoardOutline, let idx = model.beginBoardVertex(at: world, tolerance: model.hitTolerance(points: 22)) {
                interaction = .boardVertex(index: idx)
                model.updateCursor(world: world)
                setNeedsDisplay()
                return
            }
            let hit = model.hit(at: world)
            let componentID = hit.flatMap { model.componentID(for: $0) }
            interaction = .select(hit: hit, startLocation: location, componentID: componentID, didStartDrag: false, lastPanLocation: location)

        case .boxSelect:
            let hit = model.hit(at: world)
            model.beginMarquee(at: world)
            interaction = .marquee(startLocation: location, hit: hit)

        case .route, .diffPair:
            let start: Vec2
            let netID: UUID?
            if let padHit = model.design.padHit(at: world, tolerance: model.hitTolerance(points: 14)) {
                start = padHit.pad.position
                netID = padHit.pad.netID ?? model.design.netID(at: start, tolerance: 0.05)
            } else {
                start = grid > 0 ? world.snapped(grid: grid) : world
                netID = model.design.netID(at: start, tolerance: 0.05)
            }
            interaction = .routing(start: start)
            model.updateRoutePreview(start: start, current: world, layer: model.activeLayer, width: model.widthForNet(netID), netID: netID, mode: model.routingMode)

        case .measure:
            model.beginMeasure(at: world)
            interaction = .measuring

        case .pour, .keepout:
            let snapped = grid > 0 ? world.snapped(grid: grid) : world
            model.beginRegion(at: snapped)
            interaction = .region(isPour: model.tool == .pour)

        case .via, .place, .annotate:
            interaction = .tap
        }
        model.updateCursor(world: world)
        setNeedsDisplay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let model, let touch = touches.first else { return }
        let location = touch.location(in: self)
        let world = worldPoint(location)
        model.updateCursor(world: world)

        switch interaction {
        case .select(let hit, let startLocation, let componentID, var didStartDrag, var lastPanLocation):
            if let cid = componentID {
                if !didStartDrag {
                    let distance = hypot(location.x - startLocation.x, location.y - startLocation.y)
                    if distance > 5 {
                        didStartDrag = true
                        dragAnchor = model.design.component(withID: cid)?.position ?? .zero
                        model.beginComponentDrag()
                    }
                }
                if didStartDrag {
                    let scale = model.viewport.pointsPerMM
                    let rawDX = Double(location.x - startLocation.x) / scale
                    let rawDY = Double(location.y - startLocation.y) / scale
                    let step = Swift.max(model.design.rules.grid / 2, 0.05)
                    let dx = (rawDX / step).rounded() * step
                    let dy = (rawDY / step).rounded() * step
                    model.liveMoveComponent(id: cid, to: Vec2(dragAnchor.x + dx, dragAnchor.y + dy))
                }
                interaction = .select(hit: hit, startLocation: startLocation, componentID: componentID, didStartDrag: didStartDrag, lastPanLocation: lastPanLocation)
            } else {
                // 单指拖动空白区域：平移画布
                let last = lastPanLocation ?? startLocation
                let dx = Double(location.x - last.x)
                let dy = Double(location.y - last.y)
                if dx != 0 || dy != 0 {
                    model.panByScreen(dx: dx, dy: dy)
                }
                lastPanLocation = location
                interaction = .select(hit: hit, startLocation: startLocation, componentID: nil, didStartDrag: false, lastPanLocation: lastPanLocation)
            }

        case .routing(let start):
            if let draft = model.draftRoute {
                model.updateRoutePreview(start: start, current: world, layer: draft.layer, width: draft.width, netID: draft.netID, mode: model.routingMode)
            } else {
                model.updateRoutePreview(start: start, current: world, layer: model.activeLayer, width: model.widthForNet(nil), netID: nil, mode: model.routingMode)
            }

        case .measuring:
            model.updateMeasure(to: world)

        case .marquee:
            model.updateMarquee(to: world)

        case .region:
            let grid = model.design.rules.grid
            let snapped = grid > 0 ? world.snapped(grid: grid) : world
            model.updateRegion(to: snapped)

        case .boardVertex(let index):
            model.moveBoardVertex(index, to: world)
            setNeedsDisplay()

        case .tap, .none:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let model, let touch = touches.first else { return }
        let location = touch.location(in: self)
        let world = worldPoint(location)

        switch interaction {
        case .select(let hit, _, _, let didStartDrag, _):
            if didStartDrag {
                model.endComponentDrag()
            } else {
                model.tapSelect(hit)
            }

        case .routing(let start):
            if let draft = model.draftRoute {
                model.updateRoutePreview(start: start, current: world, layer: draft.layer, width: draft.width, netID: draft.netID, mode: model.routingMode)
            }
            model.finishRoute()

        case .measuring:
            model.updateMeasure(to: world)
            model.finishMeasure()

        case .marquee(let startLocation, let hit):
            let dist = hypot(location.x - startLocation.x, location.y - startLocation.y)
            if dist < 6 {
                model.cancelMarquee()
                model.tapSelect(hit)
            } else {
                model.updateMarquee(to: world)
                model.endMarquee()
            }

        case .region(let isPour):
            let grid = model.design.rules.grid
            let snapped = grid > 0 ? world.snapped(grid: grid) : world
            model.updateRegion(to: snapped)
            model.finishRegion(asPour: isPour)

        case .tap:
            switch model.tool {
            case .via:
                model.placeVia(at: world)
            case .place:
                model.placePart(at: world)
            default:
                break
            }

        case .boardVertex(_):
            model.endBoardVertexDrag()
            setNeedsDisplay()

        case .none:
            break
        }
        interaction = .none
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelInteraction()
    }

    private func cancelInteraction() {
        guard let model else {
            interaction = .none
            return
        }
        switch interaction {
        case .select(_, _, _, let didStartDrag, _):
            if didStartDrag { model.cancelComponentDrag() }
        case .routing:
            model.cancelRoute()
        case .measuring:
            model.cancelMeasure()
        case .boardVertex(_):
            model.cancelBoardVertexDrag()
        case .marquee, .region:
            model.cancelMarquee()
        default:
            break
        }
        interaction = .none
    }

    // MARK: Gesture recognizers

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard let model else { return }
        let location = gesture.location(in: self)
        model.zoomBy(factor: Double(gesture.scale), aroundScreen: Vec2(Double(location.x), Double(location.y)))
        gesture.scale = 1
    }

    @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
        guard let model else { return }
        switch gesture.state {
        case .began, .changed:
            let translation = gesture.translation(in: self)
            model.panByScreen(dx: Double(translation.x), dy: Double(translation.y))
            gesture.setTranslation(.zero, in: self)
        default:
            break
        }
    }

    /// 鼠标滚轮 / 触控板滚动：竖直滚动 = 以画布中心缩放；横向滚动 = 水平平移。
    @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
        guard let model else { return }
        guard gesture.state == .began || gesture.state == .changed else { return }
        let t = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        guard abs(t.x) > 0.01 || abs(t.y) > 0.01 else { return }
        if abs(t.y) >= abs(t.x) {
            // 向上滚 → 放大，向下滚 → 缩小（每 220pt 约 2.2 倍，单次事件夹在 0.6~1.8 倍之间）
            let raw = exp(Double(-t.y) / 220.0)
            let factor = Swift.min(Swift.max(raw, 0.6), 1.8)
            let center = Vec2(Double(bounds.width) / 2, Double(bounds.height) / 2)
            model.zoomBy(factor: factor, aroundScreen: center)
        } else {
            model.panByScreen(dx: Double(t.x), dy: 0)
        }
        model.updateHover(world: nil)
        setNeedsDisplay()
    }

    /// 鼠标悬停（UIHoverGestureRecognizer 同时服务于 Apple Pencil 悬停与鼠标指针悬停）：显示落点与坐标。
    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        guard let model else { return }
        switch gesture.state {
        case .began, .changed:
            guard model.tool != .annotate else { return }
            let location = gesture.location(in: self)
            model.updateHover(world: worldPoint(location))
        case .ended, .cancelled, .failed:
            model.updateHover(world: nil)
        default:
            break
        }
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    // MARK: UIPencilInteractionDelegate

    /// Apple Pencil 轻点两下（第二代及以上笔杆双击 / Pro 轻捏由系统另行处理）。
    /// 若用户在「设置 > Apple Pencil > 轻点两下」里选择了「忽略」，则不覆盖系统行为。
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard UIPencilInteraction.preferredTapAction != .ignore else { return }
        model?.handlePencilDoubleTap()
    }

    /// Apple Pencil Pro 轻捏（iPadOS 17.5+）：呼出 / 收起快捷面板（轻捏动作被用户设为「忽略」时尊重系统设置）。
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard UIPencilInteraction.preferredSqueezeAction != .ignore else { return }
        guard squeeze.phase == .ended else { return }
        model?.handlePencilSqueeze()
    }

    // MARK: UIContextMenuInteractionDelegate（鼠标右键 / 长按）

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let model else { return nil }
        let world = worldPoint(location)
        let hit = model.hit(at: world)
        let title = String(format: "板坐标 (%.2f, %.2f) mm", world.x, world.y)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self, weak model] _ in
            guard let self, let model else { return UIMenu(title: title, children: []) }
            return UIMenu(title: title, children: self.contextMenuElements(model: model, hit: hit, world: world, location: location))
        }
    }

    private func contextMenuElements(model: EditorViewModel, hit: DesignHit?, world: Vec2, location: CGPoint) -> [UIMenuElement] {
        var items: [UIMenuElement] = []

        if let hit {
            let hitTitle: String
            switch hit {
            case .component: hitTitle = "选中器件"
            case .pad: hitTitle = "选中焊盘"
            case .track: hitTitle = "选中走线"
            case .via: hitTitle = "选中过孔"
            }
            items.append(UIAction(title: hitTitle, image: UIImage(systemName: "cursorarrow.click")) { _ in
                Task { @MainActor in model.tapSelect(hit) }
            })
            items.append(UIAction(title: "旋转 90°", image: UIImage(systemName: "rotate.right")) { _ in
                Task { @MainActor in
                    model.tapSelect(hit)
                    model.rotateSelection()
                }
            })
            items.append(UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                Task { @MainActor in
                    model.tapSelect(hit)
                    model.deleteSelection()
                }
            })
        } else {
            items.append(UIAction(title: "在此处放置过孔", image: UIImage(systemName: "circle.circle")) { _ in
                Task { @MainActor in model.placeVia(at: world) }
            })
        }

        items.append(UIAction(title: "放大到此处", image: UIImage(systemName: "plus.magnifyingglass")) { _ in
            Task { @MainActor in
                model.zoomBy(factor: 1.6, aroundScreen: Vec2(Double(location.x), Double(location.y)))
            }
        })

        let layerMenu = UIMenu(title: "布线层", image: UIImage(systemName: "square.2.layers.3d"), children: model.design.rules.activeCopperLayers.map { layer in
            UIAction(title: layer.displayName + " " + layer.shortName, state: model.activeLayer == layer ? .on : .off) { _ in
                Task { @MainActor in model.activeLayer = layer }
            }
        })

        let viewMenu = UIMenu(title: "视图", image: UIImage(systemName: "eye"), children: [
            UIAction(title: "栅格", state: model.showGrid ? .on : .off) { _ in
                Task { @MainActor in model.showGrid.toggle() }
            },
            UIAction(title: "飞线", state: model.showRatsnest ? .on : .off) { _ in
                Task { @MainActor in model.showRatsnest.toggle() }
            },
            UIAction(title: "DRC 标记", state: model.showDRC ? .on : .off) { _ in
                Task { @MainActor in model.showDRC.toggle() }
            },
            UIAction(title: "适应画布", image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { _ in
                Task { @MainActor in model.fitBoard() }
            }
        ])

        let editMenu = UIMenu(title: "编辑", image: UIImage(systemName: "pencil"), children: [
            UIAction(title: "撤销", image: UIImage(systemName: "arrow.uturn.backward"), attributes: model.canUndo ? [] : .disabled) { _ in
                Task { @MainActor in model.undo() }
            },
            UIAction(title: "重做", image: UIImage(systemName: "arrow.uturn.forward"), attributes: model.canRedo ? [] : .disabled) { _ in
                Task { @MainActor in model.redo() }
            },
            UIAction(title: "复制所选", image: UIImage(systemName: "doc.on.doc")) { _ in
                Task { @MainActor in model.copySelection() }
            },
            UIAction(title: "粘贴", image: UIImage(systemName: "doc.on.clipboard")) { _ in
                Task { @MainActor in model.pasteClipboard() }
            },
            UIAction(title: "自动布线", image: UIImage(systemName: "wand.and.stars")) { _ in
                Task { @MainActor in model.runAutoroute() }
            }
        ])

        items.append(layerMenu)
        items.append(viewMenu)
        items.append(editMenu)
        return items
    }
}