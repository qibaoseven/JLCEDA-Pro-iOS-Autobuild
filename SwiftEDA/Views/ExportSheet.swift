import SwiftUI
import UniformTypeIdentifiers
import SwiftEDACore

/// 导出与分享：Gerber + Excellon 制造文件、PNG 快照、.swifteda 工程文件。
struct ExportSheet: View {
    let design: Design
    let url: URL?
    var model: EditorViewModel? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var showGerberImporter = false

    @State private var exported: ExportBundle?
    @State private var showGerberPreview = false
    @State private var show3DPreview = false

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
                        icon: "eye.fill",
                        tint: Color(hex: 0x38BDF8),
                        title: "Gerber 预览",
                        subtitle: "内置 Gerber 解析器读回导出的各层（铜层 / 板框 / 钻孔）并叠层显示，可点图层开关",
                        buttonTitle: "预览"
                    ) {
                        showGerberPreview = true
                    }

                    exportRow(
                        icon: "cube.fill",
                        tint: Color(hex: 0xF472B6),
                        title: "3D 预览",
                        subtitle: "SceneKit 渲染板子、走线、焊盘、过孔与器件，可拖动旋转查看",
                        buttonTitle: "预览"
                    ) {
                        show3DPreview = true
                    }

                    exportRow(
                        icon: "square.stack.3d.up.fill",
                        tint: Color.edAccent,
                        title: "Gerber + Excellon 制造文件",
                        subtitle: "\(design.rules.activeCopperLayers.count) 个铜层（含内层）+ 铺铜/泪滴 + 任意板框 + PTH 钻孔（mm）",
                        buttonTitle: "生成"
                    ) {
                        exportGerber()
                    }

                    exportRow(
                        icon: "shippingbox.fill",
                        tint: Color(hex: 0x22C55E),
                        title: "一键下单资料包",
                        subtitle: "Gerber + BOM + CPL 坐标 + 下单说明.md 一次生成，全部一起分享给板厂 / SMT",
                        buttonTitle: "打包"
                    ) {
                        exportOrderPackage()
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
                        icon: "cube.transparent.fill",
                        tint: Color(hex: 0x818CF8),
                        title: "STEP 3D 模型（.step）",
                        subtitle: "ISO-10303-21 AP214 风格：板框拉伸体 + 器件实体盒，可导入 Fusion / SolidWorks / FreeCAD",
                        buttonTitle: "生成"
                    ) {
                        exportSTEP()
                    }

                    exportRow(
                        icon: "doc.richtext.fill",
                        tint: Color(hex: 0xF97316),
                        title: "IPC-2581 数字制造包（.xml）",
                        subtitle: "单一 XML：逻辑网络 / 器件 / BOM / 轮廓与走线，支持 IPC-2581 的 CAM 工具可直接读取",
                        buttonTitle: "生成"
                    ) {
                        exportIPC2581()
                    }

                    exportRow(
                        icon: "folder.fill.badge.plus",
                        tint: Color(hex: 0xEAB308),
                        title: "ODB++ 制造包",
                        subtitle: "标准目录结构：misc/info、matrix/matrix、steps/pcb/*、layers/<层>/features、drill、netlist",
                        buttonTitle: "生成"
                    ) {
                        exportODBPP()
                    }

                    exportRow(
                        icon: "list.bullet.rectangle.portrait.fill",
                        tint: Color(hex: 0x14B8A6),
                        title: "钻孔表（Markdown + CSV）",
                        subtitle: "按孔径统计数量、镀铜属性与坐标范围，含汇总表，可直接贴进工艺文档",
                        buttonTitle: "生成"
                    ) {
                        exportDrillTable()
                    }

                    exportRow(
                        icon: "rectangle.and.pencil.and.ellipsis",
                        tint: Color(hex: 0xF43F5E),
                        title: "装配图（SVG）",
                        subtitle: "顶/底层器件位号 + 轮廓 + 焊盘，矢量图可打印或贴工艺文件",
                        buttonTitle: "生成"
                    ) {
                        exportAssemblySVG()
                    }

                    if model != nil {
                        exportRow(
                            icon: "square.and.arrow.down.fill",
                            tint: Color(hex: 0x06B6D4),
                            title: "导入 Gerber 到当前版图",
                            subtitle: "读取 .gbr / .ger 文本（RS-274X），把走线/焊盘/区域并入当前工程的活动铜层（可撤销）",
                            buttonTitle: "选择文件"
                        ) {
                            showGerberImporter = true
                        }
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
        .sheet(isPresented: $showGerberPreview) {
            GerberPreviewSheet(design: design)
        }
        .sheet(isPresented: $show3DPreview) {
            Board3DSheet(design: design)
        }
        .fileImporter(isPresented: $showGerberImporter, allowedContentTypes: [.item]) { result in
            handleGerberImport(result)
        }
    }

    // MARK: 0.5 新增导出 / 导入

    private func handleGerberImport(_ result: Result<[URL], Error>) {
        guard let model else { return }
        do {
            guard let url = try result.get().first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                exported = ExportBundle(title: "导入失败", detail: "无法读取文件文本", files: [])
                return
            }
            let layer: LayerID = model.activeLayer.isCopper ? model.activeLayer : .topCopper
            try model.importGerber(text: text, layer: layer)
        } catch {
            exported = ExportBundle(title: "Gerber 导入失败", detail: error.localizedDescription, files: [])
        }
    }

    private func writeTextFiles(title: String, detail: String, items: [(name: String, content: String)]) {
        let dir = exportDirectory()
        var files: [ExportFile] = []
        do {
            for item in items {
                let target = dir.appendingPathComponent(item.name)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try item.content.write(to: target, atomically: true, encoding: .utf8)
                files.append(ExportFile(url: target, name: item.name))
            }
            exported = ExportBundle(title: title, detail: detail, files: files)
        } catch {
            exported = ExportBundle(title: "导出失败", detail: error.localizedDescription, files: [])
        }
    }

    private func exportSTEP() {
        let step = STEPExporter.export(design)
        writeTextFiles(title: "STEP 模型已生成", detail: "\(step.count) 字节，ISO-10303-21 实体模型（板 + 器件盒体）。", items: [("\(baseName).step", step)])
    }

    private func exportIPC2581() {
        let xml = IPC2581Exporter.export(design)
        writeTextFiles(title: "IPC-2581 已生成", detail: "\(xml.count) 字节 XML。", items: [("\(baseName)-ipc2581.xml", xml)])
    }

    private func exportODBPP() {
        let files = ODBPlusPlusExporter.files(design)
        writeTextFiles(title: "ODB++ 已生成", detail: "共 \(files.count) 个文件，保持目录结构分享后解压即可用。", items: files.map { ($0.path, $0.content) })
    }

    private func exportDrillTable() {
        let tools = DrillTableExporter.build(design)
        let md = DrillTableExporter.render(tools, format: .markdown) + "\n\n" + DrillTableExporter.summaryMarkdown(tools)
        let csv = DrillTableExporter.render(tools, format: .csv)
        writeTextFiles(title: "钻孔表已生成", detail: "\(tools.count) 种刀具，Markdown + CSV 两份。", items: [("\(baseName)-drill-table.md", md), ("\(baseName)-drill-table.csv", csv)])
    }

    private func exportAssemblySVG() {
        let svg = Self.assemblySVG(design: design)
        writeTextFiles(title: "装配图 SVG 已生成", detail: "顶/底层器件位号与轮廓矢量图，可直接打印。", items: [("\(baseName)-assembly.svg", svg)])
    }

    /// 生成简化装配图：板框 + 器件外框 + 焊盘 + 位号（顶层与底层分两栏绘制）。
    static func assemblySVG(design: Design) -> String {
        let b = design.board
        let pad: Double = 12
        let panelW = b.width + pad * 2
        let panelH = b.height + pad * 2 + 18
        let totalW = panelW * 2
        var s = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(totalW)mm\" height=\"\(panelH)mm\" viewBox=\"0 0 \(totalW) \(panelH)\">"
        s += "<rect width=\"100%\" height=\"100%\" fill=\"#ffffff\"/>"
        func panel(_ title: String, bottom: Bool, offsetX: Double) {
            s += "<g transform=\"translate(\(offsetX + pad),\(pad + 16))\">"
            s += "<rect x=\"0\" y=\"0\" width=\"\(b.width)\" height=\"\(b.height)\" fill=\"none\" stroke=\"#111\" stroke-width=\"0.35\"/>"
            for c in design.components {
                let onBottom = c.pads.contains { $0.isBottomSide }
                guard onBottom == bottom else { continue }
                let x = c.position.x - c.body.width / 2
                let y = c.position.y - c.body.height / 2
                s += String(format: "<rect x=\"%.2f\" y=\"%.2f\" width=\"%.2f\" height=\"%.2f\" fill=\"none\" stroke=\"#222\" stroke-width=\"0.2\"/>", x, y, c.body.width, c.body.height)
                for p in c.pads where p.isBottomSide == bottom {
                    s += String(format: "<rect x=\"%.2f\" y=\"%.2f\" width=\"%.2f\" height=\"%.2f\" fill=\"#d9b24c\" stroke=\"#7a5c00\" stroke-width=\"0.08\"/>", p.position.x - p.size.width / 2, p.position.y - p.size.height / 2, p.size.width, p.size.height)
                }
                let label = c.reference + (c.value.isEmpty ? "" : " (\(c.value))")
                s += String(format: "<text x=\"%.2f\" y=\"%.2f\" font-family=\"Helvetica,Arial\" font-size=\"1.2\" fill=\"#111\">%@</text>", c.position.x, y - 0.5, label)
            }
            s += "</g>"
            s += "<text x=\"\(offsetX + pad)\" y=\"\(pad + 8)\" font-family=\"Helvetica,Arial\" font-size=\"2.4\" font-weight=\"bold\" fill=\"#111\">\(title)</text>"
        }
        panel("Top Assembly（顶层）", bottom: false, offsetX: 0)
        panel("Bottom Assembly（底层）", bottom: true, offsetX: panelW)
        s += "</svg>"
        return s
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
        Text("导出说明：Gerber 为内置简化实现（直线段、圆形/矩形焊盘、铺铜填充线、泪滴 G36/G37 区域、任意多边形板框、内层铜箔），钻孔文件为公制 Excellon；「一键下单资料包」为本地打包（不调用板厂私有下单接口），生成后请在专业 CAM 工具中复核再投板。")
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
                detail: "\(files.count) 个文件已写入临时目录，点下方按钮通过系统分享保存到“文件”或发送给板厂。",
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

    private func exportOrderPackage() {
        let generated = GerberExporter.export(design)
        let dir = exportDirectory().appendingPathComponent("Order-\(baseName)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        var files: [ExportFile] = []
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for f in generated {
                let target = dir.appendingPathComponent(f.name)
                try f.contents.write(to: target, atomically: true, encoding: .utf8)
                files.append(ExportFile(url: target, name: f.name))
            }
            let bom = dir.appendingPathComponent("\(baseName)-BOM.csv")
            try BOMExporter.csv(design).write(to: bom, atomically: true, encoding: .utf8)
            files.append(ExportFile(url: bom, name: bom.lastPathComponent))
            let cpl = dir.appendingPathComponent("\(baseName)-CPL.csv")
            try PlacementExporter.csv(design).write(to: cpl, atomically: true, encoding: .utf8)
            files.append(ExportFile(url: cpl, name: cpl.lastPathComponent))

            let sizeMM = "\(Int(design.board.width.rounded())) × \(Int(design.board.height.rounded())) mm"
            let readme = """
            # \(design.name) 下单说明

            - 板框尺寸：\(sizeMM)（\(design.board.isCustomOutline ? "自定义多边形板框" : "圆角 \(design.board.cornerRadius.fixed(1)) mm")）
            - 铜层数：\(design.rules.activeCopperLayers.count) 层（\(design.rules.activeCopperLayers.map { $0.shortName }.joined(separator: " / "))）
            - 板厚：1.6 mm（建议）
            - 最小线宽：\(design.rules.minTrackWidth.fixed(2)) mm / 最小间距：\(design.rules.clearance.fixed(2)) mm / 最小钻孔：\(design.rules.minDrill.fixed(2)) mm
            - 器件数：\(design.components.count)，走线：\(design.tracks.count) 段，过孔：\(design.vias.count) 个
            - 铺铜：\(design.pours.count) 块，禁止区域：\(design.keepouts.count) 个，泪滴：\(design.rules.teardropsEnabled ? "已开启" : "未开启")
            - 表面处理 / 阻焊颜色：请按需要在下单页面选择

            文件清单：
            - Gerber（RS-274X，mm）：\(generated.filter { $0.name.hasSuffix(".gbr") }.map { $0.name }.joined(separator: "、"))
            - 钻孔（Excellon 公制）：\(generated.filter { $0.name.hasSuffix(".drl") }.map { $0.name }.joined(separator: "、"))
            - 贴片 BOM / 坐标：\(baseName)-BOM.csv、\(baseName)-CPL.csv

            提示：本资料包由 SwiftEDA 本地生成（不调用板厂私有下单接口）；投板前请在专业 CAM 工具（如 JLCEDA Pro / Gerber Viewer）中复核。
            """
            let readmeURL = dir.appendingPathComponent("下单说明.md")
            try readme.write(to: readmeURL, atomically: true, encoding: .utf8)
            files.append(ExportFile(url: readmeURL, name: readmeURL.lastPathComponent))

            exported = ExportBundle(
                title: "下单资料包已就绪（\(files.count) 个文件）",
                detail: "Gerber + 钻孔 + BOM + CPL + 下单说明已生成，点下方按钮一次性分享 / 保存。",
                files: files
            )
        } catch {
            exported = ExportBundle(title: "打包失败", detail: error.localizedDescription, files: [])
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