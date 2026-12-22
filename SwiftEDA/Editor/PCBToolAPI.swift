import Foundation
import SwiftEDACore

/// 提供给 AI 的工具描述（JSON Schema）。
struct AIToolSpec {
    let name: String
    let description: String
    let parameters: [String: Any]
}

/// AI 可调用的 PCB 操作接口。
///
/// 设计原则：**用户能做的，AI 通过同名/同语义工具也能做**——
/// 查看设计、放置/移动/旋转/删除器件、走线、打过孔、改规则、切换图层、
/// 选中/检查、DRC、飞线、测量、视口、撤销重做、导出 Gerber/BOM/坐标、备份与恢复、保存。
/// 所有修改都走 `EditorViewModel.applyDesignChange`：自动入撤销栈 + 标记脏 + 自动保存，
/// 与手动操作完全一致；每次 AI 消息前的自动备份由 `AIChatViewModel` 负责。
@MainActor
final class PCBToolAPI {

    weak var model: EditorViewModel?
    private let backupStore: BackupStore
    private let settings: AppSettings

    init(model: EditorViewModel, backupStore: BackupStore = .shared, settings: AppSettings = .shared) {
        self.model = model
        self.backupStore = backupStore
        self.settings = settings
    }

    // MARK: - Tool specs

    static let specs: [AIToolSpec] = [
        AIToolSpec(
            name: "get_design_state",
            description: "获取当前 PCB 工程完整状态：板框、规则、栅格、活动层、当前选择、全部器件（位号/值/封装/坐标/旋转/每个焊盘的网络与坐标）、走线与过孔数量、网络列表、飞线数、DRC 违规数、统计。开始任何任务前先调用它了解现状。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "list_footprints",
            description: "列出封装库中可用的全部器件模板（id、名称、封装名、位号前缀、焊盘数、贴片/插件、默认值）。place_component 的 template 参数使用这里返回的 id。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "get_component",
            description: "按位号（如 R1、U1）查询单个器件的详细信息，包括每个焊盘号、坐标、网络。",
            parameters: obj(["reference": str("器件位号")], required: ["reference"])
        ),
        AIToolSpec(
            name: "place_component",
            description: "在板上放置一个器件。坐标单位 mm（原点在板左上角，x 向右，y 向下）；rotation 为逆时针角度（0/90/180/270 建议）；每个焊盘会自动分配独立网络。可用 reference/value 覆盖自动位号与默认值。",
            parameters: obj([
                "template": str("封装库模板 id（见 list_footprints，例如 soic8、dip8、resistor0603、led0805、powerHeader2P）"),
                "x": num("中心 X（mm）"),
                "y": num("中心 Y（mm）"),
                "rotation": num("旋转角度（度），默认 0"),
                "reference": str("可选。指定位号，如 R5；不填则自动编号"),
                "value": str("可选。指定器件值，如 10k；不填用模板默认值")
            ], required: ["template", "x", "y"])
        ),
        AIToolSpec(
            name: "move_component",
            description: "把指定位号的器件移动到新位置（中心坐标，mm），位置会被限制在板框内。",
            parameters: obj([
                "reference": str("器件位号"),
                "x": num("新中心 X（mm）"),
                "y": num("新中心 Y（mm）")
            ], required: ["reference", "x", "y"])
        ),
        AIToolSpec(
            name: "rotate_component",
            description: "把指定位号的器件旋转指定角度（默认顺时针 90°，等价于内部角度减 90 的约定由系统处理，直接给出正的角度即可）。",
            parameters: obj([
                "reference": str("器件位号"),
                "degrees": num("旋转角度，默认 90")
            ], required: ["reference"])
        ),
        AIToolSpec(
            name: "delete_object",
            description: "删除对象。kind=component 按 reference（或 id）删除器件并清理孤立网络；kind=track/via 按 id 或坐标 (x,y) 命中删除；kind=selection 删除当前选中对象。",
            parameters: obj([
                "kind": str("对象类型", enumValues: ["component", "track", "via", "selection"]),
                "reference": str("位号（kind=component 时可用）"),
                "id": str("UUID 字符串（track/via 可用）"),
                "x": num("坐标 X（mm），用于命中"),
                "y": num("坐标 Y（mm），用于命中")
            ], required: ["kind"])
        ),
        AIToolSpec(
            name: "add_track",
            description: "沿折线添加一段或多段走线（单位 mm）。points 为顶点列表 [[x,y],...]（至少 2 个点），相邻点之间生成一条走线；layer 默认 F.Cu；width 默认当前线宽；net 可选（网络名，如 GND/VCC，不存在会自动新建；不填则尝试从起点继承已有网络）。",
            parameters: obj([
                "points": arr("折线顶点 [[x,y], ...]", items: ["type": "array", "items": ["type": "number"]]),
                "layer": str("布线层", enumValues: ["F.Cu", "B.Cu"]),
                "width": num("线宽 mm，默认 0.3"),
                "net": str("可选。网络名")
            ], required: ["points"])
        ),
        AIToolSpec(
            name: "add_via",
            description: "在坐标 (x,y) 放置一个贯通顶层/底层的过孔。diameter/drill 默认取设计规则值；net 可选（不填则尝试从该点已有铜继承网络）。",
            parameters: obj([
                "x": num("X（mm）"),
                "y": num("Y（mm）"),
                "diameter": num("外径 mm，默认规则值"),
                "drill": num("钻孔 mm，默认规则值"),
                "net": str("可选。网络名")
            ], required: ["x", "y"])
        ),
        AIToolSpec(
            name: "set_rules",
            description: "修改设计规则与栅格（只传需要改的字段）：grid 栅格 mm、track_width 默认线宽、clearance 安全间距、edge_clearance 板边距离、via_diameter 过孔外径、via_drill 过孔钻孔、min_track_width 最小线宽、min_drill 最小钻孔。",
            parameters: obj([
                "grid": num("栅格 mm"),
                "track_width": num("默认线宽 mm"),
                "clearance": num("安全间距 mm"),
                "edge_clearance": num("板边距离 mm"),
                "via_diameter": num("过孔外径 mm"),
                "via_drill": num("过孔钻孔 mm"),
                "min_track_width": num("最小线宽 mm"),
                "min_drill": num("最小钻孔 mm")
            ])
        ),
        AIToolSpec(
            name: "set_active_layer",
            description: "切换当前布线层（顶层 F.Cu / 底层 B.Cu）。",
            parameters: obj(["layer": str("布线层", enumValues: ["F.Cu", "B.Cu"])], required: ["layer"])
        ),
        AIToolSpec(
            name: "set_layer_visibility",
            description: "切换某图层的可见性。layer 可用 F.Cu、B.Cu、F.Silkscreen、B.Silkscreen、Edge.Cuts。",
            parameters: obj([
                "layer": str("图层 ID", enumValues: ["F.Cu", "B.Cu", "F.Silkscreen", "B.Silkscreen", "Edge.Cuts"]),
                "visible": bool("是否可见")
            ], required: ["layer", "visible"])
        ),
        AIToolSpec(
            name: "select_object",
            description: "在编辑器里选中一个对象，以便检查器显示它。kind=component 用 reference 或 (x,y) 命中；kind=track/via 用 id 或 (x,y)；kind=pad 用 reference + pad（焊盘号）。",
            parameters: obj([
                "kind": str("对象类型", enumValues: ["component", "track", "via", "pad", "none"]),
                "reference": str("位号"),
                "pad": str("焊盘号（kind=pad 时）"),
                "id": str("UUID"),
                "x": num("坐标 X（mm）"),
                "y": num("坐标 Y（mm）")
            ], required: ["kind"])
        ),
        AIToolSpec(
            name: "get_selection",
            description: "获取当前选中的对象及其属性。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "run_drc",
            description: "运行设计规则检查（线宽、间距、孔径、焊环、板边），返回违规列表（类型、说明、位置）。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "get_ratsnest",
            description: "获取未布通飞线列表（每条飞线的网络名、起点、终点、长度），并返回未布通数量。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "measure_distance",
            description: "测量两点之间的直线距离（mm、mil 以及 Δx、Δy）。",
            parameters: obj([
                "x1": num("起点 X（mm）"), "y1": num("起点 Y（mm）"),
                "x2": num("终点 X（mm）"), "y2": num("终点 Y（mm）")
            ], required: ["x1", "y1", "x2", "y2"])
        ),
        AIToolSpec(
            name: "set_view",
            description: "调整画布视口：传 fit=true 适应整块板；或传 x,y 把视口中心移动到该点；points_per_mm 可选设置缩放（2~120 pt/mm）。fit 测量结果时可以调用。",
            parameters: obj([
                "fit": bool("true 则适应整块板"),
                "x": num("视口中心 X（mm）"),
                "y": num("视口中心 Y（mm）"),
                "points_per_mm": num("缩放比例 pt/mm")
            ])
        ),
        AIToolSpec(
            name: "undo",
            description: "撤销上一步编辑（与用户点顶栏撤销相同）。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "redo",
            description: "重做被撤销的编辑。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "save_design",
            description: "立即把当前工程保存到磁盘（正常编辑会自动保存，通常不需要手动调用）。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "backup_now",
            description: "立即为当前 PCB 创建一份备份快照（保存在本机 Backups 目录，按保留天数自动清理）。",
            parameters: obj(["reason": str("备份原因备注，例如 before-ai-batch")])
        ),
        AIToolSpec(
            name: "list_backups",
            description: "列出本机现有的 PCB 备份（id、创建时间、原因、器件数、大小）。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "restore_backup",
            description: "把 PCB 恢复到指定 id 的备份（恢复前的状态也会进入撤销栈，可再撤销回来）。",
            parameters: obj(["id": str("备份 id，来自 list_backups")], required: ["id"])
        ),
        AIToolSpec(
            name: "export_gerber",
            description: "生成 Gerber 与 Excellon 钻孔文件（F.Cu、B.Cu、Edge.Cuts、PTH.drl）并写入临时导出目录，返回文件名列表（供用户分享）。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "export_bom",
            description: "导出物料清单 BOM CSV（Comment,Designator,Footprint,Quantity），写入临时导出目录并返回文件预览。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "export_pick_and_place",
            description: "导出贴片坐标文件 CSV（Designator,Val,Package,Mid X,Mid Y,Layer,Rotation），写入临时导出目录并返回文件预览。",
            parameters: obj([:])
        )
    ]

