import SwiftUI
import SwiftEDACore

/// 器件选择面板：按分类展示封装库模板，点选即进入放置模式。
struct PartPickerSheet: View {
    @ObservedObject var model: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(FootprintLibrary.categories, id: \.self) { category in
                        let items = FootprintLibrary.templates(in: category)
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(category)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Color.edTextSecondary)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 10)], spacing: 10) {
                                    ForEach(items) { template in
                                        partRow(template)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("选择器件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private func partRow(_ template: PartTemplate) -> some View {
        let selected = model.tool == .place && model.pendingTemplateID == template.id
        return Button {
            model.selectTemplate(template)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.edAccent.opacity(0.12))
                    Image(systemName: template.isThroughHole ? "circle.circle" : "square.grid.2x2")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text(template.name)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Color.edTextPrimary)
                        .lineLimit(1)
                    Text("\(template.footprint) · \(template.padCount) 焊盘 · \(template.defaultValue)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.edTextSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 4)

                Text(template.mountLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(template.isThroughHole ? Color.edWarning : Color.edAccent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color.white.opacity(selected ? 0.11 : 0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(selected ? Color.edAccent : Color.white.opacity(0.07), lineWidth: selected ? 1.5 : 0.8)
            )
        }
        .buttonStyle(.plain)
    }
}