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
    public var copperLayers: Int = 2
    public var widthMM: Double = 0
    public var heightMM: Double = 0
    public var skipped: Int = 0
    public var warnings: [String] = []

    public init() {}

    public var summary: String {
        var s = "\(format) 导入：\(components) 个器件 · \(pads) 个焊盘 · \(tracks) 段走线 · \(vias) 个过孔 · \(nets) 个网络 · \(copperLayers) 层板 · 板框 \(String(format: "%.1f", widthMM))×\(String(format: "%.1f", heightMM)) mm"
        if skipped > 0 { s += " · 跳过 \(skipped) 个暂不支持的图元" }
        return s
    }
}