    // MARK: - Schema helpers

    private static func obj(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
        var d: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { d["required"] = required }
        return d
    }

    private static func str(_ description: String, enumValues: [String]? = nil) -> [String: Any] {
        var d: [String: Any] = ["type": "string", "description": description]
        if let enumValues { d["enum"] = enumValues }
        return d
    }

    private static func num(_ description: String) -> [String: Any] { ["type": "number", "description": description] }
    private static func bool(_ description: String) -> [String: Any] { ["type": "boolean", "description": description] }
    private static func arr(_ description: String, items: [String: Any]) -> [String: Any] {
        ["type": "array", "description": description, "items": items]
    }

    // MARK: - Execute

    func execute(name: String, arguments: [String: Any]) -> String {
        guard let model else { return fail("编辑器未就绪") }
        let args = arguments

        switch name {
        case "get_design_state":
            return ok(designState(model: model))

        case "list_footprints":
            let list: [[String: Any]] = FootprintLibrary.all.map { t in
                [
                    "id": t.id, "name": t.name, "footprint": t.footprint,
                    "reference_prefix": t.referencePrefix, "pad_count": t.padCount,
                    "mount": t.mountLabel, "default_value": t.defaultValue
                ]
            }
            return ok(["footprints": list])

        case "get_component":
            guard let ref = string(args, "reference") else { return fail("缺少 reference") }
            guard let c = findComponent(reference: ref, in: model.design) else { return fail("找不到位号为 \(ref) 的器件") }
            return ok(componentJSON(c, design: model.design))

        case "place_component":
            return placeComponent(args, model: model)

        case "move_component":
            guard let ref = string(args, "reference"), let x = number(args, "x"), let y = number(args, "y") else {
                return fail("需要 reference、x、y")
            }
            var moved = false
            var finalPos = Vec2(x, y)
            model.applyDesignChange("AI: 移动 \(ref) → (\(round2(x)), \(round2(y)))") { d in
                guard let idx = d.components.firstIndex(where: { $0.reference.caseInsensitiveCompare(ref) == .orderedSame }) else { return }
                let id = d.components[idx].id
                let cx = min(max(x, 0.5), max(0.5, d.board.width - 0.5))
                let cy = min(max(y, 0.5), max(0.5, d.board.height - 0.5))
                finalPos = Vec2(cx, cy)
                d.setComponentPosition(id, to: finalPos)
                moved = true
            }
            return moved ? ok(["moved": ref, "x": round2(finalPos.x), "y": round2(finalPos.y)]) : fail("找不到位号为 \(ref) 的器件，或位置未变化")

        case "rotate_component":
            guard let ref = string(args, "reference") else { return fail("缺少 reference") }
            let degrees = number(args, "degrees") ?? 90
            var okFlag = false
            model.applyDesignChange("AI: 旋转 \(ref) \(Int(degrees))°") { d in
                guard let c = findComponent(reference: ref, in: d) else { return }
                d.rotateComponent(c.id, byDegrees: degrees)
                okFlag = true
            }
            guard okFlag else { return fail("找不到位号为 \(ref) 的器件") }
            let rot = findComponent(reference: ref, in: model.design)?.rotation ?? 0
            return ok(["rotated": ref, "rotation": round2(rot)])

        case "delete_object":
            return deleteObject(args, model: model)

        case "add_track":
            return addTrack(args, model: model)

        case "add_via":
            return addVia(args, model: model)

        case "set_rules":
            return setRules(args, model: model)

        case "set_active_layer":
            guard let layer = parseCopperLayer(string(args, "layer")) else { return fail("layer 只能是 F.Cu 或 B.Cu") }
            model.activeLayer = layer
            return ok(["active_layer": layer.shortName])

        case "set_layer_visibility":
            guard let raw = string(args, "layer"), let layer = LayerID(rawValue: raw) else {
                return fail("layer 需为 F.Cu、B.Cu、F.Silkscreen、B.Silkscreen、Edge.Cuts 之一")
            }
            guard let visible = args["visible"] as? Bool else { return fail("缺少 visible") }
            model.layerVisibility[layer] = visible
            return ok(["layer": raw, "visible": visible])

        case "select_object":
            return selectObject(args, model: model)

        case "get_selection":
            return ok(["selection": selectionJSON(model.selection, design: model.design)])

        case "run_drc":
            let violations = DRCEngine.check(model.design)
            let list: [[String: Any]] = violations.map {
                ["kind": "\($0.kind)", "title": $0.kind.title, "message": $0.message,
                 "x": round2($0.location.x), "y": round2($0.location.y)]
            }
            return ok(["violation_count": violations.count, "violations": list])

        case "get_ratsnest":
            let airwires = model.design.airwires()
            let list: [[String: Any]] = airwires.map {
                ["net": $0.netName, "from": [round2($0.from.x), round2($0.from.y)],
                 "to": [round2($0.to.x), round2($0.to.y)], "length": round2($0.length)]
            }
            return ok(["unrouted": airwires.count, "airwires": list])

        case "measure_distance":
            guard let x1 = number(args, "x1"), let y1 = number(args, "y1"),
                  let x2 = number(args, "x2"), let y2 = number(args, "y2") else {
                return fail("需要 x1、y1、x2、y2")
            }
            let a = Vec2(x1, y1), b = Vec2(x2, y2)
            let dist = a.distance(to: b)
            return ok(["distance_mm": round3(dist), "distance_mil": round3(dist / 0.0254),
                       "dx_mm": round3(abs(x2 - x1)), "dy_mm": round3(abs(y2 - y1))])

        case "set_view":
            if (args["fit"] as? Bool) == true {
                model.fitBoard()
            } else {
                let cx = number(args, "x") ?? model.viewport.center.x
                let cy = number(args, "y") ?? model.viewport.center.y
                let ppm = number(args, "points_per_mm")
                model.focusViewport(at: Vec2(cx, cy), pointsPerMM: ppm)
            }
            return ok(["center_x": round2(model.viewport.center.x), "center_y": round2(model.viewport.center.y),
                       "points_per_mm": round2(model.viewport.pointsPerMM)])

        case "undo":
            model.undo()
            return ok(["undone": true, "can_undo": model.canUndo, "can_redo": model.canRedo])

        case "redo":
            model.redo()
            return ok(["redone": true, "can_undo": model.canUndo, "can_redo": model.canRedo])

        case "save_design":
            model.save()
            return ok(["saved": true, "dirty": model.isDirty])

        case "backup_now":
            let reason = string(args, "reason") ?? "ai"
            if let item = backupStore.createBackup(of: model.design, reason: sanitizedReason(reason)) {
                return ok(backupJSON(item))
            }
            return fail(backupStore.lastError ?? "备份失败")

        case "list_backups":
            return ok(["retention_days": settings.backupRetentionDays,
                       "backups": backupStore.backups.map(backupJSON)])

        case "restore_backup":
            guard let id = string(args, "id") else { return fail("缺少 id") }
            guard let item = backupStore.backups.first(where: { $0.id == id }) ?? backupStore.backups.first(where: { $0.id.hasPrefix(id) }) else {
                return fail("找不到备份 \(id)，可先调用 list_backups")
            }
            guard let design = backupStore.load(item) else { return fail("备份文件损坏，无法读取") }
            model.restoreDesign(design, label: "AI: 已恢复备份 \(item.id.prefix(15))")
            return ok(["restored": item.id, "design": design.name])

        case "export_gerber":
            let files = GerberExporter.export(model.design)
            let dir = exportDirectory()
            var names: [String] = []
            do {
                for f in files {
                    try f.contents.write(to: dir.appendingPathComponent(f.name), atomically: true, encoding: .utf8)
                    names.append(f.name)
                }
            } catch {
                return fail("写入导出文件失败：\(error.localizedDescription)")
            }
            return ok(["files": names, "directory": dir.path])

        case "export_bom":
            let csv = BOMExporter.csv(model.design)
            return writeExport(name: "\(baseName(model.design))-BOM.csv", content: csv)

        case "export_pick_and_place":
            let csv = PlacementExporter.csv(model.design)
            return writeExport(name: "\(baseName(model.design))-CPL.csv", content: csv)

        default:
            return fail("未知工具：\(name)")
        }
    }

