import SwiftUI
import SwiftEDACore

/// 左下角状态条：光标坐标、缩放、栅格与统计。
struct StatusBarView: View {
    @ObservedObject var model: EditorViewModel

    var body: some View {
        HStack(spacing: 12) {
            item(icon: "scope", text: coordinateText)
            divider
            item(icon: "plus.magnifyingglass", text: model.zoomPercentText)
            divider
            item(icon: "grid", text: "栅格 \(model.design.rules.grid.fixed(2)) mm")
            divider
            item(icon: "line.3.horizontal.decrease", text: "飞线 \(model.airwires.count)")
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .glassPanel(cornerRadius: 17)
    }

    private var coordinateText: String {
        guard let c = model.cursorWorld else { return "X --.--  Y --.-- mm" }
        return String(format: "X %.2f  Y %.2f mm", c.x, c.y)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 14)
    }

    private func item(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.edTextTertiary)
            Text(text)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.edTextSecondary)
        }
    }
}