import SwiftUI
import SwiftEDACore

/// 编辑器主界面：画布 + 顶栏 + 图层面板 + 检查器 + 底部工具坞。
struct EditorScreen: View {
    @StateObject private var model: EditorViewModel
    @EnvironmentObject private var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var showPartPicker = false
    @State private var showDRCSheet = false
    @State private var showExportSheet = false
    @State private var showHelp = false
    @State private var showAIChat = false
    @State private var showSchematic = false

    init(design: Design, url: URL) {
        _model = StateObject(wrappedValue: EditorViewModel(design: design, url: url))
    }

    var body: some View {
        ZStack {
            Color.edBackground.ignoresSafeArea()

            // 1. PCB 画布
            BoardCanvasView(model: model)
                .ignoresSafeArea()

            // 2. 批注层（仅批注工具可见）
            if model.tool == .annotate {
                AnnotationCanvasView(model: model)
                    .ignoresSafeArea()
                    .transition(.opacity)
            }

            // 3. 顶栏
            VStack(spacing: 0) {
                TopBarView(
                    model: model,
                    onClose: close,
                    onShowDRC: { showDRCSheet = true },
                    onShowExport: { showExportSheet = true },
                    onShowHelp: { showHelp = true },
                    onShowAI: {
                        model.showQuickPalette = false
                        showAIChat = true
                    },
                    onShowSchematic: {
                        model.showQuickPalette = false
                        showSchematic = true
                    }
                )
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            // 4. 左侧图层面板
            HStack {
                LayerPanelView(model: model)
                Spacer()
            }
            .padding(.leading, 14)
            .padding(.top, 78)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // 5. 右侧检查器
            HStack {
                Spacer()
                InspectorView(
                    model: model,
                    onOpenPartPicker: { showPartPicker = true },
                    onOpenDRC: { showDRCSheet = true }
                )
                .frame(width: 276)
            }
            .padding(.trailing, 14)
            .padding(.top, 78)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

            // 6. 底部：状态栏 + 工具坞
            VStack(spacing: 8) {
                Spacer()
                if model.tool == .place, let template = model.activeTemplate {
                    HStack {
                        placeBanner(template)
                        Spacer()
                    }
                }
                HStack {
                    StatusBarView(model: model)
                    Spacer()
                }
                ToolDockView(model: model) {
                    showPartPicker = true
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)

            // 7. Toast
            if let toast = model.toast {
                VStack {
                    ToastView(toast: toast)
                        .padding(.top, 70)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
            }

            // 7.5 Apple Pencil Pro 轻捏呼出的快捷面板
            if model.showQuickPalette {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        quickPalette
                    }
                }
                .padding(.trailing, 14)
                .padding(.bottom, 126)
                .transition(.scale(scale: 0.92, anchor: .bottomTrailing).combined(with: .opacity))
            }

            // 8. 帮助浮层
            if showHelp {
                helpOverlay
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .animation(.easeInOut(duration: 0.18), value: model.tool)
        .animation(.easeOut(duration: 0.18), value: model.showQuickPalette)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            model.syncFingerAnnotationSetting()
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background || newPhase == .inactive {
                model.save()
            }
        }
        .sheet(isPresented: $showPartPicker) {
            PartPickerSheet(model: model)
        }
        .sheet(isPresented: $showDRCSheet) {
            DRCSheet(model: model)
        }
        .sheet(isPresented: $model.showDFMSheet) {
            DFMSheet(model: model)
        }
        .sheet(isPresented: $showExportSheet) {
            ExportSheet(design: model.design, url: model.url, model: model)
        }
        .sheet(isPresented: $showAIChat) {
            AIChatView(model: model)
        }
        .sheet(isPresented: $showSchematic) {
            SchematicEditorScreen(model: model)
        }
    }

    // MARK: Pencil 快捷面板

    private var quickPalette: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "pencil.tip.crop.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.edAccent)
                Text("Pencil 快捷面板")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.edTextPrimary)
                Spacer(minLength: 16)
                Button {
                    model.showQuickPalette = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.edTextSecondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 5) {
                ForEach(EditorTool.allCases) { tool in
                    Button {
                        model.setTool(tool)
                        model.showQuickPalette = false
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tool.icon)
                                .font(.system(size: 15, weight: .semibold))
                            Text(tool.title)
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundStyle(model.tool == tool ? Color.edAccentDark : Color.edTextPrimary)
                        .frame(width: 48, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(model.tool == tool ? Color.edAccent : Color.white.opacity(0.07))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)

            HStack(spacing: 5) {
                quickChip("arrow.uturn.backward", "撤销", enabled: model.canUndo) { model.undo() }
                quickChip("arrow.uturn.forward", "重做", enabled: model.canRedo) { model.redo() }
                quickChip("square.2.layers.3d", model.activeLayer == .topCopper ? "顶层" : "底层", enabled: true) {
                    model.activeLayer = model.activeLayer == .topCopper ? .bottomCopper : .topCopper
                }
                quickChip("sparkles", "AI 助手", enabled: true) {
                    model.showQuickPalette = false
                    showAIChat = true
                }
            }
        }
        .padding(12)
        .frame(width: 336)
        .glassPanel(cornerRadius: 20)
    }

    private func quickChip(_ icon: String, _ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(enabled ? Color.edTextPrimary : Color.edTextTertiary)
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: Subviews

    private func placeBanner(_ template: PartTemplate) -> some View {
        Button {
            showPartPicker = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.grid.2x2").font(.system(size: 12, weight: .semibold))
                Text("放置中：\(template.name) · \(template.mountLabel) · \(template.padCount) 焊盘")
                    .font(.system(size: 12.5, weight: .semibold))
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color.edAccent)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .glassPanel(cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }

    private var helpOverlay: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { showHelp = false }

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("操作指南")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color.edTextPrimary)
                    Spacer()
                    RoundIconButton(systemName: "xmark") { showHelp = false }
                }

                helpSection(title: "手指（完整功能）", items: [
                    "所有工具都能单指操作：点按 / 拖动 / 走线 / 放过孔放器件 / 测量 / 批注（可在设置或检查器里关闭手指批注）",
                    "双指拖动：平移画布；双指捏合：以两指中点为中心缩放",
                    "单指在空白处拖动（选择工具）：同样可以平移画布",
                    "点按：按当前工具执行（选中 / 放过孔 / 放器件）"
                ])

                helpSection(title: "鼠标 & 触控板", items: [
                    "左键：等同单指，任何工具都能用；拖动器件时半格栅格吸附",
                    "指针悬停：显示落点十字与毫米坐标",
                    "右键：上下文菜单（选中 / 旋转 90° / 删除 / 在此处放过孔 / 布线层 / 视图 / 撤销重做）",
                    "滚轮或触控板双指上下滑：以画布中心缩放；横向滑动：平移；触控板捏合：缩放"
                ])

                helpSection(title: "硬件键盘", items: [
                    "⌘Z 撤销 · ⇧⌘Z 重做 · ⌘R 旋转 90° · Delete 删除所选 · Esc 取消/取消选择",
                    "⌘= 放大 · ⌘- 缩小 · ⇧⌘F 适应画布 · ⌘G 栅格 · ⌘L 飞线 · ⌘B 切换顶层/底层"
                ])

                helpSection(title: "Apple Pencil", items: [
                    "悬停（M2 / Pencil Pro，iPadOS 16+）：显示落点十字与毫米坐标",
                    "双击笔杆：在「批注」与上一个工具之间快速切换",
                    "轻捏（Pencil Pro，iPadOS 17.5+）：呼出 / 收起「Pencil 快捷面板」——工具、撤销重做、布线层、AI 助手一触即达",
                    "「批注」工具下由系统工具面板提供钢笔 / 荧光笔 / 铅笔 / 橡皮 / 颜色，支持压感与倾斜",
                    "批注默认可手指书写（完整功能）；关闭「允许手指绘制」后仅 Pencil 能落笔，手指可单指平移、双指缩放"
                ])

                helpSection(title: "0.3 新工具", items: [
                    "框选：拖出选框多选器件；检查器里可复制 / 粘贴 / 阵列 / 对齐 / 等距分布 / 翻转",
                    "差分对：右侧选择或自动识别的差分网络，从焊盘拖出中心线，自动生成等距双线",
                    "铺铜：拖出矩形区域自动生成同网络铺铜（避开其它网络焊盘 / 过孔 / 走线与禁布区）",
                    "禁布区：拖出矩形禁止走线 / 过孔 / 铺铜，DRC 会检查违规",
                    "顶栏「原理图」：自动由当前 PCB 生成原理图，点引脚连导线、ERC 检查、同步回 PCB",
                    "顶栏 ✨ AI 助手：支持流式输出、附带画布截图、自动布线、铺铜、泪滴、差分对、多选编辑等新工具",
                    "导出面板：Gerber 预览、3D 预览、一键下单资料包、多个内层/铺铜/泪滴导出"
                ])

                helpSection(title: "工具", items: [
                    "走线：从焊盘开始可自动继承网络；先在右侧选择顶层/底层、线宽与 45° 模式",
                    "拖动器件：在「选择」工具下直接拖动器件或其焊盘，半格栅格吸附",
                    "过孔：点按放置，贯通顶层与底层；落在已有网络上会自动继承",
                    "测量：拖动测量两点距离，自动吸附焊盘 / 过孔 / 栅格",
                    "撤销 / 重做：顶栏左侧按钮，最多保留 60 步"
                ])

                helpSection(title: "AI 助手（顶栏 ✨）", items: [
                    "在「设置 → AI 服务」选择 OpenAI（兼容网关）或 Anthropic，填 Base URL / 模型 / API Key",
                    "AI 使用与手动操作相同的 PCB 工具接口：放置/移动/旋转/删除器件、走线、过孔、DRC、导出、撤销重做…",
                    "每次发送消息前自动备份 PCB（设置 → AI 安全与备份，默认开，保留 7 天），改坏了可一键还原"
                ])
            }
            .padding(22)
            .frame(maxWidth: 560, alignment: .leading)
            .glassPanel(cornerRadius: 24)
            .padding(30)
        }
    }

    private func helpSection(title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .tracking(1.2)
                .foregroundStyle(Color.edAccent)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(Color.edTextTertiary).frame(width: 4, height: 4).padding(.top, 6)
                    Text(item)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.edTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Actions

    private func close() {
        model.save()
        store.reload()
        dismiss()
    }
}

/// 顶部轻提示。
struct ToastView: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(toast.isError ? Color.edDanger : Color.edAccent)
            Text(toast.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.edTextPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassPanel(cornerRadius: 18)
    }
}