import Foundation

/// 走线方式。
public enum RoutingMode: String, Codable, Sendable, CaseIterable {
    /// 45° 折线（先斜后直），最常用的 PCB 走线方式
    case angle45
    /// 任意角度直线
    case free

    public var displayName: String {
        switch self {
        case .angle45: return "45°"
        case .free: return "任意角度"
        }
    }
}

/// 走线路径计算（纯几何，便于在预览、提交与单元测试之间复用）。
public enum RouteEngine {

    /// 从 start 到 end 的 45° 折线：先走一段 45° 斜线，再水平或垂直补齐。
    public static func path45(from start: Vec2, to end: Vec2) -> [Vec2] {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let adx = abs(dx)
        let ady = abs(dy)
        if adx < 1e-9 || ady < 1e-9 {
            return [start, end]
        }
        let sx: Double = dx >= 0 ? 1 : -1
        let sy: Double = dy >= 0 ? 1 : -1
        let diag = min(adx, ady)
        let elbow = Vec2(start.x + sx * diag, start.y + sy * diag)
        if elbow.distance(to: end) < 1e-9 {
            return [start, end]
        }
        return [start, elbow, end]
    }

    /// 计算走线预览折线（终点可自动吸附栅格）。
    public static func previewPath(from start: Vec2, to rawEnd: Vec2, mode: RoutingMode, grid: Double) -> [Vec2] {
        let end = grid > 0 ? rawEnd.snapped(grid: grid) : rawEnd
        switch mode {
        case .free:
            return [start, end]
        case .angle45:
            return path45(from: start, to: end)
        }
    }

    /// 折线中所有非退化线段。
    public static func segments(of points: [Vec2]) -> [(start: Vec2, end: Vec2)] {
        guard points.count >= 2 else { return [] }
        var result: [(start: Vec2, end: Vec2)] = []
        for i in 0..<(points.count - 1) {
            let a = points[i]
            let b = points[i + 1]
            if a.distance(to: b) > 1e-9 { result.append((a, b)) }
        }
        return result
    }

    /// 折线总长度。
    public static func length(of points: [Vec2]) -> Double {
        segments(of: points).reduce(0) { $0 + $1.start.distance(to: $1.end) }
    }
}