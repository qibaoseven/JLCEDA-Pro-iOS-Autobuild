import UIKit
import CoreGraphics
import SwiftEDACore

/// 一帧画布渲染所需的全部只读状态。
struct RenderState {
    var visibleLayers: Set<LayerID> = Set(LayerID.allCases)
    var activeLayer: LayerID = .topCopper
    var selection: Selection?
    var draftRoute: DraftRoute?
    var measurement: Measurement?
    var measureDraft: Measurement?
    var hoverWorld: Vec2?
    var showGrid: Bool = true
    var showRatsnest: Bool = true
    var showDRC: Bool = true
    var airwires: [Airwire] = []
    var violations: [DRCViolation] = []
    var grid: Double = 0.5
    var tool: EditorTool = .select
    var multiSelection: Set<UUID> = []
    var marqueeRect: Box?
    /// 0.5：高亮同网络（双指/工具切换）
    var highlightNetID: UUID?
    /// 0.5：板框编辑模式下的顶点手柄（世界坐标）
    var boardVertices: [Vec2] = []
}

/// 用 Core Graphics 把 PCB 画到当前 UIKit 图形上下文里。
/// 同时用于屏幕上的 `BoardCanvasUIView` 与导出 PNG 快照。
enum BoardRenderer {

    // MARK: Palette

    static let background = UIColor(hex: 0x0C1016)
    static let substrate = UIColor(hex: 0x10291F)
    static let substrateInner = UIColor(hex: 0x0D241C)
    static let outlineColor = UIColor(hex: 0xF2C94C)
    static let topCopper = UIColor(hex: 0xE5484D)
    static let bottomCopper = UIColor(hex: 0x3B82F6)
    static let padColor = UIColor(hex: 0xE3B341)
    static let holeColor = UIColor(hex: 0x080B10)
    static let silk = UIColor(hex: 0xD5DCE6)
    static let ratsnest = UIColor(hex: 0x2DD4BF)
    static let selectionColor = UIColor(hex: 0xFFFFFF)
    static let drcColor = UIColor(hex: 0xFF453A)
    static let measureColor = UIColor(hex: 0xFFD166)
    static let gridDot = UIColor(white: 1.0, alpha: 0.10)
    static let labelBackground = UIColor(hex: 0x111820, alpha: 0.92)
    static let inner1 = UIColor(hex: 0x22C55E)
    static let inner2 = UIColor(hex: 0xF59E0B)
    static let inner3 = UIColor(hex: 0xA855F7)
    static let inner4 = UIColor(hex: 0x14B8A6)
    static let keepoutColor = UIColor(hex: 0xFF6B6B)
    static let multiColor = UIColor(hex: 0x5EEAD4)
    static let highlightColor = UIColor(hex: 0x22D3EE)

    static func layerColor(_ layer: LayerID) -> UIColor {
        switch layer {
        case .topCopper: return topCopper
        case .inner1: return inner1
        case .inner2: return inner2
        case .inner3: return inner3
        case .inner4: return inner4
        case .bottomCopper: return bottomCopper
        case .topSilk: return silk
        case .bottomSilk: return UIColor(hex: 0x93A4B8)
        case .boardOutline: return outlineColor
        }
    }

    // MARK: Entry point