    // MARK: - Operations

    private func placeComponent(_ args: [String: Any], model: EditorViewModel) -> String {
        guard let key = string(args, "template") else { return fail("缺少 template，可先调用 list_footprints") }
        guard let x = number(args, "x"), let y = number(args, "y") else { return fail("缺少 x 或 y") }
        guard let tpl = FootprintLibrary.template(id: key) ?? FootprintLibrary.all.first(where: { $0.name == key || $0.footprint == key }) else {
            return fail("未知模板 \(key)，可先调用 list_footprints")
        }
        let rotation = number(args, "rotation") ?? 0
        var newID: UUID?
        var finalRef = ""
        let changed = model.applyDesignChange("AI: 放置 \(tpl.name)") { d in
            let cx = min(max(x, 0.5), max(0.5, d.board.width - 0.5))
            let cy = min(max(y, 0.5), max(0.5, d.board.height - 0.5))
            let id = d.place(template: tpl, at: Vec2(cx, cy), rotation: rotation)
            if let idx = d.componentIndex(withID: id) {
                if let ref = string(args, "reference"), !ref.isEmpty { d.components[idx].reference = ref }
                if let val = string(args, "value"), !val.isEmpty { d.components[idx].value = val }
                finalRef = d.components[idx].reference
            }
            newID = id
        }
        guard changed, let id = newID else { return fail("放置失败（位置无效或超出板框）") }
        model.selection = .component(id)
        return ok(["placed": finalRef, "template": tpl.id, "pads": tpl.padCount, "id": id.uuidString])
    }

