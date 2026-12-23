import SwiftUI
import SwiftEDACore

/// 底部工具坞：选择 / 走线 / 过孔 / 放置 / 测量 / 批注。
struct ToolDockView: View {
    @ObservedObject var model: EditorViewModel
    let onPickTemplate: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(EditorTool.allCases) { tool in
                        toolButton(tool)
                    }
                }
                .padding(6)
            }
            .frame(maxWidth: 760)
            .glassPanel(cornerRadius: 26)

            Text(model.tool.hint)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.edTextSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.35)))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func toolButton(_ tool: EditorTool) -> some View {
        let active = model.tool == tool
        return Button {
            if tool == .place {
                if !active {
                    model.setTool(.place)
                }
                onPickTemplate()
            } else {
                model.setTool(tool)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tool.icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(tool.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? Color.edAccentDark : Color.edTextPrimary)
            .padding(.horizontal, 11)
            .frame(height: 42)
            .background(
                Capsule(style: .continuous)
                    .fill(active ? Color.edAccent : Color.white.opacity(0.06))
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }
}