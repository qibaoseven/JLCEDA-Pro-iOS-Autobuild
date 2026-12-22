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
                    onShowHelp: { showHelp = true }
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

            // 8. 帮助浮层
            if showHelp {
                helpOverlay
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .animation(.easeInOut(duration: 0.18), value: model.tool)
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
        .sheet(isPresented: $showExportSheet) {
            ExportSheet(design: model.design, url: model.url)
        }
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

                helpSection(title: "手指", items: [
                    "双指拖动：平移画布；双指捏合：以两指中点为中心缩放",
                    "单指在空白处拖动：同样可以平移画布",
                    "点按：按当前工具执行（选中 / 放过孔 / 放器件）"
                ])

                helpSection(title: "Apple Pencil", items: [
                    "悬停（M2 / Pencil Pro，iPadOS 16+）：显示落点十字与毫米坐标",
                    "双击笔杆：在「批注」与上一个工具之间快速切换",
                    "「批注」工具下由系统工具面板提供钢笔 / 荧光笔 / 橡皮 / 颜色，支持压感与倾斜",
                    "批注只识别 Pencil，手掌与手指不会误画，可同时双指缩放"
                ])

                helpSection(title: "工具", items: [
                    "走线：从焊盘开始可自动继承网络；先在右侧选择顶层/底层、线宽与 45° 模式",
                    "拖动器件：在「选择」工具下直接拖动器件或其焊盘，半格栅格吸附",
                    "过孔：点按放置，贯通顶层与底层；落在已有网络上会自动继承",
                    "测量：拖动测量两点距离，自动吸附焊盘 / 过孔 / 栅格",
                    "撤销 / 重做：顶栏左侧按钮，最多保留 60 步"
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