    private func deleteObject(_ args: [String: Any], model: EditorViewModel) -> String {
        guard let kind = string(args, "kind") else { return fail("缺少 kind") }
        if kind == "selection" {
            guard model.selection != nil else { return fail("当前没有选中对象") }
            model.deleteSelection()
            return ok(["deleted": "selection"])
        }
        if kind == "component" {
            var deleted = ""
            model.applyDesignChange("AI: 删除器件") { d in
                guard let c = findComponent(reference: string(args, "reference"), id: string(args, "id"), point: pointArg(args), in: d) else { return }
                deleted = c.reference
                d.delete(.component(c.id))
                d.pruneUnusedNets()
            }
            return deleted.isEmpty ? fail("找不到要删除的器件") : ok(["deleted": "component \(deleted)"])
        }
        if kind == "track" || kind == "via" {
            var deleted = false
            model.applyDesignChange("AI: 删除\(kind == "track" ? "走线" : "过孔")") { d in
                if kind == "track" {
                    if let idStr = string(args, "id"), let id = UUID(uuidString: idStr), d.track(withID: id) != nil {
                        d.delete(.track(id)); deleted = true
                    } else if let p = pointArg(args), let hit = d.hitTest(p, tolerance: 0.4), case .track = hit {
                        d.delete(hit); deleted = true
                    } else if let p = pointArg(args), let nearest = d.tracks.min(by: { distanceToTrack(p, $0) < distanceToTrack(p, $1) }), distanceToTrack(p, nearest) < 0.4 {
                        d.delete(.track(nearest.id)); deleted = true
                    }
                } else {
                    if let idStr = string(args, "id"), let id = UUID(uuidString: idStr), d.via(withID: id) != nil {
                        d.delete(.via(id)); deleted = true
                    } else if let p = pointArg(args), let hit = d.hitTest(p, tolerance: 0.4), case .via = hit {
                        d.delete(hit); deleted = true
                    } else if let p = pointArg(args), let nearest = d.vias.min(by: { $0.position.distance(to: p) < $1.position.distance(to: p) }), nearest.position.distance(to: p) < 0.4 {
                        d.delete(.via(nearest.id)); deleted = true
                    }
                }
            }
            return deleted ? ok(["deleted": kind]) : fail("找不到要删除的\(kind == "track" ? "走线" : "过孔")（请传 id 或靠近对象的 x,y）")
        }
        return fail("kind 只能是 component、track、via 或 selection")
    }

