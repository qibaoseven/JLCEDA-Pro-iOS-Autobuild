import SwiftUI
import UIKit
import SwiftEDACore

// MARK: - 版本历史（0.5）

struct VersionHistorySheet: View {
    @ObservedObject var model: EditorViewModel
    @StateObject private var store = VersionStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    var body: some View {
        NavigationStack {
            Group {
                if store.snapshots.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 36)).foregroundStyle(Color.edTextSecondary)
                        Text("还没有版本快照").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.edTextPrimary)
                        Text("每次保存工程会自动留一份快照，保留 30 天 / 最多 80 份。").font(.system(size: 12)).foregroundStyle(Color.edTextSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(store.snapshots) { snap in
                            Button {
                                model.restoreVersion(snap)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(Self.df.string(from: snap.createdAt))
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(Color.edTextPrimary)
                                        Spacer()
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(snap.sizeBytes), countStyle: .file))
                                            .font(.system(size: 11))
                                            .foregroundStyle(Color.edTextSecondary)
                                    }
                                    Text("\(snap.components) 个器件 · \(snap.tracks) 段走线 · \(snap.projectName)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Color.edTextSecondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.delete(snap)
                                } label: { Label("删除", systemImage: "trash") }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("版本历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("立即快照") {
                        store.snapshot(model.design, projectName: model.url?.deletingPathExtension().lastPathComponent ?? model.design.name)
                        store.reload()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.edAccent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
            }
            .confirmationDialog("清空全部版本历史？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { store.deleteAll() }
            }
            .onAppear { store.reload() }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 层叠编辑器（0.5）

struct StackupEditorSheet: View {
    @ObservedObject var model: EditorViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var stackup: Stackup
    @State private var showReset = false

    init(model: EditorViewModel) {
        self.model = model
        _stackup = State(initialValue: model.currentStackup)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(String(format: "总厚度 %.3f mm · 铜层 %d", stackup.totalThickness, stackup.layers.count))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.edTextSecondary)
                    ForEach(Array(stackup.layers.enumerated()), id: \.offset) { idx, layer in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(layer.name).font(.system(size: 13.5, weight: .bold)).foregroundStyle(Color.edTextPrimary)
                                Spacer()
                                Text(idx == stackup.layers.count - 1 ? "底层" : "第 \(idx + 1) 层")
                                    .font(.system(size: 11)).foregroundStyle(Color.edTextSecondary)
                            }
                            HStack(spacing: 8) {
                                numField("铜厚 mm", value: Binding(
                                    get: { stackup.layers[idx].copperThickness },
                                    set: { stackup.layers[idx].copperThickness = $0 }
                                ))
                                if idx < stackup.layers.count - 1 {
                                    numField("下方介质 mm", value: Binding(
                                        get: { stackup.layers[idx].dielectricBelow },
                                        set: { stackup.layers[idx].dielectricBelow = $0 }
                                    ))
                                    numField("εr", value: Binding(
                                        get: { stackup.layers[idx].er },
                                        set: { stackup.layers[idx].er = $0 }
                                    ))
                                }
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                    }
                    let top = stackup.topDielectric
                    let w50 = ImpedanceEngine.width(forTarget: 50, height: top.height, er: top.er)
                    Text(String(format: "按当前层叠估算：50Ω 微带线宽 %.3f mm", w50))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.edAccent)
                    Button {
                        stackup = Stackup.defaultStackup(copperLayers: model.design.rules.copperLayerCount)
                    } label: {
                        Text("恢复默认 1.6mm 层叠")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.edTextPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(18)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("层叠编辑器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }.foregroundStyle(Color.edTextSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        model.updateStackup(stackup)
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.edAccent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func numField(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(Color.edTextSecondary)
            TextField("", value: value, format: .number)
                .keyboardType(.decimalPad)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.edTextPrimary)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
        }
    }
}

// MARK: - 自定义 DRC / ERC 规则编辑器（0.5）

