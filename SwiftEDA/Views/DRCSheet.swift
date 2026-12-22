import SwiftUI
import SwiftEDACore

/// 设计规则检查结果面板。
struct DRCSheet: View {
    @ObservedObject var model: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    private var violations: [DRCViolation] { model.drcViolations }

    var body: some View {
        NavigationStack {
            Group {
                if violations.isEmpty {
                    passedState
                } else {
                    violationList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("设计规则检查")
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

    // MARK: States

    private var passedState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.edSuccess.opacity(0.14)).frame(width: 84, height: 84)
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Color.edSuccess)
            }
            Text("DRC 全部通过")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.edTextPrimary)
            Text("共检查 \(model.design.tracks.count) 条走线、\(model.design.vias.count) 个过孔、\(model.design.stats.padCount) 个焊盘，未发现违规。")
                .font(.system(size: 13))
                .foregroundStyle(Color.edTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
            ruleSummary
        }
        .padding(24)
    }

    private var violationList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.edDanger)
                    Text("发现 \(violations.count) 项违规")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.edTextPrimary)
                    Spacer()
                }
                .padding(.horizontal, 4)

                ForEach(Array(violations.enumerated()), id: \.element.id) { index, violation in
                    violationRow(index: index + 1, violation: violation)
                }

                ruleSummary
                    .padding(.top, 6)
            }
            .padding(20)
        }
    }

    private func violationRow(index: Int, violation: DRCViolation) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(index)")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.edDanger)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.edDanger.opacity(0.14)))

            VStack(alignment: .leading, spacing: 4) {
                Text(violation.kind.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.edTextPrimary)
                Text(violation.message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.edTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(String(format: "位置  X %.2f  Y %.2f mm", violation.location.x, violation.location.y))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.edTextTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.edDanger.opacity(0.22), lineWidth: 0.8))
    }

    private var ruleSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("当前规则")
                .font(.system(size: 11, weight: .bold))
                .tracking(1)
                .foregroundStyle(Color.edTextTertiary)
            Text("最小线宽 \(model.design.rules.minTrackWidth.fixed(2)) mm · 安全间距 \(model.design.rules.clearance.fixed(2)) mm · 板边距离 \(model.design.rules.edgeClearance.fixed(2)) mm · 最小钻孔 \(model.design.rules.viaDrill.fixed(2)) mm")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.edTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
    }
}