    private func addTrack(_ args: [String: Any], model: EditorViewModel) -> String {
        guard let raw = args["points"] as? [Any] else { return fail("points 必须是 [[x,y], ...]") }
        var pts: [Vec2] = []
        for item in raw {
            if let pair = item as? [Any], pair.count >= 2, let x = doubleValue(pair[0]), let y = doubleValue(pair[1]) {
                pts.append(Vec2(x, y))
            } else if let dict = item as? [String: Any], let x = number(dict, "x"), let y = number(dict, "y") {
                pts.append(Vec2(x, y))
            }
        }
        guard pts.count >= 2 else { return fail("至少需要 2 个顶点") }
        let layer = parseCopperLayer(string(args, "layer")) ?? model.activeLayer
        let width = number(args, "width") ?? model.routeWidth
        guard width > 0 else { return fail("width 必须大于 0") }
        let netName = string(args, "net")
        var added = 0
        var usedNet = ""
        model.applyDesignChange("AI: 添加走线") { d in
            let netID = resolveNetID(netName, in: &d) ?? d.netID(at: pts[0], tolerance: 0.05)
            usedNet = d.netName(for: netID)
            let ids = d.addTrackPath(pts, layer: layer, width: width, netID: netID)
            added = ids.count
        }
        guard added > 0 else { return fail("没有生成任何走线（顶点可能重合）") }
        return ok(["tracks_added": added, "layer": layer.shortName, "width": width, "net": usedNet])
    }

