import Foundation

/// 画布视口：负责板坐标（mm）与屏幕点（pt）之间的换算，以及缩放/平移/适配。
///
/// 换算公式（viewSize 为画布在屏幕上的尺寸，单位 pt）：
///   screen = (world - center) * pointsPerMM + viewSize / 2
public struct Viewport: Equatable, Sendable {
    /// 视口中心对应的板坐标（mm）
    public var center: Vec2
    /// 缩放：每毫米对应多少屏幕点
    public var pointsPerMM: Double

    public static let minPointsPerMM: Double = 1.5
    public static let maxPointsPerMM: Double = 300.0

    public init(center: Vec2 = .zero, pointsPerMM: Double = 8) {
        self.center = center
        self.pointsPerMM = Viewport.clampScale(pointsPerMM)
    }

    public static func clampScale(_ value: Double) -> Double {
        min(max(value, minPointsPerMM), maxPointsPerMM)
    }

    public func screenPoint(_ world: Vec2, viewSize: Vec2) -> Vec2 {
        Vec2(
            (world.x - center.x) * pointsPerMM + viewSize.x / 2,
            (world.y - center.y) * pointsPerMM + viewSize.y / 2
        )
    }

    public func worldPoint(_ screen: Vec2, viewSize: Vec2) -> Vec2 {
        Vec2(
            (screen.x - viewSize.x / 2) / pointsPerMM + center.x,
            (screen.y - viewSize.y / 2) / pointsPerMM + center.y
        )
    }

    /// 按屏幕位移平移（手指向右拖动 delta.x 为正，画面内容跟随手指移动）。
    public mutating func pan(byScreenDelta delta: Vec2) {
        center.x -= delta.x / pointsPerMM
        center.y -= delta.y / pointsPerMM
    }

    /// 围绕屏幕上某个锚点缩放，缩放前后该点对应的板坐标保持不变。
    public mutating func zoom(by factor: Double, aroundScreen anchor: Vec2, viewSize: Vec2) {
        guard factor.isFinite, factor > 0 else { return }
        let worldAnchor = worldPoint(anchor, viewSize: viewSize)
        pointsPerMM = Viewport.clampScale(pointsPerMM * factor)
        center = Vec2(
            worldAnchor.x - (anchor.x - viewSize.x / 2) / pointsPerMM,
            worldAnchor.y - (anchor.y - viewSize.y / 2) / pointsPerMM
        )
    }

    public mutating func setScale(_ newScale: Double, aroundScreen anchor: Vec2, viewSize: Vec2) {
        let target = Viewport.clampScale(newScale)
        let factor = target / pointsPerMM
        zoom(by: factor, aroundScreen: anchor, viewSize: viewSize)
    }

    /// 让指定矩形完整显示在视口内。
    public mutating func fit(box: Box, viewSize: Vec2, padding: Double = 56) {
        let usableW = max(viewSize.x - padding * 2, 40)
        let usableH = max(viewSize.y - padding * 2, 40)
        let w = max(box.width, 0.001)
        let h = max(box.height, 0.001)
        pointsPerMM = Viewport.clampScale(min(usableW / w, usableH / h))
        center = box.center
    }

    /// 当前视口可见的板坐标范围。
    public func visibleWorldBox(viewSize: Vec2) -> Box {
        let halfW = viewSize.x / 2 / pointsPerMM
        let halfH = viewSize.y / 2 / pointsPerMM
        return Box(minX: center.x - halfW, minY: center.y - halfH, maxX: center.x + halfW, maxY: center.y + halfH)
    }
}