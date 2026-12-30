import Foundation

/// 立创EDA（EasyEDA）导入错误。
public enum EasyEDAImportError: Error, LocalizedError, Equatable {
    case notProArchive
    case noPCBDocument
    case notStandardJSON
    case noShapeData
    case corrupt(String)

    public var errorDescription: String? {
        switch self {
        case .notProArchive:
            return "不是有效的立创EDA专业版工程归档（.epro / .epro2）：压缩包里没有找到 .epru 设计数据文件"
        case .noPCBDocument:
            return "工程里没有 PCB 文档（只找到原理图 / 封装 / 符号）"
        case .notStandardJSON:
            return "不是有效的立创EDA标准版 JSON 文件"
        case .noShapeData:
            return "JSON 里没有找到 PCB 图元（shape 数组），可能只是原理图或器件库"
        case .corrupt(let msg):
            return "立创EDA 文件解析失败：\(msg)"
        }
    }
}

/// 立创EDA（专业版 / 标准版）导入报告。
public struct EasyEDAImportReport: Equatable, Sendable {
    public var format: String = ""
    public var title: String = ""
    public var components: Int = 0
    public var pads: Int = 0
    public var tracks: Int = 0
    public var vias: Int = 0
    public var nets: Int = 0
    public var pours: Int = 0
    public var keepouts: Int = 0
    public var copperLayers: Int = 2
    public var widthMM: Double = 0
    public var heightMM: Double = 0
    public var skipped: Int = 0
    public var warnings: [String] = []

    public init() {}

    public var summary: String {
        var s = "\(format) 导入：\(components) 个器件 · \(pads) 个焊盘 · \(tracks) 段走线 · \(vias) 个过孔 · \(nets) 个网络 · \(pours) 块铺铜 · \(keepouts) 个禁布区 · \(copperLayers) 层板 · 板框 \(String(format: "%.1f", widthMM))×\(String(format: "%.1f", heightMM)) mm"
        if skipped > 0 { s += " · 跳过 \(skipped) 个暂不支持的图元" }
        return s
    }
}


/// 立创EDA 圆弧（起终点 + 有符号圆心角，逆时针为正）离散化。
enum EasyEDAArc {
    /// 返回不含起点的折线点（含终点）。
    static func tessellate(start: (Double, Double), end: (Double, Double), sweepDegrees: Double, maxStepDegrees: Double = 12) -> [(Double, Double)] {
        let sweep = sweepDegrees * .pi / 180
        let chord = hypot(end.0 - start.0, end.1 - start.1)
        guard abs(sweep) > 1e-4, chord > 1e-9 else { return [end] }
        let sinHalf = sin(abs(sweep) / 2)
        guard sinHalf > 1e-9 else { return [end] }
        let r = chord / (2 * sinHalf)
        let mx = (start.0 + end.0) / 2, my = (start.1 + end.1) / 2
        let dx = end.0 - start.0, dy = end.1 - start.1
        let nx = -dy / chord, ny = dx / chord  // 弦的左法线
        let h = (chord / 2) / tan(sweep / 2)
        let cx = mx + nx * h, cy = my + ny * h
        let a0 = atan2(start.1 - cy, start.0 - cx)
        let steps = max(2, Int(ceil(abs(sweepDegrees) / maxStepDegrees)))
        var pts: [(Double, Double)] = []
        pts.reserveCapacity(steps)
        for i in 1...steps {
            if i == steps {
                pts.append(end)
            } else {
                let a = a0 + sweep * Double(i) / Double(steps)
                pts.append((cx + r * cos(a), cy + r * sin(a)))
            }
        }
        return pts
    }
}
