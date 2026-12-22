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

    var body: some View {
        Group {
            if let content = model.inspectorContent {
                SelectionCard(content: content) { action in
                    model.perform(action)
                }
            } else {
                switch model.tool {
                case .route:
                    routeCard
                case .place:
                    placeCard
                case .measure:
                    measureCard
                case .via:
                    viaCard
                case .annotate:
                    annotateCard
                case .select:
                    overviewCard
                }
            }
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