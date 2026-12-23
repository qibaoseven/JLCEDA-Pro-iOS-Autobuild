import SwiftUI
import SwiftEDACore

/// 0.3 原理图编辑器（简化版）：把 PCB 映射为符号 + 导线 + 网络标签，支持点引脚→点引脚连线、
/// 拖动符号、放置符号/网络标签、运行 ERC、同步回 PCB。由顶部「原理图」按钮以 sheet 打开。
struct SchematicEditorScreen: View {
    @ObservedObject var model: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var schematic = Schematic()
    @State private var ercIssues: [ERCIssue] = []
    @State private var showERC = false
    @State private var zoom: CGFloat = 10
    @State private var pan: CGSize = .zero
    @State private var canvasSize: CGSize = .zero
    @State private var selectedSymbolID: UUID?
    @State private var draggingSymbol: UUID?
    @State private var dragOrigin: Vec2?
    @State private var dragStartWorld: Vec2?
    @State private var panOrigin: CGSize?
    @State private var panStartPoint: CGPoint?
    @State private var pendingPin: SchematicPinRef?
    @State private var pendingPinPos: Vec2?
    @State private var pinGestureHandled = false
    @State private var showLabelAlert = false
    @State private var labelText = ""
    @State private var hasLoaded = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                toolbar
                Divider().overlay(Color.white.opacity(0.08))
                GeometryReader { geo in
                    canvasView(size: geo.size)
                        .onAppear { canvasSize = geo.size }
                        .onChange(of: geo.size) { _, newSize in
                            canvasSize = newSize
                            if !hasLoaded {
                                hasLoaded = true
                                fitToContent(size: newSize)
                            }
                        }
                }
                if showERC {
                    ercPanel
                }
                hintBar
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("原理图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(FootprintLibrary.all) { tpl in
                            Button("\(tpl.name)（\(tpl.referencePrefix)）") { addSymbol(template: tpl) }
                        }
                    } label: {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.edAccent)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
            }
            .alert("添加网络标签", isPresented: $showLabelAlert) {
                TextField("网络名，如 GND / VCC", text: $labelText)
                Button("取消", role: .cancel) { labelText = "" }
                Button("放置") { addLabel() }
            } message: {
                Text(pendingPin == nil ? "标签会放在当前视图中心；放在引脚上可命名单个引脚的网络。" : "标签会贴到已选中的引脚 \(pendingPin?.reference ?? "")-\(pendingPin?.pinNumber ?? "")。")
            }
            .onAppear { loadSchematic() }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Top toolbar

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                toolButton("由 PCB 生成", icon: "arrow.triangle.2.circlepath", tint: Color.edAccent) { regenerateFromPCB() }
                toolButton("ERC", icon: "checkmark.shield", tint: Color(hex: 0xF59E0B)) { runERC() }
                toolButton("同步到 PCB", icon: "arrow.right.circle", tint: Color(hex: 0x22C55E)) { syncToPCB() }
                toolButton("适应", icon: "arrow.up.left.and.arrow.down.right", tint: Color(hex: 0x38BDF8)) { fitToContent(size: canvasSize) }
                toolButton("标签", icon: "tag", tint: Color(hex: 0xA855F7)) { showLabelAlert = true }
                if let sid = selectedSymbolID, let sym = schematic.symbol(withID: sid) {
                    toolButton("删除 \(sym.reference)", icon: "trash", tint: Color.edDanger) { deleteSymbol(sid) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func toolButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Capsule().fill(tint.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }

    private var hintBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.draw")
                .font(.system(size: 11))
                .foregroundStyle(Color.edTextTertiary)
            Text("点引脚 → 点另一个引脚 = 连导线；拖符号 = 移动；单指拖动空白 = 平移；双指缩放")
                .font(.system(size: 11))
                .foregroundStyle(Color.edTextTertiary)
                .lineLimit(2)
            Spacer(minLength: 0)
            if let p = pendingPin {
                Text("待连线：\(p.reference)-\(p.pinNumber)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.edAccent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.edAccent.opacity(0.16)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(hex: 0x0A0E14))
    }

    // MARK: - ERC panel

    private var ercPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: ercIssues.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ercIssues.isEmpty ? Color.edSuccess : Color.edWarning)
                Text(ercIssues.isEmpty ? "ERC 通过，没有发现问题" : "ERC 发现 \(ercIssues.count) 个问题（错误 \(ercIssues.filter { $0.severity == .error }.count)）")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.edTextPrimary)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { showERC = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.edTextSecondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            if !ercIssues.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(ercIssues) { issue in
                            HStack(alignment: .top, spacing: 6) {
                                Circle()
                                    .fill(issue.severity == .error ? Color.edDanger : Color.edWarning)
                                    .frame(width: 6, height: 6)
                                    .padding(.top, 5)
                                Text(issue.message)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.edTextSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: 130)
            }
        }
        .background(Color(hex: 0x0F141C))
    }

    // MARK: - Canvas

    private func canvasView(size: CGSize) -> some View {
        Canvas { context, _ in
            drawSchematic(in: &context, size: size)
        }
        .background(Color(hex: 0x0B1118))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in handleDragChanged(value, size: size) }
                .onEnded { value in handleDragEnded(value) }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    zoom = min(max(zoom * value.magnification, 3), 60)
                }
        )
    }

    // MARK: - Coordinate transform

    private func toScreen(_ world: Vec2) -> CGPoint {
        CGPoint(x: CGFloat(world.x) * zoom + pan.width, y: CGFloat(world.y) * zoom + pan.height)
    }

    private func toWorld(_ screen: CGPoint) -> Vec2 {
        Vec2(Double((screen.x - pan.width) / zoom), Double((screen.y - pan.height) / zoom))
    }

    private func contentBounds() -> Box {
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        func include(_ p: Vec2) {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        for s in schematic.symbols {
            include(Vec2(s.position.x - s.body.width / 2 - 3, s.position.y - s.body.height / 2 - 3))
            include(Vec2(s.position.x + s.body.width / 2 + 3, s.position.y + s.body.height / 2 + 3))
        }
        for w in schematic.wires { include(w.start); include(w.end) }
        for l in schematic.labels { include(l.position) }
        if !minX.isFinite || !minY.isFinite {
            return Box(center: Vec2(40, 30), size: Size2(80, 60))
        }
        return Box(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    private func fitToContent(size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        let b = contentBounds()
        let w = max(b.width, 10), h = max(b.height, 10)
        let z = min((size.width - 40) / CGFloat(w), (size.height - 40) / CGFloat(h))
        zoom = min(max(z, 3), 40)
        pan = CGSize(
            width: (size.width - CGFloat(w) * zoom) / 2 - CGFloat(b.minX) * zoom,
            height: (size.height - CGFloat(h) * zoom) / 2 - CGFloat(b.minY) * zoom
        )
    }

    // MARK: - Drawing

    private func drawSchematic(in ctx: inout GraphicsContext, size: CGSize) {
        // 背景网格（2.54mm 栅格点）
        let step: CGFloat = 2.54 * zoom
        if step >= 9 {
            var dots = Path()
            var wy = floor((-pan.height / zoom) / 2.54) * 2.54
            while CGFloat(wy) * zoom + pan.height < size.height + step {
                var wx = floor((-pan.width / zoom) / 2.54) * 2.54
                while CGFloat(wx) * zoom + pan.width < size.width + step {
                    let pt = toScreen(Vec2(wx, wy))
                    dots.addEllipse(in: CGRect(x: pt.x - 0.8, y: pt.y - 0.8, width: 1.6, height: 1.6))
                    wx += 2.54
                }
                wy += 2.54
            }
            ctx.fill(dots, with: .color(Color.white.opacity(0.08)))
        }

        // 导线
        for wire in schematic.wires {
            let a = toScreen(wire.start), b = toScreen(wire.end)
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            ctx.stroke(path, with: .color(Color(hex: 0x22C55E)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            for p in [a, b] {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.2, y: p.y - 2.2, width: 4.4, height: 4.4)), with: .color(Color(hex: 0x22C55E)))
            }
        }

        // 符号
        for sym in schematic.symbols {
            let origin = toScreen(sym.position)
            let halfW = CGFloat(sym.body.width / 2) * zoom
            let halfH = CGFloat(sym.body.height / 2) * zoom
            let bodyRect = CGRect(x: origin.x - halfW, y: origin.y - halfH, width: halfW * 2, height: halfH * 2)
            let isSel = selectedSymbolID == sym.id
            let bodyPath = Path(roundedRect: bodyRect, cornerRadius: 3)
            ctx.fill(bodyPath, with: .color(Color(hex: 0x1A2330)))
            ctx.stroke(bodyPath, with: .color(isSel ? Color.edAccent : Color(hex: 0x8FA3BF)), style: StrokeStyle(lineWidth: isSel ? 2.2 : 1.3))

            // 引脚
            for pin in sym.pins {
                let pos = sym.position + pin.offset
                let sp = toScreen(pos)
                let outward: CGFloat = pin.offset.x < 0 ? -1 : (pin.offset.x > 0 ? 1 : 0)
                let stubX = sp.x + outward * 1.6 * zoom
                var line = Path()
                line.move(to: sp)
                line.addLine(to: CGPoint(x: stubX, y: sp.y))
                ctx.stroke(line, with: .color(Color(hex: 0xD5DCE6)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                ctx.fill(Path(ellipseIn: CGRect(x: sp.x - 2.6, y: sp.y - 2.6, width: 5.2, height: 5.2)), with: .color(Color(hex: 0xD5DCE6)))

                // 焊盘号
                let isPending = pendingPin?.symbolID == sym.id && pendingPin?.pinNumber == pin.number
                if isPending {
                    ctx.stroke(Path(ellipseIn: CGRect(x: sp.x - 6, y: sp.y - 6, width: 12, height: 12)), with: .color(Color.edAccent), style: StrokeStyle(lineWidth: 2))
                }
                let numText = Text(pin.number).font(.system(size: 8.5, weight: .medium)).foregroundColor(Color(hex: 0x93A4BC))
                let tx = pin.offset.x < 0 ? sp.x + 5 : (pin.offset.x > 0 ? sp.x - 5 : sp.x)
                ctx.draw(numText, at: CGPoint(x: tx, y: sp.y - 1.8), anchor: pin.offset.x < 0 ? .bottomLeading : (pin.offset.x > 0 ? .bottomTrailing : .bottom))
            }

            // 位号与值
            ctx.draw(
                Text(sym.reference).font(.system(size: 11.5, weight: .bold)).foregroundColor(Color.edTextPrimary),
                at: CGPoint(x: origin.x, y: bodyRect.minY - 3),
                anchor: .bottom
            )
            ctx.draw(
                Text(sym.value).font(.system(size: 10)).foregroundColor(Color(hex: 0x93A4BC)),
                at: CGPoint(x: origin.x, y: bodyRect.maxY + 3),
                anchor: .top
            )
        }

        // 网络标签
        for label in schematic.labels {
            let p = toScreen(label.position)
            let bg = CGRect(x: p.x + 4, y: p.y - 17, width: CGFloat(label.name.count) * 7 + 12, height: 15)
            ctx.fill(Path(roundedRect: bg, cornerRadius: 3), with: .color(Color(hex: 0x3B2A5C)))
            ctx.draw(
                Text(label.name).font(.system(size: 9.5, weight: .semibold)).foregroundColor(Color(hex: 0xD8B4FE)),
                at: CGPoint(x: bg.minX + 6, y: bg.midY),
                anchor: .leading
            )
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(Color(hex: 0xD8B4FE)))
        }

        // ERC 标记
        if showERC {
            for issue in ercIssues {
                let p = toScreen(issue.location)
                let color = issue.severity == .error ? Color.edDanger : Color.edWarning
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(color), style: StrokeStyle(lineWidth: 2))
            }
        }
    }

    // MARK: - Gestures

    private func handleDragChanged(_ value: DragGesture.Value, size: CGSize) {
        if panOrigin == nil && draggingSymbol == nil && panStartPoint == nil && dragStartWorld == nil {
            if pinGestureHandled { return }
            let world = toWorld(value.startLocation)
            // 1) 先命中引脚（连线）
            if let (sym, pin) = pinHit(at: world) {
                pinGestureHandled = true
                let pos = sym.position + pin.offset
                let ref = SchematicPinRef(symbolID: sym.id, reference: sym.reference, pinNumber: pin.number)
                if let pending = pendingPin {
                    if pending == ref {
                        pendingPin = nil; pendingPinPos = nil
                    } else if let start = pendingPinPos {
                        addWire(from: start, to: pos)
                        pendingPin = nil; pendingPinPos = nil
                    } else {
                        pendingPin = ref; pendingPinPos = pos
                    }
                } else {
                    pendingPin = ref
                    pendingPinPos = pos
                    selectedSymbolID = sym.id
                }
                return
            }
            // 2) 命中符号本体（拖动 + 选中）
            if let sym = symbolHit(at: world) {
                selectedSymbolID = sym.id
                draggingSymbol = sym.id
                dragOrigin = sym.position
                dragStartWorld = world
                return
            }
            // 3) 空白：平移
            panStartPoint = value.startLocation
            panOrigin = pan
            return
        }
        if let id = draggingSymbol, let origin = dragOrigin, let startWorld = dragStartWorld {
            let world = toWorld(value.location)
            let pos = origin + (world - startWorld)
            if let idx = schematic.symbols.firstIndex(where: { $0.id == id }) {
                schematic.symbols[idx].position = pos
            }
        } else if let p0 = panStartPoint, let origin = panOrigin {
            pan = CGSize(width: origin.width + (value.location.x - p0.x), height: origin.height + (value.location.y - p0.y))
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        if let id = draggingSymbol, let idx = schematic.symbols.firstIndex(where: { $0.id == id }) {
            let moved = schematic.symbols[idx]
            let snapped = Vec2((moved.position.x / 2.54).rounded() * 2.54, (moved.position.y / 2.54).rounded() * 2.54)
            schematic.symbols[idx].position = snapped
            let snapshot = schematic
            model.applyDesignChange("移动原理图符号 \(moved.reference)", toast: false) { d in d.schematic = snapshot }
            _ = id
        }
        draggingSymbol = nil
        dragOrigin = nil
        dragStartWorld = nil
        panOrigin = nil
        panStartPoint = nil
        pinGestureHandled = false
    }

    private func pinHit(at world: Vec2) -> (SchematicSymbol, SchematicPin)? {
        let r = max(1.3, Double(15 / zoom))
        for sym in schematic.symbols {
            for pin in sym.pins {
                let pos = sym.position + pin.offset
                if pos.distance(to: world) <= r { return (sym, pin) }
            }
        }
        return nil
    }

    private func symbolHit(at world: Vec2) -> SchematicSymbol? {
        for sym in schematic.symbols.reversed() {
            if sym.bodyBox.expanded(by: 0.6).contains(world) { return sym }
        }
        return nil
    }

    // MARK: - Actions

    private func loadSchematic() {
        if let existing = model.design.schematic, !existing.symbols.isEmpty {
            schematic = existing
        } else {
            regenerateFromPCB()
        }
        DispatchQueue.main.async {
            fitToContent(size: canvasSize)
        }
    }

    private func regenerateFromPCB() {
        let s = SchematicEngine.generated(from: model.design)
        schematic = s
        selectedSymbolID = nil
        pendingPin = nil
        pendingPinPos = nil
        model.applyDesignChange("由 PCB 生成原理图", toast: false) { d in d.schematic = s }
        model.showToast("已由 PCB 生成原理图（\(s.symbols.count) 个符号）")
        if showERC { ercIssues = SchematicEngine.runERC(s) }
    }

    private func syncToPCB() {
        let snapshot = schematic
        var report = SchematicSyncReport()
        model.applyDesignChange("同步原理图到 PCB") { d in
            report = SchematicEngine.sync(schematic: snapshot, into: &d)
            d.schematic = snapshot
        }
        model.showToast("同步完成：新增 \(report.addedComponents.count) 个器件，更新 \(report.updatedPads) 个焊盘，新建 \(report.createdNets.count) 个网络")
    }

    private func runERC() {
        if schematic.symbols.isEmpty { regenerateFromPCB() }
        ercIssues = SchematicEngine.runERC(schematic)
        withAnimation(.easeOut(duration: 0.15)) { showERC = true }
        model.showToast(ercIssues.isEmpty ? "ERC 通过，没有发现问题" : "ERC 发现 \(ercIssues.count) 个问题")
    }

    private func addWire(from a: Vec2, to b: Vec2) {
        guard a.distance(to: b) > 0.3 else { return }
        var next = schematic
        next.wires.append(SchematicWire(start: a, end: b))
        schematic = next
        model.applyDesignChange("原理图连线", toast: false) { d in d.schematic = next }
        model.showToast("已连接导线")
    }

    private func addLabel() {
        let name = labelText.trimmingCharacters(in: .whitespacesAndNewlines)
        labelText = ""
        guard !name.isEmpty else { return }
        var next = schematic
        var pos: Vec2
        if let pp = pendingPinPos {
            pos = pp
        } else if let sid = selectedSymbolID, let sym = schematic.symbol(withID: sid), let pin = sym.pins.first {
            pos = sym.position + pin.offset
        } else {
            pos = toWorld(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
        }
        // 同一位置已存在同名标签则不重复添加
        if !next.labels.contains(where: { $0.name == name && $0.position.distance(to: pos) < 0.05 }) {
            next.labels.append(SchematicNetLabel(name: name, position: pos))
        }
        schematic = next
        pendingPin = nil
        pendingPinPos = nil
        model.applyDesignChange("添加网络标签 \(name)", toast: false) { d in d.schematic = next }
        model.showToast("已添加网络标签 \(name)")
    }

    private func addSymbol(template: PartTemplate) {
        let centerWorld = toWorld(CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
        let snapped = Vec2((centerWorld.x / 2.54).rounded() * 2.54, (centerWorld.y / 2.54).rounded() * 2.54)
        var next = schematic
        let ref = nextReference(prefix: template.referencePrefix, in: next)
        let sym = SymbolLibrary.symbol(for: template, reference: ref, at: snapped)
        next.symbols.append(sym)
        schematic = next
        selectedSymbolID = sym.id
        model.applyDesignChange("原理图放置 \(ref)", toast: false) { d in d.schematic = next }
        model.showToast("已放置符号 \(ref)（\(template.name)）")
    }

    private func deleteSymbol(_ id: UUID) {
        guard let sym = schematic.symbol(withID: id) else { return }
        var next = schematic
        let pinPositions = sym.pinPositions.map { $0.position }
        next.symbols.removeAll { $0.id == id }
        // 同时移除连到该符号引脚上的导线
        next.wires.removeAll { w in
            pinPositions.contains(where: { $0.distance(to: w.start) < 0.05 || $0.distance(to: w.end) < 0.05 })
        }
        schematic = next
        selectedSymbolID = nil
        pendingPin = nil
        pendingPinPos = nil
        model.applyDesignChange("原理图删除 \(sym.reference)", toast: false) { d in d.schematic = next }
        model.showToast("已删除符号 \(sym.reference)")
    }

    private func nextReference(prefix: String, in schematic: Schematic) -> String {
        let existing = Set(schematic.symbols.map { $0.reference.uppercased() })
        var i = 1
        while existing.contains("\(prefix)\(i)".uppercased()) { i += 1 }
        return "\(prefix)\(i)"
    }
}