struct RulesEditorSheet: View {
    @ObservedObject var model: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var rules: [DRCRule] = []
    @State private var erc = ERCRuleSet()
    @State private var autoVia = true
    @State private var maxSkew = 0.5
    @State private var newName = ""
    @State private var newKind: DRCRule.Kind = .minClearance
    @State private var newValue = 0.2
    @State private var newPattern = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("自定义 DRC 规则（\(rules.filter(\.enabled).count) 条启用）")
                    ForEach($rules) { $rule in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle("", isOn: $rule.enabled).labelsHidden().tint(Color.edAccent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edTextPrimary)
                                    Text("\(rule.kind.title) ≥ \(rule.value.fixed(3))" + (rule.netPattern.map { " · 网络 \($0)" } ?? " · 全部网络"))
                                        .font(.system(size: 11)).foregroundStyle(Color.edTextSecondary)
                                }
                                Spacer()
                                Button {
                                    rules.removeAll { $0.id == rule.id }
                                } label: {
                                    Image(systemName: "trash").foregroundStyle(Color.edDanger)
                                }
                                .buttonStyle(.plain)
                            }
                            HStack(spacing: 8) {
                                TextField("阈值", value: $rule.value, format: .number)
                                    .keyboardType(.decimalPad)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.edTextPrimary)
                                    .padding(.horizontal, 8).frame(height: 30)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                                TextField("网络通配符，如 VCC*", text: Binding(get: { rule.netPattern ?? "" }, set: { rule.netPattern = $0.isEmpty ? nil : $0 }))
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.edTextPrimary)
                                    .padding(.horizontal, 8).frame(height: 30)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
                    }

                    section("新增规则")
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("规则名称", text: $newName)
                            .textFieldStyle(.plain).foregroundStyle(Color.edTextPrimary)
                            .padding(.horizontal, 10).frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                        Picker("类型", selection: $newKind) {
                            ForEach(DRCRule.Kind.allCases, id: \.self) { k in Text(k.title).tag(k) }
                        }
                        .tint(Color.edAccent)
                        HStack(spacing: 8) {
                            TextField("阈值 mm", value: $newValue, format: .number)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.plain).foregroundStyle(Color.edTextPrimary)
                                .padding(.horizontal, 10).frame(height: 34)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                            TextField("网络通配符（留空=全部）", text: $newPattern)
                                .textFieldStyle(.plain).foregroundStyle(Color.edTextPrimary)
                                .padding(.horizontal, 10).frame(height: 34)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                        }
                        HStack(spacing: 8) {
                            Button {
                                let name = newName.isEmpty ? newKind.title : newName
                                rules.append(DRCRule(name: name, kind: newKind, value: newValue, netPattern: newPattern.isEmpty ? nil : newPattern))
                                newName = ""
                            } label: {
                                Text("添加规则").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edAccentDark)
                                    .frame(maxWidth: .infinity).frame(height: 36)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.edAccent))
                            }
                            .buttonStyle(.plain)
                            Button {
                                for r in DRCRule.presets() where !rules.contains(where: { $0.name == r.name }) { rules.append(r) }
                            } label: {
                                Text("加入预设").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edTextPrimary)
                                    .frame(maxWidth: .infinity).frame(height: 36)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    section("ERC 检查项")
                    VStack(alignment: .leading, spacing: 6) {
                        ercToggle("未连接引脚", $erc.checkUnconnectedPins)
                        ercToggle("单引脚网络", $erc.checkSinglePinNets)
                        ercToggle("位号重复", $erc.checkDuplicateReferences)
                        ercToggle("缺省值（未填 value）", $erc.checkMissingValues)
                        ercToggle("悬空导线", $erc.checkFloatingWires)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))

                    section("布线 / 等长")
                    Toggle("走线遇阻挡自动打孔换层", isOn: $autoVia)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edTextPrimary).tint(Color.edAccent)
                    HStack {
                        Text("差分对最大长度偏差 mm").font(.system(size: 13)).foregroundStyle(Color.edTextPrimary)
                        Spacer()
                        TextField("0.5", value: $maxSkew, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                            .padding(.horizontal, 8).frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                            .foregroundStyle(Color.edTextPrimary)
                    }
                }
                .padding(18)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("自定义规则（DRC / ERC）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }.foregroundStyle(Color.edTextSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        model.setCustomDRCRules(rules)
                        model.setERCRules(erc)
                        model.setAutoVia(autoVia)
                        model.setDiffPairMaxSkew(maxSkew)
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.edAccent)
                }
            }
            .onAppear {
                rules = model.design.rules.customRules
                erc = model.design.rules.ercRules
                autoVia = model.design.rules.autoViaEnabled
                maxSkew = model.design.rules.diffPairMaxSkew
            }
        }
        .preferredColorScheme(.dark)
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(Color.edAccent)
    }

    private func ercToggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(title, isOn: binding)
            .font(.system(size: 13)).foregroundStyle(Color.edTextPrimary).tint(Color.edAccent)
    }
}

// MARK: - 拼板（0.5）

struct PanelizeSheet: View {
    @ObservedObject var model: EditorViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var columns = 2
    @State private var rows = 2
    @State private var gap = 2.0
    @State private var vCut = true
    @State private var stampHoles = false
    @State private var stampDiameter = 0.8
    @State private var stampPitch = 1.5