    private func addVia(_ args: [String: Any], model: EditorViewModel) -> String {
        guard let x = number(args, "x"), let y = number(args, "y") else { return fail("缺少 x 或 y") }
        var out = ""
        let changed = model.applyDesignChange("AI: 添加过孔 (\(round2(x)), \(round2(y)))") { d in
            let pos = Vec2(x, y)
            guard d.board.box.contains(pos) else { return }
            let diameter = number(args, "diameter") ?? d.rules.viaDiameter
            let drill = number(args, "drill") ?? d.rules.viaDrill
            let netID = resolveNetID(string(args, "net"), in: &d) ?? d.netID(at: pos, tolerance: 0.05)
            let id = d.addVia(at: pos, diameter: diameter, drill: drill, netID: netID)
            out = "{\"id\":\"\(id.uuidString)\",\"net\":\"\(d.netName(for: netID))\"}"
        }
        if !changed { return fail("放置失败：坐标在板框外") }
        let net = findNetNameInJSON(out)
        return ok(["via_added": true, "x": round2(x), "y": round2(y), "net": net])
    }

    private func setRules(_ args: [String: Any], model: EditorViewModel) -> String {
        var changedKeys: [String] = []
        model.applyDesignChange("AI: 修改设计规则") { d in
            func apply(_ key: String, _ set: (inout DesignRules, Double) -> Void) {
                if let v = number(args, key), v > 0 { set(&d.rules, v); changedKeys.append(key) }
            }
            apply("grid") { $0.grid = $1 }
            apply("track_width") { $0.trackWidth = $1 }
            apply("clearance") { $0.clearance = $1 }
            apply("edge_clearance") { $0.edgeClearance = $1 }
            apply("via_diameter") { $0.viaDiameter = $1 }
            apply("via_drill") { $0.viaDrill = $1 }
            apply("min_track_width") { $0.minTrackWidth = $1 }
            apply("min_drill") { $0.minDrill = $1 }
        }
        guard !changedKeys.isEmpty else { return fail("没有可用的正数规则参数（grid、track_width、clearance、edge_clearance、via_diameter、via_drill、min_track_width、min_drill）") }
        let r = model.design.rules
        return ok(["changed": changedKeys, "grid": r.grid, "track_width": r.trackWidth, "clearance": r.clearance,
                   "edge_clearance": r.edgeClearance, "via_diameter": r.viaDiameter, "via_drill": r.viaDrill])
    }

