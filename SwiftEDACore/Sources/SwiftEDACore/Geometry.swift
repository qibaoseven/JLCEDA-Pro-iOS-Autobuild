import Foundation

// MARK: - Vec2

/// 二维向量 / 坐标点。板级坐标单位为毫米（mm），原点在板框左上角，y 轴向下。
public struct Vec2: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)

    public static func + (lhs: Vec2, rhs: Vec2) -> Vec2 { Vec2(lhs.x + rhs.x, lhs.y + rhs.y) }
    public static func - (lhs: Vec2, rhs: Vec2) -> Vec2 { Vec2(lhs.x - rhs.x, lhs.y - rhs.y) }
    public static func * (lhs: Vec2, rhs: Double) -> Vec2 { Vec2(lhs.x * rhs, lhs.y * rhs) }
    public static func * (lhs: Double, rhs: Vec2) -> Vec2 { Vec2(lhs * rhs.x, lhs * rhs.y) }
    public static func / (lhs: Vec2, rhs: Double) -> Vec2 { Vec2(lhs.x / rhs, lhs.y / rhs) }
    public static prefix func - (v: Vec2) -> Vec2 { Vec2(-v.x, -v.y) }

    public var lengthSquared: Double { x * x + y * y }
    public var length: Double { (x * x + y * y).squareRoot() }

    public func distance(to other: Vec2) -> Double { (self - other).length }
    public func dot(_ other: Vec2) -> Double { x * other.x + y * other.y }

    /// 绕原点旋转（角度制）。在 y 轴向下的屏幕坐标中，正角度即顺时针。
    public func rotated(byDegrees degrees: Double) -> Vec2 {
        let r = degrees * .pi / 180
        let c = cos(r)
        let s = sin(r)
        return Vec2(x * c - y * s, x * s + y * c)
    }

    public func rotated(byDegrees degrees: Double, around pivot: Vec2) -> Vec2 {
        pivot + (self - pivot).rotated(byDegrees: degrees)
    }

    public func snapped(grid: Double) -> Vec2 {
        guard grid > 0 else { return self }
        return Vec2((x / grid).rounded() * grid, (y / grid).rounded() * grid)
    }

    public func lerp(to other: Vec2, t: Double) -> Vec2 { self + (other - self) * t }
}

// MARK: - Size2

public struct Size2: Equatable, Hashable, Codable, Sendable {
    public var width: Double
    public var height: Double

    public init(_ width: Double, _ height: Double) {
        self.width = width
        self.height = height
    }

    public static let zero = Size2(0, 0)

    public var swapped: Size2 { Size2(height, width) }
    public var area: Double { width * height }
}

// MARK: - Box

/// 轴对齐矩形包围盒（单位 mm）。
public struct Box: Equatable, Hashable, Codable, Sendable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public init(center: Vec2, size: Size2) {
        self.minX = center.x - size.width / 2
        self.minY = center.y - size.height / 2
        self.maxX = center.x + size.width / 2
        self.maxY = center.y + size.height / 2
    }

    public init(_ a: Vec2, _ b: Vec2) {
        self.minX = min(a.x, b.x)
        self.minY = min(a.y, b.y)
        self.maxX = max(a.x, b.x)
        self.maxY = max(a.y, b.y)
    }

    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
    public var center: Vec2 { Vec2((minX + maxX) / 2, (minY + maxY) / 2) }
    public var isEmpty: Bool { maxX < minX || maxY < minY }

    public func contains(_ p: Vec2) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
    }

    public func contains(_ p: Vec2, margin: Double) -> Bool {
        p.x >= minX - margin && p.x <= maxX + margin && p.y >= minY - margin && p.y <= maxY + margin
    }

    public func intersects(_ other: Box) -> Bool {
        !(other.minX > maxX || other.maxX < minX || other.minY > maxY || other.maxY < minY)
    }

    public func union(_ other: Box) -> Box {
        Box(minX: min(minX, other.minX), minY: min(minY, other.minY), maxX: max(maxX, other.maxX), maxY: max(maxY, other.maxY))
    }

    public func expanded(by d: Double) -> Box {
        Box(minX: minX - d, minY: minY - d, maxX: maxX + d, maxY: maxY + d)
    }

    public func inset(by d: Double) -> Box {
        Box(minX: minX + d, minY: minY + d, maxX: maxX - d, maxY: maxY - d)
    }
}

// MARK: - Geometry helpers

