import SwiftUI
import SwiftEDACore

/// 顶栏：工程信息 + 撤销重做 + 视图开关 + 缩放 + 导出/帮助。
struct TopBarView: View {
    @ObservedObject var model: EditorViewModel
    let onClose: () -> Void
    let onShowDRC: () -> Void
    let onShowExport: () -> Void
    let onShowHelp: () -> Void
    let onShowAI: () -> Void
    let onShowSchematic: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            titleCluster
            Spacer(minLength: 6)
            viewCluster
            zoomCluster
        }
    }

    // MARK: Left

    private var titleCluster: some View {
        HStack(spacing: 10) {
            RoundIconButton(systemName: "chevron.left", action: onClose)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.design.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.edTextPrimary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.isDirty ? Color.edWarning : Color.edSuccess)
                        .frame(width: 6, height: 6)
                    Text(model.saveStatusText)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.edTextSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.trailing, 14)
        }
        .padding(.leading, 6)
        .padding(.vertical, 5)
        .glassPanel(cornerRadius: 23)
    }

    // MARK: History + view toggles

    private var viewCluster: some View {
        HStack(spacing: 1) {
            IconButton(systemName: "arrow.uturn.backward", isEnabled: model.canUndo) { model.undo() }
            IconButton(systemName: "arrow.uturn.forward", isEnabled: model.canRedo) { model.redo() }

            Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 20).padding(.horizontal, 4)

            IconButton(systemName: "grid.circle", title: "栅格", isActive: model.showGrid) { model.showGrid.toggle() }
            IconButton(systemName: "line.diagonal", title: "飞线", isActive: model.showRatsnest) { model.showRatsnest.toggle() }
            IconButton(systemName: "checkmark.shield", title: "DRC", isActive: model.showDRC) { model.showDRC.toggle() }
        }
        .padding(.horizontal, 6)
        .frame(height: 46)
        .glassPanel(cornerRadius: 23)
    }

    // MARK: Zoom + export

    private var zoomCluster: some View {
        HStack(spacing: 1) {
            RoundIconButton(systemName: "minus.magnifyingglass", tint: Color.edTextPrimary, size: 34) { model.zoomOut() }
            Text(model.zoomPercentText)
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color.edTextSecondary)
                .frame(width: 46)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            RoundIconButton(systemName: "plus.magnifyingglass", tint: Color.edTextPrimary, size: 34) { model.zoomIn() }
            RoundIconButton(systemName: "arrow.up.left.and.arrow.down.right", tint: Color.edTextPrimary, size: 34) {
                withAnimation(.easeInOut(duration: 0.2)) { model.fitBoard() }
            }

            Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 20).padding(.horizontal, 4)

            IconButton(systemName: "point.3.connected.trianglepath.dotted", title: "原理图") { onShowSchematic() }
            IconButton(systemName: "sparkles", title: "AI") { onShowAI() }
            IconButton(systemName: "questionmark.circle") { onShowHelp() }
            IconButton(systemName: "square.and.arrow.up") { onShowExport() }
        }
        .padding(.horizontal, 5)
        .frame(height: 46)
        .glassPanel(cornerRadius: 23)
    }
}