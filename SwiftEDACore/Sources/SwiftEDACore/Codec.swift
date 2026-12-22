import Foundation

/// 工程文件编解码：UTF-8 JSON，日期 ISO-8601，键排序（方便版本管理时对比差异）。
public enum DesignCodec {
    public static let fileExtension = "swifteda"

    public static func encode(_ design: Design) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(design)
    }

    public static func decode(_ data: Data) throws -> Design {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Design.self, from: data)
    }

    public static func encodeToString(_ design: Design) throws -> String {
        let data = try encode(design)
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// 根据工程名生成适合作为文件名的字符串（保留中英文、数字、-、_、.）。
    public static func fileName(for designName: String) -> String {
        let trimmed = designName.trimmingCharacters(in: .whitespacesAndNewlines)
        let mapped = trimmed.map { ch -> Character in
            (ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == ".") ? ch : "_"
        }
        var base = String(mapped)
        while base.contains("__") { base = base.replacingOccurrences(of: "__", with: "_") }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if base.isEmpty { base = "未命名工程" }
        return "\(base).\(fileExtension)"
    }
}