    private var config: PanelConfig {
        PanelConfig(columns: columns, rows: rows, gap: gap, vCut: vCut, stampHoles: stampHoles,
                    stampHoleDiameter: stampDiameter, stampHolePitch: stampPitch, tabWidth: 5)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        stepper("列数", value: $columns, range: 1...8)
                        stepper("行数", value: $rows, range: 1...8)
                    }
                    fieldRow("单板间距 mm") {
                        TextField("2", value: $gap, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .foregroundStyle(Color.edTextPrimary).frame(width: 90)
                    }
                    Toggle("V-Cut 分板线", isOn: $vCut).tint(Color.edAccent).foregroundStyle(Color.edTextPrimary)
                    Toggle("邮票孔", isOn: $stampHoles).tint(Color.edAccent).foregroundStyle(Color.edTextPrimary)
                    if stampHoles {
                        fieldRow("邮票孔直径 mm") {
                            TextField("0.8", value: $stampDiameter, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).foregroundStyle(Color.edTextPrimary).frame(width: 90)
                        }
                        fieldRow("邮票孔间距 mm") {
                            TextField("1.5", value: $stampPitch, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).foregroundStyle(Color.edTextPrimary).frame(width: 90)
                        }
                    }
                    let b = model.design.board
                    let totalW = Double(columns) * b.width + Double(columns - 1) * gap
                    let totalH = Double(rows) * b.height + Double(rows - 1) * gap
                    Text(String(format: "面板尺寸 %.1f × %.1f mm（%d 块，位号自动加 _行列 后缀）", totalW, totalH, columns * rows))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                    Text("拼板会以新面板替换当前工程内容，可随时撤销（⌘Z / 底栏撤销）。")
                        .font(.system(size: 11.5)).foregroundStyle(Color.edTextSecondary)
                    Button {
                        model.panelize(config: config)
                        dismiss()
                    } label: {
                        Text("生成拼板").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.edAccentDark)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.edAccent))
                    }
                    .buttonStyle(.plain)
                    .disabled(columns == 1 && rows == 1)
                }
                .padding(18)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("拼板（Panelization）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.edAccent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func stepper(_ title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(Color.edTextSecondary)
            Stepper(value: value, in: range) {
                Text("\(value.wrappedValue)").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.edTextPrimary)
            }
            .padding(.horizontal, 10).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        }
    }

    private func fieldRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).font(.system(size: 13)).foregroundStyle(Color.edTextPrimary)
            Spacer()
            content()
        }
    }
}

// MARK: - 用户封装编辑器（0.5）

struct FootprintEditorSheet: View {
    @ObservedObject var model: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    struct DraftPad: Identifiable {
        let id = UUID()
        var number: String = "1"
        var x: Double = -1
        var y: Double = 0
        var width: Double = 1
        var height: Double = 0.8
        var shape: PadShape = .rectangle
        var throughHole: Bool = false
        var drill: Double = 0.8
    }

