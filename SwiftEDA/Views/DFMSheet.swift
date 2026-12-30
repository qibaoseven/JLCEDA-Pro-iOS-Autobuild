import SwiftUI
import SwiftEDACore

/// DFM 可制造性检查结果面板（0.4）：焊环、孔径、孔距、孔到板边、器件越界。
struct DFMSheet: View {
    @ObservedObject var model: EditorViewModel
    @Environment(\.dismiss) private var dismiss

    private var violations: [DFMViolation] { model.dfmViolations }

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
            .navigationTitle("DFM 可制造性检查")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.runDFM()
                    } label: {
                        Label("重新检查", systemImage: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.edAccent)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private var passedState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.edSuccess.opacity(0.14)).frame(width: 84, height: 84)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Color.edSuccess)
            }
            Text("DFM 全部通过")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.edTextPrimary)
            Text("按 JLCPCB 常规工艺阈值检查：最小焊环 0.08 mm、最小孔径、孔壁间距 0.5 mm、孔到板边 0.3 mm、器件不越界。")
                .font(.system(size: 13))
                .foregroundStyle(Color.edTextSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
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
                    Text("发现 \(violations.count) 项 DFM 隐患")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.edTextPrimary)
                    Spacer()
                }
                ForEach(violations) { v in
                    Button {
                        model.focusViewport(at: v.location, pointsPerMM: 32)
                        dismiss()
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text(v.kind.rawValue)
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(Color.edDanger)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.edDanger.opacity(0.15)))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(v.message)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Color.edTextPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(String(format: "位置 X %.2f  Y %.2f mm · 点按定位", v.location.x, v.location.y))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.edTextTertiary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "scope")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.edTextTertiary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel(cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
        }
    }
}
