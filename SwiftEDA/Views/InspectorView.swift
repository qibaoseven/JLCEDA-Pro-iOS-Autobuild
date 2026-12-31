import SwiftUI
import SwiftEDACore

/// 右侧上下文检查器：
/// - 有选中对象 → 显示对象属性与操作
/// - 否则按当前工具显示工具选项（布线设置 / 放置 / 测量 / 过孔 / 批注）
/// - 「选择」工具下显示工程概览（统计、飞线、DRC、栅格）
struct InspectorView: View {
    @ObservedObject var model: EditorViewModel
    let onOpenPartPicker: () -> Void
    let onOpenDRC: () -> Void
    @State private var freeAngle: Double = 30
    @State private var quickText = ""

    var body: some View {
        ScrollView(showsIndicators: false) {
            Group {
                if !model.multiSelection.isEmpty && model.selection == nil {
                    multiSelectCard
                } else if let content = model.inspectorContent {
                    VStack(spacing: 10) {
                        SelectionCard(content: content) { action in
                            model.perform(action)
                        }
                        if isComponentSelection { componentExtrasCard }
                    }
                } else {
                    switch model.tool {
                    case .route:
                        routeCard
                    case .diffPair:
                        diffPairCard
                    case .place:
                        placeCard
                    case .measure:
                        measureCard
                    case .via:
                        viaCard
                    case .pour:
                        pourCard
                    case .keepout:
                        keepoutCard
                    case .boxSelect:
                        boxSelectCard
                    case .annotate:
                        annotateCard
                    case .select:
                        VStack(spacing: 10) {
                            overviewCard
                            boardToolsCard
                        }
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .sheet(isPresented: $model.showVersionHistory) { VersionHistorySheet(model: model) }
        .sheet(isPresented: $model.showStackupEditor) { StackupEditorSheet(model: model) }
        .sheet(isPresented: $model.showRulesEditor) { RulesEditorSheet(model: model) }
        .sheet(isPresented: $model.showPanelize) { PanelizeSheet(model: model) }
        .sheet(isPresented: $model.showFootprintEditor) { FootprintEditorSheet(model: model) }
    }

    // MARK: - Multi-select card

    private var multiSelectCard: some View {
        card {
            cardTitle(icon: "rectangle.dashed", title: "多选器件（\(multiSelectionRefs.count) 个）")
            Text(multiSelectionRefs.prefix(12).joined(separator: "、") + (multiSelectionRefs.count > 12 ? " …" : ""))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.edTextSecondary)
                .fixedSize(horizontal: false, vertical: true)

            smallLabel("复制 / 阵列")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                actionChip("复制 ⌘C", "doc.on.doc") { model.copySelection() }
                actionChip("粘贴 ⌘V", "doc.on.clipboard") { model.pasteClipboard() }
                actionChip("加一份 ⌘D", "plus.square.on.square") { model.duplicateSelection() }
                actionChip("横排 ×3", "square.grid.3x1.below.line.grid.1x2") { model.arraySelection(columns: 3, rows: 1, dx: 10, dy: 10) }
                actionChip("竖排 ×3", "square.grid.1x2.below.line.grid.1x2") { model.arraySelection(columns: 1, rows: 3, dx: 10, dy: 10) }
                actionChip("3×3 阵列", "square.grid.3x3") { model.arraySelection(columns: 3, rows: 3, dx: 12, dy: 12) }
            }

            smallLabel("对齐")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(AlignMode.allCases, id: \.self) { mode in
                    ChoiceChip(title: mode.title, isSelected: false) { model.alignSelection(mode) }
                }
            }

            smallLabel("等距分布 / 翻转")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                actionChip("水平等距", "arrow.left.and.right") { model.distributeSelection(.horizontal) }
                actionChip("垂直等距", "arrow.up.and.down") { model.distributeSelection(.vertical) }
                actionChip("水平翻转", "arrow.left.arrow.right") { model.flipSelection(horizontal: true) }
                actionChip("垂直翻转", "arrow.up.arrow.down") { model.flipSelection(horizontal: false) }
            }

            smallLabel("0.4 新增：翻面 / 蛇形等长")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                actionChip("翻转顶/底层", "arrow.triangle.2.circlepath") { model.flipSelectedComponentsSide() }
                actionChip("蛇形等长", "waveform.path") { model.tuneLengths() }
            }

            Divider().overlay(Color.white.opacity(0.08))
            actionChip("删除所选", "trash") { model.deleteSelection() }
            actionChip("取消选择", "xmark") { model.clearSelection() }
            hint("阵列间距固定为 10 mm / 12 mm；拖动选框可重新框选，点按器件可加选/取消。")
        }
    }

    private var multiSelectionRefs: [String] {
        model.design.components.filter { model.multiSelection.contains($0.id) }.map { $0.reference }
    }

    // MARK: - Box select

    private var boxSelectCard: some View {
        card {
            cardTitle(icon: "rectangle.dashed", title: "框选多选")
            bullet("在画布上拖出选框：包围盒与选框相交的器件全部选中")
            bullet("点按某个器件：加选 / 取消选中")
            bullet("快捷键：⌘A 全选器件 · ⌘C 复制 · ⌘V 粘贴 · ⌘D 复制一份 · Delete 删除")
            actionChip("全选器件 ⌘A", "rectangle.dashed.and.paperclip") { model.selectAllComponents() }
            hint("选中后右侧会显示批量操作：复制、阵列、对齐、等距分布、翻转、删除。")
        }
    }

    // MARK: - Diff pair

    private var diffPairCard: some View {
        card {
            cardTitle(icon: "arrow.left.arrow.right", title: "差分对布线")
            let candidates = model.diffPairCandidates
            if candidates.isEmpty {
                Text("没有自动识别到差分网络（命名如 USB_P / USB_N、D+ / D-）")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.edTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                smallLabel("自动识别的候选（点按选用）")
                ForEach(candidates) { pair in
                    let selected = model.diffPairNetA == pair.netA.id && model.diffPairNetB == pair.netB.id
                    ChoiceChip(title: "\(pair.netA.name) ↔ \(pair.netB.name)", isSelected: selected) {
                        model.diffPairNetA = pair.netA.id
                        model.diffPairNetB = pair.netB.id
                        model.showToast("差分对：\(pair.netA.name) ↔ \(pair.netB.name)")
                    }
                }
            }

            smallLabel("手动选择")
            HStack(spacing: 6) {
                netMenu(title: "正端: " + netName(model.diffPairNetA)) { id in model.diffPairNetA = id }
                netMenu(title: "负端: " + netName(model.diffPairNetB)) { id in model.diffPairNetB = id }
            }

            if let a = model.diffPairNetA, let b = model.diffPairNetB {
                Text("当前：\(model.design.netName(for: a)) ↔ \(model.design.netName(for: b)) · 线宽 \(model.routeWidth.fixed(2)) · 间距 \(model.design.rules.clearance.fixed(2)) mm")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.edTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    actionChip("仅登记差分对", "list.bullet.rectangle") {
                        model.registerDifferentialPair(netA: a, netB: b, width: model.routeWidth, gap: model.design.rules.clearance, layer: model.activeLayer.isCopper ? model.activeLayer : .topCopper)
                    }
                }
            } else {
                hint("请先选择两条网络。")
            }
            if !model.design.diffPairs.isEmpty {
                smallLabel("已登记差分对")
                ForEach(model.design.diffPairs) { dp in
                    infoRow(dp.name, "\(dp.width.fixed(2))/\(dp.gap.fixed(2)) mm · \(dp.layer.shortName)")
                }
            }
            hint("选择网络后，在画布上从起始焊盘按住拖动一条中心线，松手即生成等距双线；拐角自动斜接，间距取设计规则 clearance。")
        }
    }

    private func netName(_ id: UUID?) -> String {
        guard let id else { return "未选" }
        return model.design.netName(for: id)
    }

    private func netMenu(title: String, onPick: @escaping (UUID) -> Void) -> some View {
        Menu {
            ForEach(model.design.nets) { net in
                Button(net.name) { onPick(net.id) }
            }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.edTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
    }

    // MARK: - Pour / Keepout

    private var pourCard: some View {
        card {
            cardTitle(icon: "square.dashed.inset.filled", title: "铺铜")
            infoRow("铺铜网络", model.design.net(withName: "GND") != nil ? "GND" : "自动新建 GND")
            infoRow("所在层", model.activeLayer.isCopper ? "\(model.activeLayer.displayName)（\(model.activeLayer.shortName)）" : "顶层 F.Cu")
            infoRow("填充线宽", "\(max(model.routeWidth, 0.25).fixed(2)) mm")
            smallLabel("填充间距")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach([0.0, 0.5, 0.8, 1.2], id: \.self) { sp in
                    ChoiceChip(title: sp == 0 ? "实心" : sp.fixed(1), isSelected: abs(model.pourHatchSpacing - sp) < 1e-6) {
                        model.pourHatchSpacing = sp
                    }
                }
            }
            infoRow("已有铺铜", "\(model.design.pours.count) 块")
            if !model.design.pours.isEmpty {
                actionChip("清除全部铺铜", "trash") {
                    model.applyDesignChange("已清除全部铺铜") { $0.pours.removeAll() }
                }
            }
            hint("在画布上拖出矩形区域即可铺铜：填充线自动裁剪到区域内，并避开不同网络的焊盘 / 过孔 / 走线与禁布区。")
        }
    }

    private var keepoutCard: some View {
        card {
            cardTitle(icon: "nosign", title: "禁止区域（Keepout）")
            bullet("区域内禁止走线、过孔与铺铜")
            bullet("DRC 会检查走线 / 过孔是否违规进入禁布区")
            bullet("自动布线（A*）也会避开禁布区")
            infoRow("已有禁布区", "\(model.design.keepouts.count) 个")
            if !model.design.keepouts.isEmpty {
                actionChip("清除全部禁布区", "trash") {
                    model.applyDesignChange("已清除全部禁止区域") { $0.keepouts.removeAll() }
                }
            }
            hint("在画布上拖出矩形区域即可放置禁止区域。")
        }
    }

    // MARK: - Board tools card（选择工具下显示）

    private var boardToolsCard: some View {
        card {
            cardTitle(icon: "wrench.and.screwdriver", title: "板级工具")

            smallLabel("铜层数（多层板）")
            HStack(spacing: 6) {
                ForEach([2, 4, 6], id: \.self) { n in
                    ChoiceChip(title: "\(n) 层", isSelected: model.design.rules.copperLayerCount == n) {
                        model.setCopperLayerCount(n)
                    }
                }
            }

            smallLabel("布线增强")
            HStack(spacing: 6) {
                ChoiceChip(title: "泪滴 \(model.design.rules.teardropsEnabled ? "开" : "关")", isSelected: model.design.rules.teardropsEnabled) {
                    model.setTeardrops(!model.design.rules.teardropsEnabled)
                }
                ChoiceChip(title: "推挤 \(model.design.rules.pushShoveEnabled ? "开" : "关")", isSelected: model.design.rules.pushShoveEnabled) {
                    model.setPushShove(!model.design.rules.pushShoveEnabled)
                }
            }

            smallLabel("自动布线（OpenRouting 引擎 · 多轮拆线重布 · DSN/SES 兼容）")
            Button {
                model.runAutoroute()
            } label: {
                HStack(spacing: 6) {
                    if model.isAutorouting {
                        ProgressView().controlSize(.small).tint(Color.edAccentDark)
                    } else {
                        Image(systemName: "wand.and.stars").font(.system(size: 12, weight: .semibold))
                    }
                    Text(model.isAutorouting ? "自动布线中…" : "一键自动布线（未布通飞线）")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(Color.edAccentDark)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.edAccent))
            }
            .buttonStyle(.plain)
            .disabled(model.isAutorouting)
            if model.isAutorouting, let progress = model.autorouteProgress {
                Text(progress)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.edAccentDark)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let report = model.lastAutorouteReport {
                Text(report)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.edTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            smallLabel("层叠与阻抗（0.4）")
            let st = model.currentStackup
            infoRow("总厚度", String(format: "%.2f mm", st.totalThickness))
            infoRow("外层介质", String(format: "%.2f mm · εr %.1f", st.topDielectric.height, st.topDielectric.er))
            infoRow("50Ω 微带线宽", String(format: "%.2f mm（1oz·外层）", ImpedanceEngine.width(forTarget: 50, height: st.topDielectric.height, er: st.topDielectric.er)))
            if st.layers.count >= 4 {
                let inner = st.innerDielectric
                infoRow("50Ω 带状线宽", String(format: "%.2f mm（内层）", ImpedanceEngine.width(forTarget: 50, height: inner.height, er: inner.er, isStripline: true)))
            }

            smallLabel("网络类（0.4）")
            if model.design.rules.netClasses.isEmpty {
                hint("尚未定义网络类。AI 可用 set_net_class 创建（电源/差分/时钟预设）。")
            } else {
                ForEach(model.design.rules.netClasses) { nc in
                    infoRow(nc.name, String(format: "线宽 %.2f · 间距 %.2f mm", nc.trackWidth ?? 0, nc.clearance ?? 0))
                }
            }

            smallLabel("制造检查 / 等长（0.4）")
            HStack(spacing: 6) {
                actionChip("DFM 可制造性检查", "checklist") { model.runDFM() }
                actionChip("蛇形等长", "waveform.path") { model.tuneLengths() }
            }

            smallLabel("0.5 新增：丝印文字 / 板框 / 高亮 / 拼板 / 规则")
            HStack(spacing: 6) {
                TextField("丝印文字，如 REV 1.0", text: $quickText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.edTextPrimary)
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.35)))
                Button {
                    let text = quickText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    let center = model.cursorWorld ?? model.design.board.box.center
                    model.addBoardText(text, at: center, size: 1.5, layer: model.activeLayer == .bottomCopper ? .bottomSilk : .topSilk)
                    quickText = ""
                } label: {
                    Image(systemName: "text.badge.plus").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.edAccentDark)
                        .frame(width: 44, height: 32)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.edAccent))
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                actionChip(model.editingBoardOutline ? "退出板框编辑" : "编辑板框顶点", "square.on.square.dashed") { model.toggleBoardOutlineEdit() }
                actionChip(model.highlightNetID == nil ? "高亮同网络" : "取消高亮", "lightbulb") { model.toggleHighlightForSelection() }
                actionChip("版本历史（\(VersionStore.shared.snapshots.count)）", "clock.arrow.circlepath") { model.showVersionHistory = true }
                actionChip("层叠编辑器", "square.3.layers.3d") { model.showStackupEditor = true }
                actionChip("自定义 DRC / ERC", "slider.horizontal.3") { model.showRulesEditor = true }
                actionChip("拼板 Panelize", "square.grid.2x2") { model.showPanelize = true }
                actionChip("用户封装库", "shippingbox") { model.showFootprintEditor = true }
                actionChip(model.isAutorouting ? "自动流程中…" : "一键自动流程", "wand.and.stars") { model.runAutoFlow() }
            }
            infoRow("自动打孔 / 丝印文字 / 标注", "\(model.design.rules.autoViaEnabled ? "开" : "关") · \(model.design.texts.count) 条 · \(model.design.dimensions.count) 个")
            infoRow("自定义 DRC 规则", "\(model.design.rules.customRules.filter(\.enabled).count) 条启用")
            hint("尺寸标注：用「测量」工具量距后自动写入工程；板框编辑：拖顶点改形、点边线插顶点（鼠标/手指/Pencil 均可）。")

            Divider().overlay(Color.white.opacity(0.08))
            statusRow(icon: "square.dashed.inset.filled", tint: Color.edAccent, title: "铺铜", value: "\(model.design.pours.count) 块")
            statusRow(icon: "nosign", tint: Color.edDanger, title: "禁布区", value: "\(model.design.keepouts.count) 个")
            statusRow(icon: "arrow.left.arrow.right", tint: Color.edWarning, title: "差分对", value: "\(model.design.diffPairs.count) 对")
            statusRow(icon: "point.3.connected.trianglepath.dotted", tint: Color.edSuccess, title: "原理图", value: model.design.schematic.map { "\($0.symbols.count) 个符号" } ?? "未生成")
            hint("原理图在顶栏「原理图」按钮打开；导出面板可预览 Gerber / 3D 并一键生成下单资料包。")
        }
    }

    private func actionChip(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(Color.edTextPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.07)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Component extras (0.4)

    private var isComponentSelection: Bool {
        switch model.selection {
        case .component(_)?, .pad(_, _)?: return true
        default: return false
        }
    }

    /// 组件选中时的附加操作：任意角度旋转、翻面、蛇形等长。
    private var componentExtrasCard: some View {
        card {
            cardTitle(icon: "rotate.3d", title: "自由旋转 / 等长")
            HStack(spacing: 8) {
                Text("角度")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.edTextSecondary)
                Slider(value: $freeAngle, in: 0...360, step: 5)
                    .tint(Color.edAccent)
                Text("\(Int(freeAngle))°")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.edTextPrimary)
                    .frame(width: 40, alignment: .trailing)
            }
            HStack(spacing: 6) {
                actionChip("逆时针 \(Int(freeAngle))°", "rotate.left") { model.rotateSelection(byDegrees: -freeAngle) }
                actionChip("顺时针 \(Int(freeAngle))°", "rotate.right") { model.rotateSelection(byDegrees: freeAngle) }
            }
            actionChip("翻转到另一面（顶 ↔ 底层）", "arrow.triangle.2.circlepath") { model.flipSelectedComponentsSide() }
            actionChip("蛇形等长（差分对）", "waveform.path") { model.tuneLengths() }
            hint("任意角度旋转：焊盘位置按角度精确旋转，适合贴片斜放（如 45°）；翻面会把焊盘切到底层并左右镜像。")
        }
    }

    // MARK: - Route options

    private var routeCard: some View {
        card {
            cardTitle(icon: "scribble", title: "布线设置")

            smallLabel("布线层")
            HStack(spacing: 6) {
                ChoiceChip(title: "顶层 F.Cu", isSelected: model.activeLayer == .topCopper, tint: Color(hex: 0xE5484D)) {
                    model.activeLayer = .topCopper
                }
                ChoiceChip(title: "底层 B.Cu", isSelected: model.activeLayer == .bottomCopper, tint: Color(hex: 0x3B82F6)) {
                    model.activeLayer = .bottomCopper
                }
            }

            smallLabel("线宽（mm）")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach([0.2, 0.25, 0.3, 0.4, 0.5, 0.6], id: \.self) { w in
                    ChoiceChip(title: w.fixed(2), isSelected: abs(model.routeWidth - w) < 0.0001) {
                        model.routeWidth = w
                    }
                }
            }

            smallLabel("走线方式")
            HStack(spacing: 6) {
                ForEach(RoutingMode.allCases, id: \.self) { mode in
                    ChoiceChip(title: mode == .angle45 ? "45° 折线" : "任意角度", isSelected: model.routingMode == mode) {
                        model.routingMode = mode
                    }
                }
            }

            hint("从焊盘起笔自动继承网络；拖动中实时显示长度，松手完成布线。")
        }
    }

    // MARK: - Place

    private var placeCard: some View {
        card {
            cardTitle(icon: "square.grid.2x2", title: "放置器件")
            if let tpl = model.activeTemplate {
                Text(tpl.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.edTextPrimary)
                infoRow("封装", tpl.footprint)
                infoRow("类型", tpl.mountLabel)
                infoRow("焊盘", "\(tpl.padCount) 个")
                infoRow("默认值", tpl.defaultValue)
                infoRow("丝印尺寸", "\(tpl.body.width.fixed(1)) × \(tpl.body.height.fixed(1)) mm")
            } else {
                Text("尚未选择器件")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.edTextSecondary)
            }

            Button {
                onOpenPartPicker()
            } label: {
                Label("选择 / 更换器件", systemImage: "square.grid.2x2")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.edAccentDark)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.edAccent))
            }
            .buttonStyle(.plain)

            hint("点按画布放置，位置吸附 \(model.design.rules.grid.fixed(2)) mm 栅格；每个焊盘自动分配独立网络。")
        }
    }

    // MARK: - Measure

    private var measureCard: some View {
        card {
            cardTitle(icon: "ruler", title: "测量")
            if let m = model.measureDraft ?? model.measurement {
                Text("\(m.distance.fixed(2)) mm")
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.edWarning)
                Text("≈ \(Int(m.mil.rounded())) mil")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.edTextSecondary)
                Divider().overlay(Color.white.opacity(0.08))
                infoRow("Δx", "\(m.dx.fixed(2)) mm")
                infoRow("Δy", "\(m.dy.fixed(2)) mm")
                infoRow("起点", "X \(m.start.x.fixed(2))  Y \(m.start.y.fixed(2))")
                infoRow("终点", "X \(m.end.x.fixed(2))  Y \(m.end.y.fixed(2))")
            } else {
                Text("在画布上按住并拖动测量两点距离，松手后保留最近一次结果。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.edTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            hint("自动吸附焊盘 / 过孔中心与栅格交点。")
        }
    }

    // MARK: - Via

    private var viaCard: some View {
        card {
            cardTitle(icon: "circle.circle", title: "过孔设置")
            infoRow("外径", "\(model.design.rules.viaDiameter.fixed(2)) mm")
            infoRow("钻孔", "\(model.design.rules.viaDrill.fixed(2)) mm")
            infoRow("焊环", "\(((model.design.rules.viaDiameter - model.design.rules.viaDrill) / 2).fixed(2)) mm")
            infoRow("连接", "F.Cu ↔ B.Cu（贯通）")
            hint("点按画布放置，位置吸附 \(model.design.rules.grid.fixed(2)) mm 栅格；落在走线、焊盘或过孔上时自动继承网络。")
        }
    }

    // MARK: - Annotate

    private var annotateCard: some View {
        card {
            cardTitle(icon: "pencil.tip", title: "Apple Pencil 批注")
            bullet("用 Pencil 书写，系统工具面板可选钢笔 / 荧光笔 / 橡皮 / 颜色")
            bullet("压感、倾斜与防误触由 PencilKit 原生提供")
            bullet("Pencil Pro 轻捏：呼出 / 收起快捷面板；双击笔杆：切回上一个工具")
            bullet("笔迹以 PKDrawing 数据写回工程，随 .swifteda 文件保存")

            Toggle(isOn: $model.allowFingerAnnotation) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("允许手指绘制")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.edTextPrimary)
                    Text(model.allowFingerAnnotation ? "手指单指书写，双指捏合缩放" : "仅 Pencil 落笔；手指单指平移、双指缩放")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.edTextTertiary)
                }
            }
            .tint(Color.edAccent)

            hint("批注图层始终显示在铜箔之上，不参与 DRC 与制造导出。")
        }
    }

    // MARK: - Project overview

    private var overviewCard: some View {
        card {
            cardTitle(icon: "chart.bar.doc.horizontal", title: "工程概览")

            let stats = model.design.stats
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                metric("器件", "\(stats.componentCount)")
                metric("焊盘", "\(stats.padCount)")
                metric("走线", "\(stats.trackCount)")
                metric("过孔", "\(stats.viaCount)")
                metric("网络", "\(stats.netCount)")
                metric("布线长度", "\(Int(stats.totalTrackLength.rounded())) mm")
            }

            Divider().overlay(Color.white.opacity(0.08))

            let unrouted = model.airwires.count
            statusRow(
                icon: unrouted == 0 ? "checkmark.circle.fill" : "line.diagonal",
                tint: unrouted == 0 ? Color.edSuccess : Color.edWarning,
                title: "飞线（未布通）",
                value: unrouted == 0 ? "全部布通" : "\(unrouted) 条"
            )

            let violations = model.drcViolations
            Button {
                onOpenDRC()
            } label: {
                HStack(spacing: 6) {
                    statusRow(
                        icon: violations.isEmpty ? "checkmark.shield.fill" : "exclamationmark.triangle.fill",
                        tint: violations.isEmpty ? Color.edSuccess : Color.edDanger,
                        title: "DRC 检查",
                        value: violations.isEmpty ? "0 违规" : "\(violations.count) 项违规"
                    )
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.edTextTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().overlay(Color.white.opacity(0.08))

            smallLabel("栅格（mm）")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 50), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach([0.25, 0.5, 1.0, 1.27], id: \.self) { g in
                    ChoiceChip(title: g == 1.0 ? "1.00" : "\(g)", isSelected: abs(model.design.rules.grid - g) < 0.0001) {
                        model.setGrid(g)
                    }
                }
            }

            Text("规则：线宽 ≥ \(model.design.rules.minTrackWidth.fixed(2)) · 间距 ≥ \(model.design.rules.clearance.fixed(2)) · 板边 ≥ \(model.design.rules.edgeClearance.fixed(2)) mm")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.edTextTertiary)
                .fixedSize(horizontal: false, vertical: true)

            hint("顶部「飞线 / DRC」开关控制画布上的叠加显示。")
        }
    }

    // MARK: - Building blocks

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 18)
    }

    private func cardTitle(icon: String, title: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.edAccent)
            Text(title)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(Color.edTextPrimary)
            Spacer()
        }
    }

    private func smallLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.edTextTertiary)
            .padding(.top, 1)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Color.edTextSecondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.edTextPrimary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.edTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.edTextTertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func statusRow(icon: String, tint: Color, title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.edTextSecondary)
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(Color.edAccent.opacity(0.8))
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(Color.edTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.edTextTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
    }
}

