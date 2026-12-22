import Foundation

/// 生产文件导出：BOM（物料清单）与坐标文件（Pick & Place / CPL），均为 CSV 文本。
/// 字段格式对齐常见板厂（嘉立创 SMT 下单）可直接导入的列名。
public enum BOMExporter {

    /// 生成 BOM CSV：按「值 + 封装」分组，位号合并。
    public static func csv(_ design: Design) -> String {
        struct Key: Hashable {
            let value: String
            let footprint: String
        }
        var groups: [Key: [String]] = [:]
        for c in design.components {
            let key = Key(value: c.value, footprint: c.footprint)
            groups[key, default: []].append(c.reference)
        }
        var lines: [String] = ["Comment,Designator,Footprint,Quantity"]
        let sortedKeys = groups.keys.sorted {
            if $0.footprint != $1.footprint { return $0.footprint < $1.footprint }
            return $0.value < $1.value
        }
        for key in sortedKeys {
            let refs = (groups[key] ?? []).sorted(by: naturalReferenceCompare)
            let row = [
                escape(key.value),
                escape(refs.joined(separator: " ")),
                escape(key.footprint),
                "\(refs.count)"
            ]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 位号自然排序：R2 < R10。
    static func naturalReferenceCompare(_ a: String, _ b: String) -> Bool {
        let pa = splitPrefixNumber(a)
        let pb = splitPrefixNumber(b)
        if pa.prefix != pb.prefix { return pa.prefix < pb.prefix }
        if pa.number != pb.number { return pa.number < pb.number }
        return a < b
    }

    static func splitPrefixNumber(_ s: String) -> (prefix: String, number: Int) {
        let prefix = String(s.prefix { !$0.isNumber })
        let digits = String(s.dropFirst(prefix.count).prefix { $0.isNumber })
        return (prefix, Int(digits) ?? Int.max)
    }

    static func escape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }
}

public enum PlacementExporter {

    /// 生成坐标文件 CSV（嘉立创 SMT 坐标格式）：
    /// Designator,Val,Package,Mid X,Mid Y,Layer,Rotation
    /// 坐标系：板左下角为原点，Y 轴向上（与 Gerber 一致），单位 mm。
    public static func csv(_ design: Design) -> String {
        var lines: [String] = ["Designator,Val,Package,Mid X,Mid Y,Layer,Rotation"]
        let comps = design.components.sorted { BOMExporter.naturalReferenceCompare($0.reference, $1.reference) }
        for c in comps {
            let midX = c.position.x
            // 模型坐标 y 向下，制造坐标 y 向上
            let midY = design.board.height - c.position.y
            let rotation = Int(normalizeAngle(c.rotation).rounded()) % 360
            let row = [
                BOMExporter.escape(c.reference),
                BOMExporter.escape(c.value),
                BOMExporter.escape(c.footprint),
                String(format: "%.3f", midX),
                String(format: "%.3f", midY),
                "Top",
                "\(rotation)"
            ]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}