    private func selectObject(_ args: [String: Any], model: EditorViewModel) -> String {
        guard let kind = string(args, "kind") else { return fail("缺少 kind") }
        if kind == "none" {
            model.selection = nil
            return ok(["selection": "none"])
        }
        let p = pointArg(args)

        if kind == "component" {
            guard let c = findComponent(reference: string(args, "reference"), id: string(args, "id"), point: p, in: model.design) else {
                return fail("找不到器件")
            }
            model.selection = .component(c.id)
        } else if kind == "pad" {
            guard let c = findComponent(reference: string(args, "reference"), id: nil, point: p, in: model.design) else { return fail("找不到器件") }
            guard let padNo = string(args, "pad"), let pad = c.pad(number: padNo) else { return fail("器件 \(c.reference) 没有号为 \(string(args, "pad") ?? "") 的焊盘") }
            model.selection = .pad(componentID: c.id, padID: pad.id)
        } else if kind == "track" {
            if let idStr = string(args, "id"), let id = UUID(uuidString: idStr), model.design.track(withID: id) != nil {
                model.selection = .track(id)
            } else if let p, let hit = model.design.hitTest(p, tolerance: 0.4) {
                model.tapSelect(hit)
            } else { return fail("找不到走线") }
        } else if kind == "via" {
            if let idStr = string(args, "id"), let id = UUID(uuidString: idStr), model.design.via(withID: id) != nil {
                model.selection = .via(id)
            } else if let p, let hit = model.design.hitTest(p, tolerance: 0.4) {
                model.tapSelect(hit)
            } else { return fail("找不到过孔") }
        } else {
            return fail("kind 只能是 component、track、via、pad 或 none")
        }
        return ok(["selection": selectionJSON(model.selection, design: model.design)])
    }

    // MARK: - JSON builders

    private func designState(model: EditorViewModel) -> [String: Any] {
        let d = model.design
        let stats = d.stats
        let drcCount = DRCEngine.check(d).count
        let airwires = d.airwires()
        return [
            "name": d.name,
            "board": ["width": d.board.width, "height": d.board.height, "corner_radius": d.board.cornerRadius,
                      "units": "mm", "coordinate_system": "原点在板左上角，x 向右，y 向下"],
            "rules": ["grid": d.rules.grid, "track_width": d.rules.trackWidth, "clearance": d.rules.clearance,
                      "edge_clearance": d.rules.edgeClearance, "via_diameter": d.rules.viaDiameter,
                      "via_drill": d.rules.viaDrill, "min_track_width": d.rules.minTrackWidth, "min_drill": d.rules.minDrill],
            "active_layer": model.activeLayer.shortName,
            "visible_layers": LayerID.allCases.filter { model.layerVisibility[$0] ?? true }.map { $0.rawValue },
            "selection": selectionJSON(model.selection, design: d),
            "stats": ["components": stats.componentCount, "pads": stats.padCount, "tracks": stats.trackCount,
                      "vias": stats.viaCount, "nets": stats.netCount, "total_track_length_mm": round2(stats.totalTrackLength)],
            "unrouted_airwires": airwires.count,
            "drc_violation_count": drcCount,
            "nets": d.nets.map { $0.name },
            "components": d.components.map { componentJSON($0, design: d) },
            "tracks": d.tracks.map { ["id": $0.id.uuidString, "layer": $0.layer.shortName, "from": [$0.start.x, $0.start.y], "to": [$0.end.x, $0.end.y], "width": $0.width, "net": d.netName(for: $0.netID)] as [String: Any] },
            "vias": d.vias.map { ["id": $0.id.uuidString, "x": $0.position.x, "y": $0.position.y, "diameter": $0.diameter, "drill": $0.drill, "net": d.netName(for: $0.netID)] as [String: Any] }
        ]
    }

    private func componentJSON(_ c: Component, design: Design) -> [String: Any] {
        [
            "id": c.id.uuidString,
            "reference": c.reference,
            "value": c.value,
            "footprint": c.footprint,
            "type": c.typeLabel,
            "x": round3(c.position.x),
            "y": round3(c.position.y),
            "rotation": c.rotation,
            "body": ["width": c.body.width, "height": c.body.height],
            "pads": c.pads.map { p -> [String: Any] in
                ["number": p.number, "x": round3(p.position.x), "y": round3(p.position.y),
                 "net": design.netName(for: p.netID), "size": [p.size.width, p.size.height], "shape": p.shape.rawValue]
            }
        ]
    }

    private func selectionJSON(_ selection: Selection?, design: Design) -> Any {
        guard let selection else { return "none" }
        switch selection {
        case .component(let id):
            guard let c = design.component(withID: id) else { return "none" }
            return ["kind": "component", "reference": c.reference, "value": c.value, "x": c.position.x, "y": c.position.y]
        case .pad(let cid, let pid):
            guard let c = design.component(withID: cid), let p = c.pad(withID: pid) else { return "none" }
            return ["kind": "pad", "reference": c.reference, "pad": p.number, "net": design.netName(for: p.netID)]
        case .track(let id):
            guard let t = design.track(withID: id) else { return "none" }
            return ["kind": "track", "id": id.uuidString, "layer": t.layer.shortName, "width": t.width, "net": design.netName(for: t.netID)]
        case .via(let id):
            guard let v = design.via(withID: id) else { return "none" }
            return ["kind": "via", "id": id.uuidString, "x": v.position.x, "y": v.position.y, "net": design.netName(for: v.netID)]
        }
    }