public enum Geometry {
    public static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }

    public static func closestPointOnSegment(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Vec2 {
        let ab = b - a
        let len2 = ab.lengthSquared
        if len2 < 1e-12 { return a }
        let t = clamp((p - a).dot(ab) / len2, 0, 1)
        return a + ab * t
    }

    public static func pointSegmentDistance(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> (distance: Double, closest: Vec2) {
        let c = closestPointOnSegment(p, a, b)
        return (p.distance(to: c), c)
    }

    public static func orientation(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }

    /// 两条线段是否相交（包含端点接触与共线重叠）。
    public static func segmentsIntersect(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Bool {
        if segmentIntersection(a, b, c, d) != nil { return true }
        let eps = 1e-9
        let o1 = orientation(a, b, c)
        let o2 = orientation(a, b, d)
        let o3 = orientation(c, d, a)
        let o4 = orientation(c, d, b)

        func onSegment(_ p: Vec2, _ q: Vec2, _ r: Vec2) -> Bool {
            q.x <= max(p.x, r.x) + eps && q.x >= min(p.x, r.x) - eps &&
            q.y <= max(p.y, r.y) + eps && q.y >= min(p.y, r.y) - eps
        }
        if abs(o1) <= eps && onSegment(a, c, b) { return true }
        if abs(o2) <= eps && onSegment(a, d, b) { return true }
        if abs(o3) <= eps && onSegment(c, a, d) { return true }
        if abs(o4) <= eps && onSegment(c, b, d) { return true }
        return false
    }

    /// 线段交点；平行或不相交返回 nil。
    public static func segmentIntersection(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Vec2? {
        let r = b - a
        let s = d - c
        let denom = r.x * s.y - r.y * s.x
        if abs(denom) < 1e-12 { return nil }
        let qp = c - a
        let t = (qp.x * s.y - qp.y * s.x) / denom
        let u = (qp.x * r.y - qp.y * r.x) / denom
        if t < -1e-9 || t > 1 + 1e-9 || u < -1e-9 || u > 1 + 1e-9 { return nil }
        return a + r * t
    }

    /// 两条线段的最短距离以及对应的一对最近点。
    public static func segmentSegmentDistance(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> (distance: Double, pointA: Vec2, pointB: Vec2) {
        if let hit = segmentIntersection(a, b, c, d) {
            return (0, hit, hit)
        }
        // 共线重叠
        if segmentsIntersect(a, b, c, d) {
            let p = closestPointOnSegment(c, a, b)
            return (0, p, p)
        }
        let candidates: [(distance: Double, pointA: Vec2, pointB: Vec2)] = [
            {
                let r = pointSegmentDistance(a, c, d)
                return (r.distance, a, r.closest)
            }(),
            {
                let r = pointSegmentDistance(b, c, d)
                return (r.distance, b, r.closest)
            }(),
            {
                let r = pointSegmentDistance(c, a, b)
                return (r.distance, r.closest, c)
            }(),
            {
                let r = pointSegmentDistance(d, a, b)
                return (r.distance, r.closest, d)
            }()
        ]
        var best = candidates[0]
        for item in candidates.dropFirst() where item.distance < best.distance {
            best = item
        }
        return best
    }

    public static func pointRectDistance(_ p: Vec2, _ r: Box) -> Double {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// 线段到矩形的最短距离及最近点（线段在矩形内时距离为 0）。
    public static func segmentRectDistance(_ a: Vec2, _ b: Vec2, _ rect: Box) -> (distance: Double, pointA: Vec2, pointB: Vec2) {
        if rect.contains(a) { return (0, a, a) }
        if rect.contains(b) { return (0, b, b) }
        let c1 = Vec2(rect.minX, rect.minY)
        let c2 = Vec2(rect.maxX, rect.minY)
        let c3 = Vec2(rect.maxX, rect.maxY)
        let c4 = Vec2(rect.minX, rect.maxY)
        let edges: [(Vec2, Vec2)] = [(c1, c2), (c2, c3), (c3, c4), (c4, c1)]
        var best: (distance: Double, pointA: Vec2, pointB: Vec2) = (.greatestFiniteMagnitude, a, a)
        for (e1, e2) in edges {
            let r = segmentSegmentDistance(a, b, e1, e2)
            if r.distance < best.distance { best = r }
        }
        return best
    }

    // MARK: - 多边形辅助

    /// 多边形边列表（首尾相连，不重复首点）。
    public static func polygonEdges(_ poly: [Vec2]) -> [(Vec2, Vec2)] {
        guard poly.count >= 2 else { return [] }
        var edges: [(Vec2, Vec2)] = []
        for i in 0..<poly.count {
            edges.append((poly[i], poly[(i + 1) % poly.count]))
        }
        return edges
    }

    /// 射线法判断点是否在多边形内部（边界结果不确定，配合 pointOnPolygonBoundary 使用）。
    public static func pointInPolygon(_ p: Vec2, _ poly: [Vec2]) -> Bool {
        guard poly.count >= 3 else { return false }
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let a = poly[i]
            let b = poly[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    public static func pointOnPolygonBoundary(_ p: Vec2, _ poly: [Vec2], tolerance: Double = 1e-7) -> Bool {
        for (a, b) in polygonEdges(poly) where pointSegmentDistance(p, a, b).distance <= tolerance {
            return true
        }
        return false
    }

    /// 点到多边形边界的最短距离（点在内部时仍为正）。
    public static func polygonBoundaryDistance(_ p: Vec2, _ poly: [Vec2]) -> Double {
        var best = Double.greatestFiniteMagnitude
        for (a, b) in polygonEdges(poly) {
            best = min(best, pointSegmentDistance(p, a, b).distance)
        }
        return best == Double.greatestFiniteMagnitude ? 0 : best
    }

    /// 多边形面积（mm²，鞋带公式取绝对值）。
    public static func polygonArea(_ poly: [Vec2]) -> Double {
        guard poly.count >= 3 else { return 0 }
        var sum = 0.0
        for i in 0..<poly.count {
            let a = poly[i]
            let b = poly[(i + 1) % poly.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// 多边形质心（面积加权；退化时返回顶点平均）。
    public static func polygonCentroid(_ poly: [Vec2]) -> Vec2 {
        guard !poly.isEmpty else { return .zero }
        var a2 = 0.0, cx = 0.0, cy = 0.0
        for i in 0..<poly.count {
            let p = poly[i]
            let q = poly[(i + 1) % poly.count]
            let cross = p.x * q.y - q.x * p.y
            a2 += cross
            cx += (p.x + q.x) * cross
            cy += (p.y + q.y) * cross
        }
        if abs(a2) < 1e-12 {
            let sx = poly.reduce(0) { $0 + $1.x }
            let sy = poly.reduce(0) { $0 + $1.y }
            return Vec2(sx / Double(poly.count), sy / Double(poly.count))
        }
        return Vec2(cx / (3 * a2), cy / (3 * a2))
    }

    /// 点是否在多边形内或边界上。
    public static func polygonContains(_ p: Vec2, _ poly: [Vec2]) -> Bool {
        pointInPolygon(p, poly) || pointOnPolygonBoundary(p, poly)
    }

    /// 线段是否与多边形区域相交（端点在内、穿过边界、或完全在内部均算）。
    public static func segmentIntersectsPolygon(_ a: Vec2, _ b: Vec2, _ poly: [Vec2]) -> Bool {
        guard poly.count >= 3 else { return false }
        if polygonContains(a, poly) || polygonContains(b, poly) { return true }
        for (e1, e2) in polygonEdges(poly) where segmentsIntersect(a, b, e1, e2) {
            return true
        }
        return false
    }

    /// 线段端点都在多边形内（用于检查整条线段是否在区域内，边界相交也算进入区域）。
    public static func segmentInsidePolygon(_ a: Vec2, _ b: Vec2, _ poly: [Vec2]) -> Bool {
        guard poly.count >= 3 else { return false }
        guard polygonContains(a, poly) && polygonContains(b, poly) else { return false }
        // 若线段两端都在内部，但多边形是凹的且线段穿出，再检查与边界的交点是否非端点接触
        for (e1, e2) in polygonEdges(poly) {
            if let hit = segmentIntersection(a, b, e1, e2) {
                if hit.distance(to: a) > 1e-6 && hit.distance(to: b) > 1e-6 { return false }
            }
        }
        return true
    }

    /// 两个轴对齐矩形的最近距离（重叠为 0）。
    public static func boxBoxDistance(_ a: Box, _ b: Box) -> Double {
        let dx = max(a.minX - b.maxX, b.minX - a.maxX, 0)
        let dy = max(a.minY - b.maxY, b.minY - a.maxY, 0)
        return (dx * dx + dy * dy).squareRoot()
    }
}