    @State private var templates: [PartTemplate] = []
    @State private var id = ""
    @State private var name = ""
    @State private var category = "自定义"
    @State private var prefix = "U"
    @State private var defaultValue = ""
    @State private var footprint = ""
    @State private var bodyW = 4.0
    @State private var bodyH = 3.0
    @State private var pads: [DraftPad] = [DraftPad(), DraftPad(number: "2", x: 1, y: 0)]
    @State private var importText = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("我的封装（\(templates.count)）")
                    if templates.isEmpty {
                        Text("还没有自定义封装。可以在项目「导入」里用立创/Altium 等，或在这里手动创建 / 粘贴 JSON 导入。")
                            .font(.system(size: 12)).foregroundStyle(Color.edTextSecondary)
                    } else {
                        ForEach(templates) { t in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(t.name)（\(t.id)）").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edTextPrimary)
                                    Text("\(t.footprint) · \(t.padCount) 焊盘 · \(t.mountLabel)").font(.system(size: 11)).foregroundStyle(Color.edTextSecondary)
                                }
                                Spacer()
                                Button {
                                    model.deleteUserFootprint(id: t.id)
                                    reload()
                                } label: { Image(systemName: "trash").foregroundStyle(Color.edDanger) }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
                        }
                    }

                    section("新建封装")
                    field("id（英文，唯一）", text: $id)
                    field("名称", text: $name)
                    field("位号前缀（R/C/U/J…）", text: $prefix)
                    field("封装名（如 R0603）", text: $footprint)
                    HStack(spacing: 8) {
                        num("本体宽 mm", $bodyW)
                        num("本体高 mm", $bodyH)
                    }
                    section("焊盘（\(pads.count)）")
                    ForEach($pads) { $pad in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                TextField("编号", text: $pad.number)
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.edTextPrimary)
                                    .frame(width: 44).padding(.horizontal, 6).frame(height: 30)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
                                num("X", $pad.x).frame(maxWidth: .infinity)
                                num("Y", $pad.y).frame(maxWidth: .infinity)
                                Button {
                                    pads.removeAll { $0.id == pad.id }
                                } label: { Image(systemName: "minus.circle").foregroundStyle(Color.edDanger) }
                                .buttonStyle(.plain)
                            }
                            HStack(spacing: 6) {
                                num("宽", $pad.width).frame(maxWidth: .infinity)
                                num("高", $pad.height).frame(maxWidth: .infinity)
                                Picker("", selection: $pad.shape) {
                                    Text("矩形").tag(PadShape.rectangle)
                                    Text("圆角").tag(PadShape.roundRect)
                                    Text("圆").tag(PadShape.circle)
                                    Text("椭圆").tag(PadShape.oval)
                                }
                                .labelsHidden().tint(Color.edAccent)
                                Toggle("插件", isOn: $pad.throughHole).labelsHidden().tint(Color.edAccent)
                            }
                            if pad.throughHole {
                                num("钻孔 mm", $pad.drill)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
                    }
                    Button {
                        pads.append(DraftPad(number: "\(pads.count + 1)", x: Double(pads.count), y: 0))
                    } label: {
                        Label("添加焊盘", systemImage: "plus.circle.fill")
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edAccent)
                    }
                    .buttonStyle(.plain)

                    Button {
                        saveTemplate()
                    } label: {
                        Text("保存到我的封装库").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.edAccentDark)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.edAccent))
                    }
                    .buttonStyle(.plain)

                    section("JSON 导入 / 导出")
                    TextEditor(text: $importText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.edTextPrimary)
                        .frame(height: 110)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.4)))
                    HStack(spacing: 8) {
                        Button {
                            do {
                                try model.importUserFootprints(json: importText)
                                reload()
                                message = "导入成功"
                            } catch {
                                message = "导入失败：\(error.localizedDescription)"
                            }
                        } label: {
                            Text("导入 JSON").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edAccentDark)
                                .frame(maxWidth: .infinity).frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.edAccent))
                        }
                        .buttonStyle(.plain)
                        Button {
                            importText = model.exportUserFootprintsJSON()
                            UIPasteboard.general.string = importText
                            message = "已把当前库 JSON 复制到剪贴板"
                        } label: {
                            Text("导出并复制").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edTextPrimary)
                                .frame(maxWidth: .infinity).frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                    if let message {
                        Text(message).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.edAccent)
                    }
                }
                .padding(18)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("用户封装库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.edAccent)
                }
            }
            .onAppear { reload() }
        }
        .preferredColorScheme(.dark)
    }

    private func reload() {
        templates = FootprintLibrary.userTemplates
    }

    private func saveTemplate() {
        let tid = id.trimmingCharacters(in: .whitespaces)
        let tname = name.trimmingCharacters(in: .whitespaces)
        guard !tid.isEmpty, !tname.isEmpty, !pads.isEmpty else {
            message = "请填写 id、名称并至少放一个焊盘"
            return
        }
        let tpl = PartTemplate(
            id: tid,
            name: tname,
            category: category,
            referencePrefix: prefix.isEmpty ? "U" : prefix,
            defaultValue: defaultValue,
            footprint: footprint.isEmpty ? tid : footprint,
            body: Size2(bodyW, bodyH),
            pads: pads.map { p in
                PadTemplate(number: p.number, offset: Vec2(p.x, p.y), size: Size2(p.width, p.height), shape: p.shape, isThroughHole: p.throughHole, drill: p.drill)
            }
        )
        model.saveUserFootprint(tpl)
        reload()
        message = "已保存封装 \(tname)"
    }

    private func section(_ t: String) -> some View {
        Text(t).font(.system(size: 12, weight: .bold)).foregroundStyle(Color.edAccent)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(Color.edTextSecondary)
            TextField("", text: text)
                .textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.edTextPrimary)
                .padding(.horizontal, 10).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
        }
    }

    private func num(_ title: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundStyle(Color.edTextSecondary)
            TextField("", value: value, format: .number)
                .keyboardType(.decimalPad).multilineTextAlignment(.leading)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.edTextPrimary)
                .padding(.horizontal, 6).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
        }
    }
}