// MARK: - Selection card

/// 选中对象的属性卡片。
struct SelectionCard: View {
    let content: InspectorContent
    let onAction: (InspectorAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(content.kind)
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(Color(hex: content.accentHex))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(hex: content.accentHex).opacity(0.16)))
                Spacer()
            }

            Text(content.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.edTextPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            Divider().overlay(Color.white.opacity(0.08))

            VStack(spacing: 9) {
                ForEach(content.rows) { row in
                    HStack(alignment: .top, spacing: 8) {
                        Text(row.label)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.edTextSecondary)
                        Spacer(minLength: 8)
                        Text(row.value)
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.edTextPrimary)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.08))

            VStack(spacing: 7) {
                ForEach(content.actions) { action in
                    Button {
                        onAction(action)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: action.icon).font(.system(size: 12, weight: .semibold))
                            Text(action.title).font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(action == .delete ? Color.edDanger : Color.edTextPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill((action == .delete ? Color.edDanger : Color.white).opacity(action == .delete ? 0.12 : 0.07))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 18)
    }
}

// MARK: - Choice chip

/// 胶囊形选项按钮。
struct ChoiceChip: View {
    let title: String
    let isSelected: Bool
    var tint: Color = .edAccent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(isSelected ? Color.edAccentDark : Color.edTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .frame(maxWidth: .infinity)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? tint : Color.white.opacity(0.07))
                )
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }
}