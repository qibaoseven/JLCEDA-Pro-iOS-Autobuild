import SwiftUI
import SwiftEDACore

/// 导出与分享：Gerber + Excellon 制造文件、PNG 快照、.swifteda 工程文件。
struct ExportSheet: View {
    let design: Design
    let url: URL?
    @Environment(\.dismiss) private var dismiss

    @State private var exported: ExportBundle?

    struct ExportFile: Identifiable {
        let id = UUID()
        let url: URL
        let name: String
    }

    struct ExportBundle: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let files: [ExportFile]
    }

    private var baseName: String {
        let file = DesignCodec.fileName(for: design.name)
        return (file as NSString).deletingPathExtension
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    exportRow(
                        icon: "square.stack.3d.up.fill",
                        tint: Color.edAccent,
                        title: "Gerber + Excellon 制造文件",
                        subtitle: "顶层铜箔 / 底层铜箔 / 板框 / PTH 钻孔，共 4 个文件（mm）",
                        buttonTitle: "生成"
                    ) {
                        exportGerber()
                    }

                    exportRow(
                        icon: "tablecells.fill",
                        tint: Color(hex: 0xF59E0B),
                        title: "BOM 物料清单（CSV）",
                        subtitle: "位号 / 值 / 封装 / 数量，按位号自然排序（R1, R2, R10…），可直接给采购或贴片厂",
                        buttonTitle: "生成"
                    ) {
                        exportBOM()
                    }

                    exportRow(
                        icon: "scope",
                        tint: Color(hex: 0x34D399),
                        title: "坐标文件 CPL（CSV）",
                        subtitle: "Designator, Val, Package, Mid X, Mid Y, Layer, Rotation —— SMT 贴片坐标（mm）",
                        buttonTitle: "生成"
                    ) {
                        exportPlacement()
                    }

                    exportRow(
                        icon: "photo.fill",
                        tint: Color(hex: 0x60A5FA),
                        title: "PNG 快照",
                        subtitle: "2000 × 1400，含丝印、飞线与 DRC 标记，适合分享审阅",
                        buttonTitle: "生成"
                    ) {
                        exportPNG()
                    }

                    exportRow(
                        icon: "doc.text.fill",
                        tint: Color(hex: 0xA78BFA),
                        title: "工程文件（.swifteda）",
                        subtitle: "JSON 格式，包含所有器件、走线与 Pencil 批注，可跨设备继续编辑",
                        buttonTitle: "准备"
                    ) {
                        prepareProjectFile()
                    }

                    if let bundle = exported {
                        resultPanel(bundle)
                    }

                    disclaimer
                }
                .padding(20)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("导出与分享")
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

    // MARK: Rows

    private func exportRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.14))
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Color.edTextPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.edTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            Button(action: action) {
                Text(buttonTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.edAccentDark)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Capsule(style: .continuous).fill(Color.edAccent))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 16)
    }

    private func resultPanel(_ bundle: ExportBundle) -> some View {
        let ok = !bundle.files.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ok ? Color.edSuccess : Color.edDanger)
                Text(bundle.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.edTextPrimary)
                Spacer()
            }

            Text(bundle.detail)
                .font(.system(size: 12))
                .foregroundStyle(Color.edTextSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if ok {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(bundle.files) { file in
                        HStack(spacing: 6) {
                            Image(systemName: "doc")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.edTextTertiary)
                            Text(file.name)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Color.edTextSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.28)))

                if bundle.files.count > 1 {
                    ShareLink(items: bundle.files.map { $0.url }) {
                        shareLabel("分享这 \(bundle.files.count) 个文件")
                    }
                } else if let single = bundle.files.first {
                    ShareLink(item: single.url) {
                        shareLabel("分享 \(single.name)")
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 16)
    }

    private func shareLabel(_ text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 14, weight: .semibold))
            Text(text)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(Color.edAccentDark)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.edAccent))
    }

    private var disclaimer: some View {
        Text("MVP 导出说明：Gerber 为简化实现（直线段、圆形/矩形焊盘、外框线宽），生成后请在专业 CAM 工具中复核再投板；钻孔文件为公制 Excellon。")
            .font(.system(size: 11))
            .foregroundStyle(Color.edTextTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
    }

    // MARK: Export actions

    private func exportDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftEDA-Export", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func exportGerber() {
        let generated = GerberExporter.export(design)
        let dir = exportDirectory()
        var files: [ExportFile] = []
        do {
            for f in generated {
                let target = dir.appendingPathComponent(f.name)
                try f.contents.write(to: target, atomically: true, encoding: .utf8)
                files.append(ExportFile(url: target, name: f.name))
            }
            exported = ExportBundle(
                title: "Gerber 制造文件已生成",
                detail: "4 个文件已写入临时目录，点下方按钮通过系统分享保存到“文件”或发送给板厂。",
                files: files
            )
        } catch {
            exported = ExportBundle(title: "导出失败", detail: error.localizedDescription, files: [])
        }
    }

    private func exportBOM() {
        writeCSV(BOMExporter.csv(design), suffix: "-BOM.csv", title: "BOM 物料清单已生成")
    }

    private func exportPlacement() {
        writeCSV(PlacementExporter.csv(design), suffix: "-CPL.csv", title: "坐标文件 CPL 已生成")
    }

    private func writeCSV(_ csv: String, suffix: String, title: String) {
        let dir = exportDirectory()
        let target = dir.appendingPathComponent("\(baseName)\(suffix)")
        do {
            try csv.write(to: target, atomically: true, encoding: .utf8)
            let lineCount = csv.split(separator: "\n").count
            exported = ExportBundle(
                title: title,
                detail: "已生成 \(lineCount) 行 CSV（UTF-8），点下方按钮分享或保存。",
                files: [ExportFile(url: target, name: target.lastPathComponent)]
            )
        } catch {
            exported = ExportBundle(title: "导出失败", detail: error.localizedDescription, files: [])
        }
    }

    private func exportPNG() {
        guard let data = BoardSnapshot.renderPNG(design: design) else {
            exported = ExportBundle(title: "快照渲染失败", detail: "无法创建图片上下文。", files: [])
            return
        }
        let dir = exportDirectory()
        let target = dir.appendingPathComponent("\(baseName)-snapshot.png")
        do {
            try data.write(to: target, options: .atomic)
            exported = ExportBundle(
                title: "PNG 快照已生成",
                detail: "2000 × 1400 像素，点下方按钮分享或保存。",
                files: [ExportFile(url: target, name: target.lastPathComponent)]
            )
        } catch {
            exported = ExportBundle(title: "导出失败", detail: error.localizedDescription, files: [])
        }
    }

    private func prepareProjectFile() {
        var source = url
        if source == nil {
            let dir = exportDirectory()
            let target = dir.appendingPathComponent(DesignCodec.fileName(for: design.name))
            do {
                let data = try DesignCodec.encode(design)
                try data.write(to: target, options: .atomic)
                source = target
            } catch {
                exported = ExportBundle(title: "导出失败", detail: error.localizedDescription, files: [])
                return
            }
        }
        guard let fileURL = source else { return }
        exported = ExportBundle(
            title: "工程文件已就绪",
            detail: "这是可直接继续编辑的 .swifteda 工程文件。",
            files: [ExportFile(url: fileURL, name: fileURL.lastPathComponent)]
        )
    }
}