    private func backupJSON(_ item: BackupItem) -> [String: Any] {
        [
            "id": item.id, "created_at": isoString(item.createdAt), "reason": item.reason,
            "design": item.designName, "components": item.componentCount, "tracks": item.trackCount,
            "size_bytes": item.sizeBytes
        ]
    }

    // MARK: - Small helpers

    private func findComponent(reference: String? = nil, id: String? = nil, point: Vec2? = nil, in design: Design) -> Component? {
        if let reference {
            if let c = design.components.first(where: { $0.reference.caseInsensitiveCompare(reference) == .orderedSame }) { return c }
        }
        if let id, let uuid = UUID(uuidString: id), let c = design.component(withID: uuid) { return c }
        if let point {
            if let hit = design.hitTest(point, tolerance: 0.5) {
                switch hit {
                case .component(let id): return design.component(withID: id)
                case .pad(let cid, _): return design.component(withID: cid)
                default: break
                }
            }
            if let c = design.components.min(by: { $0.position.distance(to: point) < $1.position.distance(to: point) }),
               c.boundingBox.expanded(by: 0.5).contains(point) {
                return c
            }
        }
        return nil
    }

    nonisolated private func parseCopperLayer(_ raw: String?) -> LayerID? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "f.cu", "top", "topcopper", "top_copper", "f_cu", "顶层", "顶层铜箔": return .topCopper
        case "b.cu", "bottom", "bottomcopper", "bottom_copper", "b_cu", "底层", "底层铜箔": return .bottomCopper
        default: return nil
        }
    }

    private func resolveNetID(_ name: String?, in design: inout Design, createIfMissing: Bool = true) -> UUID? {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let existing = design.nets.first(where: { $0.name.caseInsensitiveCompare(raw) == .orderedSame }) { return existing.id }
        guard createIfMissing else { return nil }
        let net = Net(id: UUID(), name: raw)
        design.nets.append(net)
        return net.id
    }

    nonisolated private func distanceToTrack(_ p: Vec2, _ t: Track) -> Double {
        Geometry.pointSegmentDistance(p, t.start, t.end).distance
    }

    nonisolated private func pointArg(_ args: [String: Any]) -> Vec2? {
        guard let x = number(args, "x"), let y = number(args, "y") else { return nil }
        return Vec2(x, y)
    }

    nonisolated private func string(_ args: [String: Any], _ key: String) -> String? {
        if let s = args[key] as? String { return s }
        return nil
    }

    nonisolated private func number(_ args: [String: Any], _ key: String) -> Double? {
        if let d = args[key] as? Double { return d }
        if let i = args[key] as? Int { return Double(i) }
        if let n = args[key] as? NSNumber { return n.doubleValue }
        if let s = args[key] as? String { return Double(s) }
        return nil
    }

    nonisolated private func doubleValue(_ any: Any) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    nonisolated private func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    nonisolated private func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    nonisolated private func sanitizedReason(_ r: String) -> String {
        let allowed = r.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" }
        let s = String(allowed.prefix(16))
        return s.isEmpty ? "ai" : s
    }

    nonisolated private func isoString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        return f.string(from: date)
    }

    nonisolated private func baseName(_ design: Design) -> String {
        let file = DesignCodec.fileName(for: design.name)
        return (file as NSString).deletingPathExtension
    }

    nonisolated private func exportDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftEDA-AI-Export", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func writeExport(name: String, content: String) -> String {
        let url = exportDirectory().appendingPathComponent(name)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            let lines = content.split(separator: "\n")
            return ok(["file": name, "path": url.path, "line_count": lines.count,
                       "preview": lines.prefix(12).joined(separator: "\n")])
        } catch {
            return fail("写入失败：\(error.localizedDescription)")
        }
    }

    nonisolated private func findNetNameInJSON(_ raw: String) -> String {
        if let data = raw.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let net = dict["net"] as? String {
            return net
        }
        return ""
    }

    nonisolated private func ok(_ payload: [String: Any]) -> String { encode(payload) }
    nonisolated private func fail(_ message: String) -> String { encode(["error": message]) }

    nonisolated private func encode(_ object: Any) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return "{\"error\":\"serialization failed\"}"
    }
}