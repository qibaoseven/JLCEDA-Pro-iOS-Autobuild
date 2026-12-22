import UIKit
import SwiftEDACore

/// 离屏渲染 PCB 快照（与画布共用 `BoardRenderer`）。
enum BoardSnapshot {

    /// 渲染一张 PNG。默认 2000×1400，适合分享或贴进文档。
    @MainActor
    static func renderPNG(
        design: Design,
        visibleLayers: Set<LayerID> = Set(LayerID.allCases),
        showGrid: Bool = true,
        showRatsnest: Bool = true,
        showDRC: Bool = true,
        pixelSize: CGSize = CGSize(width: 2000, height: 1400)
    ) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)

        let viewSize = Vec2(Double(pixelSize.width), Double(pixelSize.height))
        var viewport = Viewport()
        viewport.fit(box: design.board.box.expanded(by: 3), viewSize: viewSize, padding: 140)

        let state = RenderState(
            visibleLayers: visibleLayers,
            selection: nil,
            draftRoute: nil,
            measurement: nil,
            measureDraft: nil,
            hoverWorld: nil,
            showGrid: showGrid,
            showRatsnest: showRatsnest,
            showDRC: showDRC,
            airwires: showRatsnest ? design.airwires() : [],
            violations: showDRC ? DRCEngine.check(design) : [],
            grid: design.rules.grid,
            tool: .select
        )

        let image = renderer.image { ctx in
            BoardRenderer.draw(design: design, viewport: viewport, viewSize: viewSize, state: state, in: ctx.cgContext)
        }
        return image.pngData()
    }
}