import SwiftUI
import SwiftEDACore

// MARK: - Color palette

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }

    static let edBackground = Color(hex: 0x0C1016)
    static let edPanel = Color(hex: 0x161C26)
    static let edStroke = Color.white.opacity(0.08)
    static let edAccent = Color(hex: 0x2DD4BF)
    static let edAccentDark = Color(hex: 0x06231F)
    static let edWarning = Color(hex: 0xFFD166)
    static let edDanger = Color(hex: 0xFF453A)
    static let edSuccess = Color(hex: 0x34D399)
    static let edTextPrimary = Color(hex: 0xE8EDF4)
    static let edTextSecondary = Color(hex: 0x8B97A8)
    static let edTextTertiary = Color(hex: 0x5C6878)
}

// MARK: - UIKit color helper

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}

extension LayerID {
    var tint: Color {
        switch self {
        case .topCopper: return Color(hex: 0xE5484D)
        case .inner1: return Color(hex: 0x22C55E)
        case .inner2: return Color(hex: 0xF59E0B)
        case .inner3: return Color(hex: 0xA855F7)
        case .inner4: return Color(hex: 0x14B8A6)
        case .bottomCopper: return Color(hex: 0x3B82F6)
        case .topSilk: return Color(hex: 0xD5DCE6)
        case .bottomSilk: return Color(hex: 0x93A4B8)
        case .boardOutline: return Color(hex: 0xF2C94C)
        }
    }

    var layerDescription: String {
        switch self {
        case .topCopper: return "顶层走线与贴片焊盘"
        case .inner1: return "内层 1 走线与电源平面"
        case .inner2: return "内层 2 走线与地平面"
        case .inner3: return "内层 3 走线"
        case .inner4: return "内层 4 走线"
        case .bottomCopper: return "底层走线与插件焊盘"
        case .topSilk: return "器件外框与位号"
        case .bottomSilk: return "底层丝印（预留）"
        case .boardOutline: return "板框轮廓"
        }
    }
}

// MARK: - Glass panel

struct GlassPanel: ViewModifier {
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(hex: 0x10151D, opacity: 0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.35), radius: 14, x: 0, y: 6)
    }
}

extension View {
    func glassPanel(cornerRadius: CGFloat = 16) -> some View {
        modifier(GlassPanel(cornerRadius: cornerRadius))
    }
}

// MARK: - Buttons

/// 紧凑的图标 + 可选文字按钮，用于顶栏与工具面板。
struct IconButton: View {
    let systemName: String
    var title: String? = nil
    var isActive: Bool = false
    var isEnabled: Bool = true
    var tint: Color = .edTextPrimary
    var activeTint: Color = .edAccent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemName)
                    .font(.system(size: 14, weight: .semibold))
                if let title {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(isActive ? Color.edAccentDark : (isEnabled ? tint : tint.opacity(0.3)))
            .padding(.horizontal, title == nil ? 7 : 10)
            .frame(height: 34)
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? activeTint : Color.white.opacity(0.0001))
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// 圆形小按钮（关闭、撤销等）。
struct RoundIconButton: View {
    let systemName: String
    var isEnabled: Bool = true
    var tint: Color = .edTextPrimary
    var size: CGFloat = 36
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isEnabled ? tint : tint.opacity(0.28))
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white.opacity(0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

// MARK: - Small helpers

extension Double {
    /// 保留 n 位小数的字符串。
    func fixed(_ digits: Int = 2) -> String {
        String(format: "%.\(digits)f", self)
    }
}

extension View {
    @ViewBuilder
    func hideKeyboardWhenTapped() -> some View {
        self.onTapGesture { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
    }
}