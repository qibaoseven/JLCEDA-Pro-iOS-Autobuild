import SwiftUI
import SwiftEDACore

/// Gerber 预览：把导出的每一层 Gerber 用内置解析器读回来后用 Canvas 叠层绘制（只读，不依赖外部 CAM）。
struct GerberPreviewSheet: View {
    let design: Design
    @Environment(\.dismiss) private var dismiss

    private struct PreviewLayer: Identifiable {
        let id: String
        let title: String
        let color: Color
        let primitives: [GerberPrimitive]
        let holes: [Vec2]
    }

    @State private var layers: [PreviewLayer] = []
    @State private var hidden: Set<String> = []
    @State private var generatedFileNames: [String] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                layerChips
                Divider().overlay(Color.white.opacity(0.08))
                if layers.isEmpty {
                    Spacer()
                    Text("没有可预览的图层")
                        .foregroundStyle(Color.edTextSecondary)
                    Spacer()
                } else {
                    GeometryReader { geo in
                        Canvas { context, size in
                            draw(in: &context, size: size)
                        }
                        .background(Color.edBackground)
                    }
                }
                Divider().overlay(Color.white.opacity(0.08))
                VStack(alignment: .leading, spacing: 4) {
                    Text("共解析 \(generatedFileNames.count) 个制造文件 · \(design.rules.activeCopperLayers.count) 个铜层 · 辅以简单向量重绘，生产前请用专业 CAM 复核")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.edTextTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("Gerber 预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
            }
            .onAppear { buildLayers() }
        }
        .preferredColorScheme(.dark)
    }

    private var layerChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(layers) { layer in
                    let off = hidden.contains(layer.id)
                    Button {
                        if off { hidden.remove(layer.id) } else { hidden.insert(layer.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(layer.color.opacity(off ? 0.25 : 1)).frame(width: 7, height: 7)
                            Text(layer.title)
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(off ? Color.edTextTertiary : Color.edTextPrimary)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Capsule().fill(Color.white.opacity(off ? 0.04 : 0.10)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func layerColor(for name: String) -> Color {
        if name.contains("F_Cu") { return Color(hex: 0xE5484D) }
        if name.contains("B_Cu") { return Color(hex: 0x3B82F6) }
        if name.contains("In1_Cu") { return Color(hex: 0x22C55E) }
        if name.contains("In2_Cu") { return Color(hex: 0xF59E0B) }
        if name.contains("In3_Cu") { return Color(hex: 0xA855F7) }
        if name.contains("In4_Cu") { return Color(hex: 0x14B8A6) }
        if name.contains("Edge_Cuts") { return Color(hex: 0xF2C94C) }
        if name.contains("PTH") { return Color(hex: 0xF8FAFC) }
        return Color(hex: 0xD5DCE6)
    }

    private func buildLayers() {
        let files = GerberExporter.export(design)
        generatedFileNames = files.map { $0.name }
        var result: [PreviewLayer] = []
        for f in files {
            if f.name.hasSuffix(".gbr") {
                let prims = GerberParser.parse(f.contents)
                let title: String
                if f.name.contains("F_Cu") { title = "F.Cu" }
                else if f.name.contains("B_Cu") { title = "B.Cu" }
                else if f.name.contains("Edge_Cuts") { title = "板框" }
                else if f.name.contains("In") {
                    title = (f.name.components(separatedBy: "-").last ?? f.name).replacingOccurrences(of: "_Cu.gbr", with: ".Cu")
                } else { title = f.name }
                result.append(PreviewLayer(id: f.name, title: title, color: layerColor(for: f.name), primitives: prims, holes: []))
            } else if f.name.hasSuffix(".drl") {
                var holes: [Vec2] = []
                for p in design.components.flatMap({ $0.pads }) where p.isThroughHole && p.drill > 0 { holes.append(p.position) }
                for v in design.vias { holes.append(v.position) }
                result.append(PreviewLayer(id: f.name, title: "PTH 钻孔", color: layerColor(for: f.name), primitives: [], holes: holes))
            }
        }
        layers = result
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize) {
        let pad: CGFloat = 26
        // 以板框尺寸为坐标系（Gerber 为 y 向上）
        let worldW = max(design.board.box.width, 1)
        let worldH = max(design.board.box.height, 1)
        let scale = min((size.width - pad * 2) / CGFloat(worldW), (size.height - pad * 2) / CGFloat(worldH))
        let originX = (size.width - CGFloat(worldW) * scale) / 2
        let originY = (size.height - CGFloat(worldH) * scale) / 2
        let box = design.board.box
        // Gerber 坐标 → 预览坐标：x 减去板框 minX；y（向上）翻转为板框高度 - y
        func map(_ p: Vec2) -> CGPoint {
            CGPoint(x: originX + CGFloat(p.x - box.minX) * scale, y: originY + CGFloat(box.maxY - p.y) * scale)
        }

        for layer in layers where !hidden.contains(layer.id) {
            let color = layer.color
            for prim in layer.primitives {
                switch prim {
                case .line(let a, let b, let ap):
                    var path = Path()
                    path.move(to: map(a))
                    path.addLine(to: map(b))
                    let w = max(CGFloat(ap.halfWidth * 2) * scale, 0.7)
                    ctx.stroke(path, with: .color(color.opacity(0.92)), style: StrokeStyle(lineWidth: w, lineCap: .round))
                case .flash(let at, let ap):
                    let c = map(at)
                    let w = max(CGFloat(ap.halfWidth * 2) * scale, 1.2)
                    let h = max(CGFloat(ap.halfHeight * 2) * scale, 1.2)
                    switch ap {
                    case .circle:
                        let rect = CGRect(x: c.x - w / 2, y: c.y - w / 2, width: w, height: w)
                        ctx.fill(Path(ellipseIn: rect), with: .color(color))
                    case .rectangle:
                        let rect = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
                        ctx.fill(Path(rect), with: .color(color))
                    case .obround:
                        let rect = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
                        let r = min(w, h) / 2
                        ctx.fill(Path(roundedRect: rect, cornerRadius: r), with: .color(color))
                    }
                case .region(let pts):
                    guard pts.count >= 3 else { continue }
                    var path = Path()
                    path.move(to: map(pts[0]))
                    for q in pts.dropFirst() { path.addLine(to: map(q)) }
                    path.closeSubpath()
                    ctx.fill(path, with: .color(color.opacity(0.92)))
                }
            }
            for hole in layer.holes {
                let c = map(Vec2(hole.x, design.board.height - hole.y))
                let r: CGFloat = 3.0
                let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                ctx.stroke(Path(ellipseIn: rect), with: .color(Color(hex: 0x080B10)), style: StrokeStyle(lineWidth: 2))
            }
        }
    }
}