    static func draw(design: Design, viewport: Viewport, viewSize: Vec2, state: RenderState, in ctx: CGContext) {
        let viewW = CGFloat(viewSize.x)
        let viewH = CGFloat(viewSize.y)
        guard viewW > 1, viewH > 1 else { return }
        let bounds = CGRect(x: 0, y: 0, width: viewW, height: viewH)
        let scale = CGFloat(viewport.pointsPerMM)
        let cx = CGFloat(viewport.center.x)
        let cy = CGFloat(viewport.center.y)

        func sp(_ v: Vec2) -> CGPoint {
            CGPoint(
                x: (CGFloat(v.x) - cx) * scale + viewW / 2,
                y: (CGFloat(v.y) - cy) * scale + viewH / 2
            )
        }

        let visibleBox = viewport.visibleWorldBox(viewSize: viewSize).expanded(by: 3)

        // 0. 背景
        ctx.setFillColor(background.cgColor)
        ctx.fill(bounds)

        // 1. 板材底色（圆角矩形或任意多边形板框）
        let board = design.board
        let boardPath = boardUIPath(board: board, sp: sp, scale: scale)
        ctx.addPath(boardPath.cgPath)
        ctx.setFillColor(substrate.cgColor)
        ctx.fillPath()

        // 2. 栅格点
        if state.showGrid, state.grid > 0, scale > 2.5 {
            drawGridDots(design: design, state: state, viewport: viewport, visibleBox: visibleBox, sp: sp, ctx: ctx)
        }

        // 3. 板框
        if state.visibleLayers.contains(.boardOutline) {
            ctx.addPath(boardPath.cgPath)
            ctx.setStrokeColor(outlineColor.cgColor)
            ctx.setLineWidth(1.8)
            ctx.strokePath()
        }

        // 4. 铜箔层：自底向上绘制（底层 → 内层 → 顶层），每层含覆铜、泪滴与走线
        for layer in design.rules.activeCopperLayers.reversed() {
            drawPours(design: design, layer: layer, state: state, visibleBox: visibleBox, sp: sp, scale: scale, ctx: ctx)
            drawTeardrops(design: design, layer: layer, state: state, sp: sp, ctx: ctx)
            drawTracks(design: design, layer: layer, state: state, visibleBox: visibleBox, sp: sp, scale: scale, ctx: ctx)
        }

        // 5. 禁止区域
        drawKeepouts(design: design, state: state, sp: sp, scale: scale, ctx: ctx)

        // 6. 丝印（器件外框 + 位号/数值）
        if state.visibleLayers.contains(.topSilk) {
            drawSilkscreen(design: design, visibleBox: visibleBox, sp: sp, scale: scale, ctx: ctx)
            drawBoardTexts(design: design, sp: sp, scale: scale, ctx: ctx)
        }

        // 7. 焊盘与过孔
        let copperVisible = design.rules.activeCopperLayers.contains { state.visibleLayers.contains($0) }
        if copperVisible {
            drawPadsAndVias(design: design, state: state, visibleBox: visibleBox, sp: sp, scale: scale, ctx: ctx)
        }

        // 7.5 高亮同网络
        if let hid = state.highlightNetID {
            drawNetHighlight(design: design, netID: hid, state: state, sp: sp, scale: scale, ctx: ctx)
        }

        // 7.6 板框顶点手柄
        if !state.boardVertices.isEmpty {
            for (i, v) in state.boardVertices.enumerated() {
                let p = sp(v)
                ctx.setFillColor(UIColor(hex: 0x0B1220).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
                ctx.setStrokeColor(outlineColor.cgColor)
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
                ctx.setFillColor(outlineColor.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5))
                _ = i
            }
        }

        // 8. 飞线
        if state.showRatsnest && !state.airwires.isEmpty {
            drawRatsnest(state.airwires, sp: sp, ctx: ctx)
        }

        // 9. 选中高亮（单选 + 多选）
        if let selection = state.selection {
            drawSelection(selection, design: design, sp: sp, scale: scale, ctx: ctx)
        }
        if !state.multiSelection.isEmpty {
            drawMultiSelection(state.multiSelection, design: design, sp: sp, scale: scale, ctx: ctx)
        }
        if let marquee = state.marqueeRect {
            drawMarquee(marquee, sp: sp, ctx: ctx)
        }

        // 10. 走线预览
        if let draft = state.draftRoute {
            drawDraftRoute(draft, sp: sp, scale: scale, ctx: ctx)
        }

        // 10.5 工程内尺寸标注（0.5）
        for dim in design.dimensions {
            drawDimension(dim, sp: sp, ctx: ctx)
        }

        // 11. 测量
        if let m = state.measureDraft ?? state.measurement {
            drawMeasurement(m, sp: sp, ctx: ctx)
        }

        // 12. DRC 标记
        if state.showDRC && !state.violations.isEmpty {
            for violation in state.violations {
                let p = sp(violation.location)
                ctx.setFillColor(drcColor.withAlphaComponent(0.16).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24))
                ctx.setStrokeColor(drcColor.cgColor)
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24))
                drawText("!", at: CGPoint(x: p.x, y: p.y - 0.5), font: .systemFont(ofSize: 14, weight: .heavy), color: .white, centered: true, ctx: ctx)
            }
        }

        // 13. Apple Pencil 悬停落点
        if let hover = state.hoverWorld {
            var target = hover
            if state.tool == .via || state.tool == .place || state.tool == .route, state.grid > 0 {
                target = hover.snapped(grid: state.grid)
            }
            let p = sp(target)
            ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: p.x - 9, y: p.y))
            ctx.addLine(to: CGPoint(x: p.x + 9, y: p.y))
            ctx.move(to: CGPoint(x: p.x, y: p.y - 9))
            ctx.addLine(to: CGPoint(x: p.x, y: p.y + 9))
            ctx.strokePath()
            ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            drawLabel(String(format: "%.1f, %.1f mm", target.x, target.y), at: CGPoint(x: p.x, y: p.y + 24), textColor: .white, background: labelBackground, ctx: ctx)
        }
    }

    // MARK: Grid

    private static func drawGridDots(design: Design, state: RenderState, viewport: Viewport, visibleBox: Box, sp: (Vec2) -> CGPoint, ctx: CGContext) {
        let scale = CGFloat(viewport.pointsPerMM)
        var step = CGFloat(state.grid)
        while step * scale < 12 { step *= 2 }
        let stepD = Double(step)
        let boardBox = design.board.box
        let minX = Swift.max(visibleBox.minX, boardBox.minX)
        let maxX = Swift.min(visibleBox.maxX, boardBox.maxX)
        let minY = Swift.max(visibleBox.minY, boardBox.minY)
        let maxY = Swift.min(visibleBox.maxY, boardBox.maxY)
        guard minX < maxX, minY < maxY else { return }

        let startX = (minX / stepD).rounded(.up) * stepD
        let startY = (minY / stepD).rounded(.up) * stepD
        let path = CGMutablePath()
        var x = startX
        var count = 0
        while x <= maxX && count < 20_000 {
            var y = startY
            while y <= maxY {
                let p = sp(Vec2(x, y))
                path.addEllipse(in: CGRect(x: p.x - 1.0, y: p.y - 1.0, width: 2.0, height: 2.0))
                y += stepD
                count += 1
            }
            x += stepD
        }
        ctx.addPath(path)
        ctx.setFillColor(gridDot.cgColor)
        ctx.fillPath()
    }

    // MARK: Tracks

    private static func drawTracks(design: Design, layer: LayerID, state: RenderState, visibleBox: Box, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        guard state.visibleLayers.contains(layer) else { return }
        let color = layerColor(layer)
        // 非活动层稍微降低不透明度，突出当前布线层
        let routeLike = state.tool == .route || state.tool == .diffPair
        let alpha: CGFloat = (state.activeLayer == layer || !routeLike) ? 1.0 : 0.72

        ctx.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        for t in design.tracks where t.layer == layer {
            guard t.boundingBox.intersects(visibleBox) else { continue }
            ctx.setLineWidth(Swift.max(CGFloat(t.width) * scale, 1.2))
            ctx.move(to: sp(t.start))
            ctx.addLine(to: sp(t.end))
            ctx.strokePath()
        }
    }

    // MARK: Board path / pours / keepouts / teardrops / marquee

    private static func boardUIPath(board: BoardShape, sp: (Vec2) -> CGPoint, scale: CGFloat) -> UIBezierPath {
        if board.isCustomOutline {
            let pts = board.outlinePoints().map(sp)
            let path = UIBezierPath()
            if let first = pts.first {
                path.move(to: first)
                for q in pts.dropFirst() { path.addLine(to: q) }
                path.close()
            }
            return path
        }
        let boardRect = CGRect(
            x: sp(Vec2(0, 0)).x,
            y: sp(Vec2(0, 0)).y,
            width: CGFloat(board.width) * scale,
            height: CGFloat(board.height) * scale
        )
        let corner = CGFloat(Swift.min(board.cornerRadius, Swift.min(board.width, board.height) / 2)) * scale
        return UIBezierPath(roundedRect: boardRect, cornerRadius: corner)
    }

    private static func drawPours(design: Design, layer: LayerID, state: RenderState, visibleBox: Box, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        guard state.visibleLayers.contains(layer), !design.pours.isEmpty else { return }
        let color = layerColor(layer)
        // 铺铜轮廓（虚线）
        for pour in design.pours where pour.layer == layer {
            let pts = pour.outline.map(sp)
            guard let first = pts.first else { continue }
            ctx.saveGState()
            ctx.setStrokeColor(color.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.move(to: first)
            for q in pts.dropFirst() { ctx.addLine(to: q) }
            ctx.closePath()
            ctx.strokePath()
            ctx.restoreGState()
        }
        // 填充线（按层统一生成一次）
        let strokes = CopperPourEngine.allStrokes(design: design).filter { $0.layer == layer }
        guard !strokes.isEmpty else { return }
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setStrokeColor(color.withAlphaComponent(0.42).cgColor)
        for st in strokes {
            guard Box(st.start, st.end).intersects(visibleBox) else { continue }
            ctx.setLineWidth(Swift.max(CGFloat(st.width) * scale, 1.0))
            ctx.move(to: sp(st.start))
            ctx.addLine(to: sp(st.end))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawTeardrops(design: Design, layer: LayerID, state: RenderState, sp: (Vec2) -> CGPoint, ctx: CGContext) {
        guard design.rules.teardropsEnabled, state.visibleLayers.contains(layer) else { return }
        let tears = TeardropEngine.generate(design).filter { $0.layer == layer }
        guard !tears.isEmpty else { return }
        let color = layerColor(layer)
        ctx.setFillColor(color.withAlphaComponent(0.9).cgColor)
        for td in tears where td.points.count >= 3 {
            let pts = td.points.map(sp)
            ctx.move(to: pts[0])
            for q in pts.dropFirst() { ctx.addLine(to: q) }
            ctx.closePath()
            ctx.fillPath()
        }
    }

    private static func drawKeepouts(design: Design, state: RenderState, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        guard !design.keepouts.isEmpty else { return }
        for ko in design.keepouts {
            let pts = ko.outline.map(sp)
            guard let first = pts.first else { continue }
            ctx.saveGState()
            ctx.setFillColor(keepoutColor.withAlphaComponent(0.10).cgColor)
            ctx.setStrokeColor(keepoutColor.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1.6)
            ctx.setLineDash(phase: 0, lengths: [5, 3])
            ctx.move(to: first)
            for q in pts.dropFirst() { ctx.addLine(to: q) }
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
            ctx.restoreGState()
            if scale >= 6 {
                let c = sp(ko.centroid)
                drawLabel("禁布 · \(ko.name)", at: c, textColor: .white, background: keepoutColor.withAlphaComponent(0.85), ctx: ctx)
            }
        }
    }

    private static func drawMultiSelection(_ ids: Set<UUID>, design: Design, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(multiColor.cgColor)
        ctx.setLineWidth(2)
        ctx.setLineDash(phase: 0, lengths: [6, 3])
        for id in ids {
            guard let c = design.component(withID: id) else { continue }
            let bb = c.boundingBox.expanded(by: 0.35)
            let p0 = sp(Vec2(bb.minX, bb.minY))
            let p1 = sp(Vec2(bb.maxX, bb.maxY))
            let rect = CGRect(x: p0.x, y: p0.y, width: p1.x - p0.x, height: p1.y - p0.y)
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 7).cgPath)
            ctx.setFillColor(multiColor.withAlphaComponent(0.10).cgColor)
            ctx.drawPath(using: .fillStroke)
        }
        ctx.restoreGState()
    }

    private static func drawMarquee(_ box: Box, sp: (Vec2) -> CGPoint, ctx: CGContext) {
        let p0 = sp(Vec2(box.minX, box.minY))
        let p1 = sp(Vec2(box.maxX, box.maxY))
        let rect = CGRect(x: p0.x, y: p0.y, width: p1.x - p0.x, height: p1.y - p0.y)
        ctx.saveGState()
        ctx.setFillColor(multiColor.withAlphaComponent(0.10).cgColor)
        ctx.setStrokeColor(multiColor.cgColor)
        ctx.setLineWidth(1.6)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.addPath(UIBezierPath(rect: rect).cgPath)
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()
    }

    // MARK: Silkscreen

    private static func drawSilkscreen(design: Design, visibleBox: Box, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        ctx.setStrokeColor(silk.withAlphaComponent(0.82).cgColor)
        ctx.setFillColor(silk.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1.3)

        for c in design.components {
            guard c.boundingBox.intersects(visibleBox) else { continue }
            let topLeft = sp(Vec2(c.position.x - c.body.width / 2, c.position.y - c.body.height / 2))
            let w = CGFloat(c.body.width) * scale
            let h = CGFloat(c.body.height) * scale
            let rect = CGRect(x: topLeft.x, y: topLeft.y, width: w, height: h)
            let radius = Swift.min(3.5, Swift.min(w, h) * 0.1)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
            ctx.addPath(path.cgPath)
            ctx.strokePath()

            // 1 脚标记：在 1 号焊盘靠近器件中心一侧画一个小圆点
            if let p1 = c.pad(number: "1") {
                let toward = (c.position - p1.position)
                let len = toward.length
                if len > 1e-6 {
                    let marker = p1.position + toward * Swift.min(0.45, len * 0.45)
                    let mp = sp(marker)
                    ctx.fillEllipse(in: CGRect(x: mp.x - 2.4, y: mp.y - 2.4, width: 4.8, height: 4.8))
                }
            }
        }

        // 位号与数值
        guard scale >= 5 else { return }
        let refFont = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        let valueFont = UIFont.systemFont(ofSize: 9.0, weight: .regular)
        for c in design.components {
            guard c.boundingBox.intersects(visibleBox) else { continue }
            let center = sp(c.position)
            let halfH = CGFloat(c.body.height) / 2 * scale
            drawText(c.reference, at: CGPoint(x: center.x, y: center.y - halfH - 11), font: refFont, color: silk.withAlphaComponent(0.95), centered: true, ctx: ctx)
            drawText(c.value, at: CGPoint(x: center.x, y: center.y + halfH + 10), font: valueFont, color: silk.withAlphaComponent(0.68), centered: true, ctx: ctx)
        }
    }

    // MARK: Pads & Vias

    static func padPath(_ pad: Pad, sp: (Vec2) -> CGPoint, scale: CGFloat) -> UIBezierPath {
        let center = sp(pad.position)
        let w = CGFloat(pad.size.width) * scale
        let h = CGFloat(pad.size.height) * scale
        let rect = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
        switch pad.shape {
        case .circle:
            return UIBezierPath(ovalIn: rect)
        case .oval:
            return UIBezierPath(roundedRect: rect, cornerRadius: Swift.min(w, h) / 2)
        case .roundRect:
            let r = CGFloat(Swift.min(pad.cornerRadius, Swift.min(pad.size.width, pad.size.height) / 2)) * scale
            return UIBezierPath(roundedRect: rect, cornerRadius: r)
        case .rectangle:
            return UIBezierPath(rect: rect)
        }
    }

    private static func drawBoardTexts(design: Design, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        for t in design.texts where t.layer == .topSilk {
            let p = sp(t.position)
            let fontSize = CGFloat(max(6, t.size * Double(scale) * 1.25))
            ctx.saveGState()
            ctx.translateBy(x: p.x, y: p.y)
            ctx.rotate(by: CGFloat(-t.rotation * .pi / 180))
            drawText(t.text, at: CGPoint(x: 0, y: 0), font: .systemFont(ofSize: fontSize, weight: .medium), color: silk, centered: true, ctx: ctx)
            ctx.restoreGState()
        }
    }

    private static func drawNetHighlight(design: Design, netID: UUID, state: RenderState, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(highlightColor.withAlphaComponent(0.85).cgColor)
        ctx.setFillColor(highlightColor.withAlphaComponent(0.5).cgColor)
        ctx.setLineCap(.round)
        for t in design.tracks where t.netID == netID && state.visibleLayers.contains(t.layer) {
            ctx.setLineWidth(CGFloat(t.width) * scale + 3)
            ctx.move(to: sp(t.start))
            ctx.addLine(to: sp(t.end))
            ctx.strokePath()
        }
        for v in design.vias where v.netID == netID {
            let p = sp(v.position)
            let r = CGFloat(v.diameter / 2) * scale + 2
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        for c in design.components {
            for pad in c.pads where pad.netID == netID {
                let p = sp(pad.position)
                let w = CGFloat(pad.size.width) * scale + 4
                let h = CGFloat(pad.size.height) * scale + 4
                let rect = CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
                ctx.fillEllipse(in: rect)
            }
        }
        ctx.restoreGState()
    }

    private static func drawDimension(_ d: DimensionAnnotation, sp: (Vec2) -> CGPoint, ctx: CGContext) {
        let (a, b) = d.dimensionLine
        let p0 = sp(d.start), p1 = sp(d.end), pa = sp(a), pb = sp(b)
        ctx.saveGState()
        ctx.setStrokeColor(measureColor.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1.2)
        ctx.move(to: p0); ctx.addLine(to: pa)
        ctx.move(to: p1); ctx.addLine(to: pb)
        ctx.move(to: pa); ctx.addLine(to: pb)
        ctx.strokePath()
        // 箭头
        let ang = atan2(pb.y - pa.y, pb.x - pa.x)
        let al: CGFloat = 7
        for (pt, sign) in [(pa, CGFloat(1)), (pb, CGFloat(-1))] {
            ctx.move(to: pt)
            ctx.addLine(to: CGPoint(x: pt.x + cos(ang + CGFloat.pi) * al * sign * -1, y: pt.y + sin(ang + CGFloat.pi) * al * sign * -1))
            ctx.strokePath()
            let t1 = CGPoint(x: pt.x + cos(ang + 0.35) * al * sign, y: pt.y + sin(ang + 0.35) * al * sign)
            ctx.move(to: pt); ctx.addLine(to: t1)
            ctx.strokePath()
        }
        ctx.restoreGState()
        let mid = CGPoint(x: (pa.x + pb.x) / 2, y: (pa.y + pb.y) / 2)
        drawLabel(String(format: "%.2f mm", d.distance), at: CGPoint(x: mid.x, y: mid.y - 14), textColor: UIColor(hex: 0x1A1500), background: measureColor, ctx: ctx)
    }

    private static func drawPadsAndVias(design: Design, state: RenderState, visibleBox: Box, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        let topVisible = state.visibleLayers.contains(.topCopper)
        let bottomVisible = state.visibleLayers.contains(.bottomCopper) || state.visibleLayers.contains(where: { $0.isInnerCopper })

        for c in design.components {
            for p in c.pads {
                let onTop = topVisible && p.sits(on: .topCopper)
                let onBottom = bottomVisible && p.sits(on: .bottomCopper)
                guard onTop || onBottom else { continue }
                guard p.boundingBox.intersects(visibleBox) else { continue }

                let path = padPath(p, sp: sp, scale: scale)
                ctx.addPath(path.cgPath)
                ctx.setFillColor(padColor.cgColor)
                ctx.fillPath()

                if p.isThroughHole && p.drill > 0 {
                    let r = Swift.max(CGFloat(p.drill) * scale / 2, 0.9)
                    let center = sp(p.position)
                    ctx.setFillColor(holeColor.cgColor)
                    ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                }
            }
        }

        // 过孔（顶层 + 底层）
        for v in design.vias {
            guard v.boundingBox.intersects(visibleBox) else { continue }
            let center = sp(v.position)
            let r = Swift.max(CGFloat(v.diameter) * scale / 2, 1.6)
            ctx.setFillColor(padColor.cgColor)
            ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            let hr = Swift.max(CGFloat(v.drill) * scale / 2, 0.8)
            if hr < r - 0.6 {
                ctx.setFillColor(holeColor.cgColor)
                ctx.fillEllipse(in: CGRect(x: center.x - hr, y: center.y - hr, width: hr * 2, height: hr * 2))
            }
        }

        // 放大后显示焊盘编号
        if scale >= 15 {
            let font = UIFont.systemFont(ofSize: 8.5, weight: .medium)
            for c in design.components {
                for p in c.pads {
                    guard p.boundingBox.intersects(visibleBox) else { continue }
                    let pt = sp(p.position)
                    let offsetY = CGFloat(p.size.height) / 2 * scale + 8
                    drawText(p.number, at: CGPoint(x: pt.x, y: pt.y - offsetY), font: font, color: silk.withAlphaComponent(0.6), centered: true, ctx: ctx)
                }
            }
        }
    }

    // MARK: Ratsnest

    private static func drawRatsnest(_ airwires: [Airwire], sp: (Vec2) -> CGPoint, ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(ratsnest.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1.3)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        for w in airwires {
            ctx.move(to: sp(w.from))
            ctx.addLine(to: sp(w.to))
            ctx.strokePath()
        }
        ctx.restoreGState()

        ctx.setFillColor(ratsnest.cgColor)
        for w in airwires {
            let a = sp(w.from)
            let b = sp(w.to)
            ctx.fillEllipse(in: CGRect(x: a.x - 2.5, y: a.y - 2.5, width: 5, height: 5))
            ctx.fillEllipse(in: CGRect(x: b.x - 2.5, y: b.y - 2.5, width: 5, height: 5))
        }
    }

    // MARK: Selection

    private static func drawSelection(_ selection: Selection, design: Design, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        switch selection {
        case .component(let id):
            guard let c = design.component(withID: id) else { return }
            let bb = c.boundingBox.expanded(by: 0.35)
            let p0 = sp(Vec2(bb.minX, bb.minY))
            let p1 = sp(Vec2(bb.maxX, bb.maxY))
            let rect = CGRect(x: p0.x, y: p0.y, width: p1.x - p0.x, height: p1.y - p0.y)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 7)
            ctx.saveGState()
            ctx.setStrokeColor(selectionColor.cgColor)
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [7, 4])
            ctx.addPath(path.cgPath)
            ctx.strokePath()
            ctx.restoreGState()

        case .pad(let componentID, let padID):
            guard let p = design.component(withID: componentID)?.pad(withID: padID) else { return }
            let center = sp(p.position)
            let w = CGFloat(p.size.width) * scale + 12
            let h = CGFloat(p.size.height) * scale + 12
            let rect = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 7)
            ctx.saveGState()
            ctx.setStrokeColor(selectionColor.cgColor)
            ctx.setLineWidth(2.2)
            ctx.addPath(path.cgPath)
            ctx.strokePath()
            ctx.restoreGState()

        case .track(let id):
            guard let t = design.track(withID: id) else { return }
            let a = sp(t.start)
            let b = sp(t.end)
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setStrokeColor(selectionColor.withAlphaComponent(0.32).cgColor)
            ctx.setLineWidth(Swift.max(CGFloat(t.width) * scale + 8, 10))
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()
            ctx.setStrokeColor(selectionColor.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1.6)
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()
            ctx.restoreGState()
            ctx.setFillColor(selectionColor.cgColor)
            for pt in [a, b] {
                ctx.fillEllipse(in: CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7))
            }

        case .via(let id):
            guard let v = design.via(withID: id) else { return }
            let center = sp(v.position)
            let r = CGFloat(v.diameter) * scale / 2 + 7
            ctx.saveGState()
            ctx.setStrokeColor(selectionColor.cgColor)
            ctx.setLineWidth(2.2)
            ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ctx.restoreGState()
        }
    }

    // MARK: Draft route

    private static func drawDraftRoute(_ draft: DraftRoute, sp: (Vec2) -> CGPoint, scale: CGFloat, ctx: CGContext) {
        let pts = draft.path.map(sp)
        guard let first = pts.first, let last = pts.last, pts.count >= 2 else { return }
        let color = draft.layer == .bottomCopper ? bottomCopper : topCopper

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(color.withAlphaComponent(0.95).cgColor)
        ctx.setLineWidth(Swift.max(CGFloat(draft.width) * scale, 3))
        ctx.move(to: first)
        for p in pts.dropFirst() { ctx.addLine(to: p) }
        ctx.strokePath()

        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [4, 4])
        ctx.move(to: first)
        for p in pts.dropFirst() { ctx.addLine(to: p) }
        ctx.strokePath()
        ctx.restoreGState()

        // 起点 / 终点
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: last.x - 3.5, y: last.y - 3.5, width: 7, height: 7))
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(x: first.x - 4, y: first.y - 4, width: 8, height: 8))

        // 长度标签
        let mid = pts[pts.count / 2]
        drawLabel(String(format: "%.2f mm", draft.length), at: CGPoint(x: mid.x + 30, y: mid.y - 18), textColor: .white, background: labelBackground, ctx: ctx)
    }

    // MARK: Measurement

    private static func drawMeasurement(_ m: Measurement, sp: (Vec2) -> CGPoint, ctx: CGContext) {
        let a = sp(m.start)
        let b = sp(m.end)

        ctx.saveGState()
        ctx.setStrokeColor(measureColor.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [3, 3])
        ctx.move(to: a)
        ctx.addLine(to: CGPoint(x: b.x, y: a.y))
        ctx.addLine(to: b)
        ctx.addLine(to: CGPoint(x: a.x, y: b.y))
        ctx.addLine(to: a)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setStrokeColor(measureColor.cgColor)
        ctx.setLineWidth(1.8)
        ctx.move(to: a)
        ctx.addLine(to: b)
        ctx.strokePath()

        ctx.setFillColor(measureColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: a.x - 3.5, y: a.y - 3.5, width: 7, height: 7))
        ctx.fillEllipse(in: CGRect(x: b.x - 3.5, y: b.y - 3.5, width: 7, height: 7))

        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let text = String(format: "%.2f mm  ·  Δx %.2f  Δy %.2f", m.distance, m.dx, m.dy)
        drawLabel(text, at: CGPoint(x: mid.x, y: mid.y - 18), textColor: UIColor(hex: 0x1A1500), background: measureColor, ctx: ctx)
    }

    // MARK: Text helpers

    static func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor, centered: Bool, ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let ns = text as NSString
        let size = ns.size(withAttributes: attrs)
        let origin = centered
            ? CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
            : point
        ns.draw(in: CGRect(origin: origin, size: size), withAttributes: attrs)
    }

    static func drawLabel(_ text: String, at point: CGPoint, textColor: UIColor, background: UIColor, ctx: CGContext) {
        let font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let ns = text as NSString
        let size = ns.size(withAttributes: attrs)
        let padH: CGFloat = 7
        let padV: CGFloat = 4
        let rect = CGRect(
            x: point.x - size.width / 2 - padH,
            y: point.y - size.height / 2 - padV,
            width: size.width + padH * 2,
            height: size.height + padV * 2
        )
        let pill = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
        ctx.addPath(pill.cgPath)
        ctx.setFillColor(background.cgColor)
        ctx.fillPath()
        ns.draw(in: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), withAttributes: attrs)
    }
}