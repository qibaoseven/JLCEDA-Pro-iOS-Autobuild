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
final class BoardCanvasUIView: UIView, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {

    weak var model: EditorViewModel?

    private var pinchGesture: UIPinchGestureRecognizer!
    private var twoFingerPan: UIPanGestureRecognizer!
    private var hoverGesture: UIHoverGestureRecognizer!

    private enum Interaction {
        case none
        case select(hit: DesignHit?, startLocation: CGPoint, componentID: UUID?, didStartDrag: Bool, lastPanLocation: CGPoint?)
        case routing(start: Vec2)
        case measuring
        case tap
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
            tool: model.tool
        )
        BoardRenderer.draw(design: model.design, viewport: model.viewport, viewSize: currentViewSize, state: state, in: ctx)
    }

    // MARK: Touch handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let model, let touch = touches.first else { return }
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
            let hit = model.hit(at: world)
            let componentID = hit.flatMap { model.componentID(for: $0) }
            interaction = .select(hit: hit, startLocation: location, componentID: componentID, didStartDrag: false, lastPanLocation: location)

        case .route:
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
            model.updateRoutePreview(start: start, current: world, layer: model.activeLayer, width: model.routeWidth, netID: netID, mode: model.routingMode)

        case .measure:
            model.beginMeasure(at: world)
            interaction = .measuring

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
                model.updateRoutePreview(start: start, current: world, layer: model.activeLayer, width: model.routeWidth, netID: nil, mode: model.routingMode)
            }

        case .measuring:
            model.updateMeasure(to: world)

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

        case .tap:
            switch model.tool {
            case .via:
                model.placeVia(at: world)
            case .place:
                model.placePart(at: world)
            default:
                break
            }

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

    /// Apple Pencil 悬停（iPadOS 16+）：在落笔前预览落点与坐标。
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
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard UIPencilInteraction.preferredTapAction != .ignore else { return }
        model?.handlePencilDoubleTap()
    }
}