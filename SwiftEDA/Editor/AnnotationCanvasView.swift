import SwiftUI
import UIKit
import PencilKit
import SwiftEDACore

/// 批注图层：用 PencilKit 承载 Apple Pencil 手写笔迹（压感 / 倾斜 / 橡皮 / 调色由系统工具面板提供）。
/// - 只有 Apple Pencil 能书写（`drawingPolicy = .pencilOnly`），手指用来平移 / 缩放画布
/// - 数据实时写回 `design.annotationData`，随工程 JSON 一起保存
struct AnnotationCanvasView: UIViewRepresentable {
    @ObservedObject var model: EditorViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = model.allowFingerAnnotation ? .anyInput : .pencilOnly
        canvas.isScrollEnabled = false
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
        canvas.contentInset = .zero
        canvas.contentOffset = .zero

        // 恢复已有笔迹
        if let data = model.design.annotationData, let drawing = try? PKDrawing(data: data) {
            canvas.drawing = drawing
        }
        canvas.tool = PKInkingTool(.pen, color: .white, width: 3)
        canvas.delegate = context.coordinator
        context.coordinator.canvas = canvas

        // 手指平移（允许 1~2 指）
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 2
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        pan.isEnabled = !model.allowFingerAnnotation
        context.coordinator.panGesture = pan
        canvas.addGestureRecognizer(pan)

        // 手指捏合缩放
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pinch.delegate = context.coordinator
        pinch.cancelsTouchesInView = false
        canvas.addGestureRecognizer(pinch)

        // 等视图挂到 window 之后，再显示系统工具面板（钢笔 / 荧光笔 / 铅笔 / 橡皮 / 颜色）
        let coordinator = context.coordinator
        Task { @MainActor [weak canvas, weak coordinator] in
            guard let canvas, let coordinator else { return }
            for _ in 0..<60 {
                if coordinator.attachPickerIfNeeded(to: canvas) { return }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }

        return canvas
    }

    func updateUIView(_ uiView: PKCanvasView, context: Context) {
        context.coordinator.model = model
        // 手势开关随「批注模式允许手指绘制」设置实时切换：
        // 允许手指绘制时（默认）由 PencilKit 接管单指落笔，禁用单指平移（双指捏合缩放仍可用）；
        // 仅 Pencil 可写时，手指单指拖动平移画布。
        if model.allowFingerAnnotation {
            if uiView.drawingPolicy != .anyInput { uiView.drawingPolicy = .anyInput }
        } else {
            if uiView.drawingPolicy != .pencilOnly { uiView.drawingPolicy = .pencilOnly }
        }
        context.coordinator.panGesture?.isEnabled = !model.allowFingerAnnotation
        // 批注模式期间以 PKCanvasView 为唯一数据源：笔迹变化经 delegate 写回 design.annotationData，
        // 这里不再回写 drawing，避免正在书写时打断笔迹。
        _ = context.coordinator.attachPickerIfNeeded(to: uiView)
    }

    static func dismantleUIView(_ uiView: PKCanvasView, coordinator: Coordinator) {
        MainActor.assumeIsolated {
            coordinator.detachPicker(from: uiView)
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
        var model: EditorViewModel
        weak var canvas: PKCanvasView?
        var picker: PKToolPicker?
        var panGesture: UIPanGestureRecognizer?
        private var lastPanLocation: CGPoint?

        init(model: EditorViewModel) {
            self.model = model
        }

        // MARK: Tool picker

        /// 视图挂到 window 后把系统工具面板绑定到画布上；已绑定过则直接返回 true。
        @discardableResult
        func attachPickerIfNeeded(to canvas: PKCanvasView) -> Bool {
            if picker != nil { return true }
            guard let window = canvas.window else { return false }
            let p = PKToolPicker.shared(for: window)
            p?.setVisible(true, forFirstResponder: canvas)
            p?.addObserver(canvas)
            picker = p
            canvas.becomeFirstResponder()
            return p != nil
        }

        func detachPicker(from canvas: PKCanvasView) {
            if let picker {
                picker.setVisible(false, forFirstResponder: canvas)
                picker.removeObserver(canvas)
            }
            picker = nil
        }

        // MARK: PKCanvasViewDelegate

        nonisolated func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            MainActor.assumeIsolated {
                let data = canvasView.drawing.dataRepresentation()
                model.updateAnnotationData(data)
            }
        }

        // MARK: Finger pan / pinch

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let canvas else { return }
            let location = gesture.location(in: canvas)
            switch gesture.state {
            case .began:
                lastPanLocation = location
            case .changed:
                if let last = lastPanLocation {
                    model.panByScreen(dx: Double(location.x - last.x), dy: Double(location.y - last.y))
                }
                lastPanLocation = location
            default:
                lastPanLocation = nil
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard let canvas else { return }
            let location = gesture.location(in: canvas)
            model.zoomBy(factor: Double(gesture.scale), aroundScreen: Vec2(Double(location.x), Double(location.y)))
            gesture.scale = 1
        }

        // MARK: UIGestureRecognizerDelegate

        nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}