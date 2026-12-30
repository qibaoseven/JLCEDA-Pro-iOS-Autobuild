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

    init(model: EditorViewModel, backupStore: BackupStore, settings: AppSettings) {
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
        ),
        AIToolSpec(
            name: "auto_route",
            description: "运行 OpenRouting 引擎（Swift 版多轮拆线重布自动布线器：网格 A* + 过孔换层 + 失败连接拆掉挡路走线后重试；Specctra DSN/SES 与外部 OpenRouting/FreeRouting 兼容）。可选 width 指定线宽、passes 指定最大轮数、max_connections 指定连接数上限；返回 report（connections/routed/failed/tracks_added/vias_added/failed_nets），以及布线后的飞线数与 DRC 违规数。",
            parameters: obj(["width": num("可选。布线线宽 mm，默认规则线宽"), "passes": num("可选。最大布线轮数（含首轮，默认 3）"), "max_connections": num("可选。最多布通的连接数（默认 300）")])
        ),
        AIToolSpec(
            name: "set_layer_count",
            description: "设置铜层数量（多层板）：count=2（双层）/ 4（F.Cu+In1+In2+B.Cu 四层）/ 6（六层）。改回 2 层时若当前活动层是内层会自动切回顶层。",
            parameters: obj(["count": num("铜层数：2、4 或 6")], required: ["count"])
        ),
        AIToolSpec(
            name: "add_teardrops",
            description: "开启或关闭泪滴（走线与焊盘衔接处的加强铜皮，导出 Gerber 时以 G36/G37 区域输出）。enabled=true 开启。",
            parameters: obj(["enabled": bool("是否开启泪滴，默认 true")])
        ),
        AIToolSpec(
            name: "add_copper_pour",
            description: "添加一块矩形铺铜：用对角坐标 (x1,y1)-(x2,y2) 指定范围；net 为网络名（如 GND，不填则用/建 GND），layer 为铜层（默认当前层），clearance 为安全间距（mm），hatch_spacing>0 时为网格铺铜（0 为实心），hatch_width 为填充线宽。返回 pour id 与估算填充线数。",
            parameters: obj([
                "x1": num("矩形左上角 X（mm）"), "y1": num("矩形左上角 Y（mm）"),
                "x2": num("矩形右下角 X（mm）"), "y2": num("矩形右下角 Y（mm）"),
                "layer": str("铜层", enumValues: ["F.Cu", "In1.Cu", "In2.Cu", "In3.Cu", "In4.Cu", "B.Cu"]),
                "net": str("可选。网络名，默认 GND"),
                "clearance": num("可选。安全间距 mm"),
                "hatch_spacing": num("可选。填充线间距 mm，0=实心"),
                "hatch_width": num("可选。填充线宽 mm")
            ], required: ["x1", "y1", "x2", "y2"])
        ),
        AIToolSpec(
            name: "delete_pour",
            description: "删除铺铜：传 id（来自 get_design_state 的 pours），或传 all=true 清空全部铺铜。",
            parameters: obj(["id": str("可选。铺铜 id"), "all": bool("可选。true 清空全部铺铜")])
        ),
        AIToolSpec(
            name: "add_keepout",
            description: "添加矩形禁止区域（禁止走线/过孔/铺铜）：对角坐标 (x1,y1)-(x2,y2)，name 名称，layers 可选限定铜层（不传=所有铜层），no_tracks/no_vias/no_pours 默认都为 true。",
            parameters: obj([
                "x1": num("左上角 X"), "y1": num("左上角 Y"), "x2": num("右下角 X"), "y2": num("右下角 Y"),
                "name": str("可选。名称"),
                "layers": arr("可选。限定铜层（如 [\"F.Cu\"]），不传=所有铜层", items: ["type": "string"]),
                "no_tracks": bool("禁止走线，默认 true"), "no_vias": bool("禁止过孔，默认 true"), "no_pours": bool("禁止铺铜，默认 true")
            ], required: ["x1", "y1", "x2", "y2"])
        ),
        AIToolSpec(
            name: "add_diff_pair",
            description: "登记一对差分对（net_a/net_b 为两条网络名，如 USB_P / USB_N），可选 width（线宽）、gap（对间距）、layer。若同时给出 path 折线顶点 [[x,y],...]（至少 2 点），会立即按差分对规则成对布线（两条平行走线）。",
            parameters: obj([
                "net_a": str("正端网络名"), "net_b": str("负端网络名"),
                "width": num("可选。线宽 mm，默认 0.2"), "gap": num("可选。间距 mm，默认 0.2"),
                "layer": str("可选。布线层，默认当前层"),
                "path": arr("可选。主线折线顶点 [[x,y],...]", items: ["type": "array", "items": ["type": "number"]])
            ], required: ["net_a", "net_b"])
        ),
        AIToolSpec(
            name: "duplicate_components",
            description: "复制一批器件并平移 (dx,dy)（mm），生成新 ID 与新位号；references 传位号数组，如 [\"R1\",\"R2\"]。",
            parameters: obj([
                "references": arr("位号数组", items: ["type": "string"]),
                "dx": num("X 偏移 mm"), "dy": num("Y 偏移 mm")
            ], required: ["references", "dx", "dy"])
        ),
        AIToolSpec(
            name: "array_components",
            description: "把一批器件按 rows×columns 网格做阵列复制（含原器件，复制其余份数）；dx/dy 为相邻副本间距（mm）。",
            parameters: obj([
                "references": arr("位号数组", items: ["type": "string"]),
                "columns": num("列数，默认 1"), "rows": num("行数，默认 1"),
                "dx": num("列间距 mm"), "dy": num("行间距 mm")
            ], required: ["references", "dx", "dy"])
        ),
        AIToolSpec(
            name: "arrange_components",
            description: "批量调整一批器件：action 可选 align_left/align_right/align_top/align_bottom/align_center_x/align_center_y（对齐）、distribute_horizontal/distribute_vertical（等距，需≥3 个）、flip_horizontal/flip_vertical（翻转）。",
            parameters: obj([
                "references": arr("位号数组", items: ["type": "string"]),
                "action": str("动作", enumValues: ["align_left", "align_right", "align_top", "align_bottom", "align_center_x", "align_center_y", "distribute_horizontal", "distribute_vertical", "flip_horizontal", "flip_vertical"])
            ], required: ["references", "action"])
        ),
        AIToolSpec(
            name: "schematic",
            description: "原理图与 ERC：action=generate 由当前 PCB 生成/刷新原理图并存入工程的 schematic；action=erc 运行电气规则检查（未连接引脚/单引脚网络/重复位号/缺值/悬空导线/孤立器件），返回问题列表；action=sync 把原理图的器件与网络同步回 PCB。",
            parameters: obj(["action": str("动作", enumValues: ["generate", "erc", "sync"])], required: ["action"])
        ),
        AIToolSpec(
            name: "export_dsn",
            description: "导出 Specctra DSN 文件（供 OpenRouting / FreeRouting 等外部自动布线器使用），写入导出目录并返回文件名、大小与开头预览。",
            parameters: obj([:])
        ),
        AIToolSpec(
            name: "import_ses",
            description: "导入 Specctra SES 会话文件（OpenRouting / FreeRouting 的布线结果），把其中的走线与过孔写入当前 PCB。传 text（SES 文本内容）或 file（SES 文件绝对路径）。",
            parameters: obj(["text": str("SES 文本内容"), "file": str("SES 文件绝对路径")])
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
            guard let layer = parseCopperLayer(string(args, "layer")) else { return fail("layer 需为 F.Cu / In1.Cu–In4.Cu / B.Cu") }
            guard model.design.rules.activeCopperLayers.contains(layer) else { return fail("当前板是 \(model.design.rules.copperLayerCount) 层，layer \(layer.shortName) 不在活动铜层内（可先 set_layer_count）") }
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

        case "auto_route":
            return autoRoute(args, model: model)

        case "set_layer_count":
            guard let rawCount = number(args, "count") else { return fail("缺少 count（2、4 或 6）") }
            let count = Int(rawCount.rounded())
            guard [2, 4, 6].contains(count) else { return fail("count 只能是 2、4 或 6") }
            model.applyDesignChange("AI: 设置 \(count) 层板") { d in
                d.rules.copperLayerCount = count
            }
            if !model.design.rules.activeCopperLayers.contains(model.activeLayer) {
                model.activeLayer = .topCopper
            }
            return ok(["copper_layer_count": model.design.rules.copperLayerCount,
                       "active_copper_layers": model.design.rules.activeCopperLayers.map { $0.shortName },
                       "active_layer": model.activeLayer.shortName])

        case "add_teardrops":
            return setTeardrops(args, model: model)

        case "add_copper_pour":
            return addCopperPour(args, model: model)

        case "delete_pour":
            let all = (args["all"] as? Bool) ?? false
            let targetID = string(args, "id").flatMap { UUID(uuidString: $0) }
            guard all || targetID != nil else { return fail("需要 id 或 all=true") }
            var removed = 0
            model.applyDesignChange("AI: 删除铺铜") { d in
                let before = d.pours.count
                if all { d.pours.removeAll() }
                else if let targetID { d.pours.removeAll { $0.id == targetID } }
                removed = before - d.pours.count
            }
            return removed > 0 ? ok(["removed": removed, "remaining_pours": model.design.pours.count]) : fail("没有匹配的铺铜")

        case "add_keepout":
            return addKeepout(args, model: model)

        case "add_diff_pair":
            return addDiffPair(args, model: model)

        case "duplicate_components":
            guard let dx = number(args, "dx"), let dy = number(args, "dy") else { return fail("需要 dx、dy") }
            let ids = componentIDs(args, key: "references", in: model.design)
            guard !ids.isEmpty else { return fail("references 里没有匹配的位号，可先调用 get_design_state") }
            var newRefs: [String] = []
            model.applyDesignChange("AI: 复制 \(ids.count) 个器件") { d in
                let newIDs = d.duplicateComponents(ids, offset: Vec2(dx, dy))
                newRefs = newIDs.compactMap { d.component(withID: $0)?.reference }
            }
            return ok(["duplicated": newRefs, "count": newRefs.count])

        case "array_components":
            let ids = componentIDs(args, key: "references", in: model.design)
            guard !ids.isEmpty else { return fail("references 里没有匹配的位号") }
            let cols = max(Int((number(args, "columns") ?? 1).rounded()), 1)
            let rows = max(Int((number(args, "rows") ?? 1).rounded()), 1)
            let dx = number(args, "dx") ?? 0
            let dy = number(args, "dy") ?? 0
            guard dx != 0 || dy != 0 else { return fail("dx 与 dy 不能同时为 0") }
            guard cols * rows <= 200 else { return fail("阵列过大（最多 200 份）") }
            var newRefs: [String] = []
            model.applyDesignChange("AI: 阵列复制 \(cols)×\(rows)") { d in
                let newIDs = d.arrayComponents(ids, columns: cols, rows: rows, dx: dx, dy: dy)
                newRefs = newIDs.compactMap { d.component(withID: $0)?.reference }
            }
            return ok(["columns": cols, "rows": rows, "created": newRefs, "created_count": newRefs.count])

        case "arrange_components":
            return arrangeComponents(args, model: model)

        case "schematic":
            return schematicAction(args, model: model)

        case "export_dsn":
            let text = DSNExporter.export(model.design)
            let name = "\(baseName(model.design)).dsn"
            let url = exportDirectory().appendingPathComponent(name)
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                return fail("写入 DSN 失败：\(error.localizedDescription)")
            }
            let lines = text.split(separator: "\n")
            return ok(["file": name, "path": url.path, "size_bytes": text.utf8.count, "line_count": lines.count,
                       "preview": lines.prefix(10).joined(separator: "\n"),
                       "note": "可把该 .dsn 交给 OpenRouting / FreeRouting 布线，再用 import_ses 导入结果"])

        case "import_ses":
            var sesText = string(args, "text")
            if sesText == nil, let path = string(args, "file") {
                sesText = try? String(contentsOfFile: path, encoding: .utf8)
            }
            guard let ses = sesText, !ses.isEmpty else { return fail("需要 text（SES 内容）或 file（SES 文件路径）") }
            var result = SESImporter.Result()
            model.applyDesignChange("AI: 导入 SES 布线") { d in
                result = SESImporter.importSession(ses, into: &d)
            }
            return ok(["tracks_added": result.tracksAdded, "vias_added": result.viasAdded, "nets_touched": result.netsTouched,
                       "warnings": result.warnings,
                       "unrouted_airwires_after": model.design.airwires().count,
                       "drc_violation_count": DRCEngine.check(model.design).count])

        case "flip_component":
            guard let ref = string(args, "reference") else { return fail("缺少 reference") }
            var side = false
            var flipped = false
            model.applyDesignChange("AI: 翻面 \(ref)") { d in
                guard let idx = d.components.firstIndex(where: { $0.reference.caseInsensitiveCompare(ref) == .orderedSame }) else { return }
                var c = d.components[idx]
                let cx = c.position.x
                for i in c.pads.indices {
                    c.pads[i].position.x = 2 * cx - c.pads[i].position.x
                    c.pads[i].isBottomSide.toggle()
                }
                d.components[idx] = c
                side = c.pads.contains { $0.isBottomSide }
                flipped = true
            }
            guard flipped else { return fail("找不到位号为 \(ref) 的器件") }
            return ok(["flipped": ref, "side": side ? "bottom" : "top"])

        case "dfm_check":
            let v = DFMEngine.check(model.design)
            model.dfmViolations = v
            return ok(["count": v.count, "violations": v.map { ["kind": $0.kind.rawValue, "message": $0.message, "x": round2($0.location.x), "y": round2($0.location.y)] }])

        case "get_stackup":
            let st = model.design.rules.effectiveStackup
            let top = st.topDielectric
            let inner = st.innerDielectric
            let layers: [[String: Any]] = st.layers.map { l in
                ["name": l.name, "layer": l.layer?.shortName ?? "", "copper_mm": round3(l.copperThickness), "dielectric_below_mm": round3(l.dielectricBelow), "er": l.er]
            }
            var out: [String: Any] = [
                "layers": layers,
                "total_thickness_mm": round3(st.totalThickness),
                "outer_50ohm_width_mm": round3(ImpedanceEngine.width(forTarget: 50, height: top.height, er: top.er)),
                "outer_50ohm_check_ohm": round2(ImpedanceEngine.microstrip(width: ImpedanceEngine.width(forTarget: 50, height: top.height, er: top.er), height: top.height, er: top.er))
            ]
            if st.layers.count >= 4 {
                out["inner_50ohm_width_mm"] = round3(ImpedanceEngine.width(forTarget: 50, height: inner.height, er: inner.er, isStripline: true))
            }
            let classInfo: [[String: Any]] = model.design.rules.netClasses.map { nc in
                var item: [String: Any] = ["name": nc.name, "patterns": nc.patterns, "track_width": nc.trackWidth ?? 0, "clearance": nc.clearance ?? 0]
                if let w = nc.trackWidth, let l = st.layers.first {
                    item["z_ohm_outer"] = round2(ImpedanceEngine.microstrip(width: w, height: l.dielectricBelow, er: l.er))
                }
                return item
            }
            out["net_classes"] = classInfo
            return ok(out)

        case "calc_impedance":
            guard let h = number(args, "height"), h > 0 else { return fail("需要 height > 0") }
            let er = number(args, "er") ?? 4.3
            let stripline = (args["stripline"] as? Bool) ?? false
            var out: [String: Any] = ["height": h, "er": er, "stripline": stripline]
            if let target = number(args, "target_ohm"), target > 0 {
                let w = ImpedanceEngine.width(forTarget: target, height: h, er: er, isStripline: stripline)
                out["target_ohm"] = target
                out["width_mm"] = round3(w)
                out["check_ohm"] = round2(stripline ? ImpedanceEngine.stripline(width: w, height: h, er: er) : ImpedanceEngine.microstrip(width: w, height: h, er: er))
            }
            if let w = number(args, "width"), w > 0 {
                out["width_mm"] = round3(w)
                out["z_ohm"] = round2(stripline ? ImpedanceEngine.stripline(width: w, height: h, er: er) : ImpedanceEngine.microstrip(width: w, height: h, er: er))
            }
            return out.keys.contains("z_ohm") || out.keys.contains("width_mm") ? ok(out) : fail("需要 target_ohm 或 width 之一")

        case "set_net_class":
            if (string(args, "action") ?? "").lowercased() == "presets" {
                let added = model.applyDesignChange("AI: 载入网络类预设") { d in
                    let presets = NetClass.presets()
                    var merged = d.rules.netClasses
                    for p in presets where !merged.contains(where: { $0.name == p.name }) { merged.append(p) }
                    d.rules.netClasses = merged
                }
                guard added else { return fail("载入预设失败") }
                return ok(["presets": model.design.rules.netClasses.map { ["name": $0.name, "patterns": $0.patterns, "track_width": $0.trackWidth ?? 0, "clearance": $0.clearance ?? 0] as [String: Any] }])
            }
            guard let name = string(args, "name"), !name.isEmpty else { return fail("需要 name 或 action=presets") }
            let removing = (args["remove"] as? Bool) ?? false
            var resultNote = ""
            let changed = model.applyDesignChange("AI: 网络类 \(name)") { d in
                if removing {
                    d.rules.netClasses.removeAll { $0.name == name }
                    resultNote = "removed"
                    return
                }
                let pats = (args["patterns"] as? [String]) ?? []
                let w = number(args, "track_width")
                let cl = number(args, "clearance")
                if let idx = d.rules.netClasses.firstIndex(where: { $0.name == name }) {
                    if !pats.isEmpty { d.rules.netClasses[idx].patterns = pats }
                    if let w { d.rules.netClasses[idx].trackWidth = w }
                    if let cl { d.rules.netClasses[idx].clearance = cl }
                    resultNote = "updated"
                } else {
                    guard !pats.isEmpty else { resultNote = "missing_patterns"; return }
                    d.rules.netClasses.append(NetClass(name: name, patterns: pats, trackWidth: w, clearance: cl))
                    resultNote = "created"
                }
            }
            if resultNote == "missing_patterns" { return fail("新建网络类需要 patterns（通配符列表）") }
            guard changed else { return fail("网络类未变化") }
            return ok(["status": resultNote, "name": name, "net_classes": model.design.rules.netClasses.map { $0.name }])

        case "tune_length_match":
            guard !model.design.diffPairs.isEmpty else { return fail("还没有登记差分对：先用 add_diff_pair 登记") }
            let tol = number(args, "tolerance") ?? 0.1
            let before = LengthMatchEngine.skewReport(design: model.design)
            var added = 0
            let changed = model.applyDesignChange("AI: 蛇形等长") { d in
                added = LengthMatchEngine.tuneAll(design: &d, tolerance: tol)
            }
            guard changed else { return fail("等长调整未生效") }
            let after = LengthMatchEngine.skewReport(design: model.design)
            let pairs: [[String: Any]] = before.enumerated().map { (i, b) in
                let a = i < after.count ? after[i] : b
                return ["name": b.name, "length_a_before": round2(b.lengthA), "length_b_before": round2(b.lengthB), "skew_before": round2(b.skew),
                        "length_a_after": round2(a.lengthA), "length_b_after": round2(a.lengthB), "skew_after": round2(a.skew)]
            }
            return ok(["meanders_added": added, "pairs": pairs])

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

    // MARK: - 0.3 Operations

    private func autoRoute(_ args: [String: Any], model: EditorViewModel) -> String {
        let width = number(args, "width")
        let maxConnections = Int(number(args, "max_connections") ?? 400)
        var report = AutorouteReport()
        let changed = model.applyDesignChange("AI: OpenRouting 自动布线") { d in
            var work = d
            let passes = max(1, Int(self.number(args, "passes") ?? 3))
            report = OpenRoutingEngine.route(&work, options: OpenRoutingEngine.Options(maxPasses: passes, maxConnections: maxConnections, width: width))
            d.tracks = work.tracks
            d.vias = work.vias
            d.nets = work.nets
        }
        let airwires = model.design.airwires().count
        return ok(["applied": changed, "connections": report.connections, "routed": report.routed, "failed": report.failed,
                   "tracks_added": report.tracksAdded, "vias_added": report.viasAdded, "failed_nets": report.failedNets,
                   "elapsed_s": round2(report.elapsed), "summary": report.summary,
                   "unrouted_airwires_after": airwires, "drc_violation_count": DRCEngine.check(model.design).count])
    }

    private func setTeardrops(_ args: [String: Any], model: EditorViewModel) -> String {
        let enabled = (args["enabled"] as? Bool) ?? true
        model.applyDesignChange(enabled ? "AI: 开启泪滴" : "AI: 关闭泪滴") { d in
            d.rules.teardropsEnabled = enabled
        }
        let count = enabled ? TeardropEngine.generate(model.design).count : 0
        return ok(["teardrops_enabled": enabled, "teardrop_count": count])
    }

    private func addCopperPour(_ args: [String: Any], model: EditorViewModel) -> String {
        guard let x1 = number(args, "x1"), let y1 = number(args, "y1"),
              let x2 = number(args, "x2"), let y2 = number(args, "y2") else {
            return fail("需要 x1、y1、x2、y2")
        }
        guard abs(x2 - x1) > 0.5, abs(y2 - y1) > 0.5 else { return fail("铺铜矩形太小（至少 0.5mm）") }
        let layer = parseCopperLayer(string(args, "layer")) ?? model.activeLayer
        guard layer.isCopper else { return fail("铺铜只能在铜层上（F.Cu/In1.Cu–In4.Cu/B.Cu）") }
        let outline = rectOutline(x1: x1, y1: y1, x2: x2, y2: y2)
        var info = ""
        model.applyDesignChange("AI: 添加铺铜") { d in
            let created = resolveNetID(string(args, "net") ?? "GND", in: &d)
            let netID = created ?? d.nets.first?.id
            let clearance = max(number(args, "clearance") ?? (d.rules.clearance + 0.1), 0.05)
            let spacing = max(number(args, "hatch_spacing") ?? 0, 0)
            let lineW = max(number(args, "hatch_width") ?? max(d.rules.trackWidth, 0.25), 0.1)
            let pour = CopperPour(netID: netID, layer: layer, outline: outline, clearance: clearance,
                                  hatchSpacing: spacing, hatchWidth: lineW, priority: d.pours.count)
            d.pours.append(pour)
            let strokes = CopperPourEngine.fillStrokes(design: d, pour: pour).count
            info = "\(pour.id.uuidString)|\(d.netName(for: netID))|\(strokes)"
        }
        let parts = info.split(separator: "|").map(String.init)
        return ok(["pour_id": parts.first ?? "", "net": parts.count > 1 ? parts[1] : "", "layer": layer.shortName,
                   "stroke_count": parts.count > 2 ? (Int(parts[2]) ?? 0) : 0,
                   "total_pours": model.design.pours.count])
    }

    private func addKeepout(_ args: [String: Any], model: EditorViewModel) -> String {
        guard let x1 = number(args, "x1"), let y1 = number(args, "y1"),
              let x2 = number(args, "x2"), let y2 = number(args, "y2") else {
            return fail("需要 x1、y1、x2、y2")
        }
        guard abs(x2 - x1) > 0.2, abs(y2 - y1) > 0.2 else { return fail("禁止区域矩形太小") }
        let layers = (args["layers"] as? [Any])?.compactMap { $0 as? String }.compactMap { parseCopperLayer($0) } ?? []
        let zone = KeepoutZone(
            name: string(args, "name") ?? "禁止区域",
            outline: rectOutline(x1: x1, y1: y1, x2: x2, y2: y2),
            layers: layers,
            noTracks: (args["no_tracks"] as? Bool) ?? true,
            noVias: (args["no_vias"] as? Bool) ?? true,
            noPours: (args["no_pours"] as? Bool) ?? true
        )
        model.applyDesignChange("AI: 添加禁止区域") { d in
            d.keepouts.append(zone)
        }
        return ok(["keepout_id": zone.id.uuidString, "name": zone.name,
                   "layers": layers.map { $0.shortName }, "total_keepouts": model.design.keepouts.count])
    }

    private func addDiffPair(_ args: [String: Any], model: EditorViewModel) -> String {
        guard let na = string(args, "net_a"), let nb = string(args, "net_b"), !na.isEmpty, !nb.isEmpty else {
            return fail("需要 net_a 与 net_b（两条网络名）")
        }
        guard na.caseInsensitiveCompare(nb) != .orderedSame else { return fail("net_a 与 net_b 不能是同一个网络") }
        let width = max(number(args, "width") ?? 0.2, 0.05)
        let gap = max(number(args, "gap") ?? 0.2, 0.05)
        let layer = parseCopperLayer(string(args, "layer")) ?? model.activeLayer
        let path = parsePoints(args["path"])
        var addedTracks = 0
        model.applyDesignChange("AI: 添加差分对 \(na)/\(nb)") { d in
            guard let idA = resolveNetID(na, in: &d), let idB = resolveNetID(nb, in: &d) else { return }
            if path.count >= 2 && layer.isCopper {
                let pair = DifferentialPairEngine.routePair(path: path, width: width, gap: gap)
                addedTracks += d.addTrackPath(pair.netA, layer: layer, width: width, netID: idA).count
                addedTracks += d.addTrackPath(pair.netB, layer: layer, width: width, netID: idB).count
            }
            let exists = d.diffPairs.contains { ($0.netA == idA && $0.netB == idB) || ($0.netA == idB && $0.netB == idA) }
            if !exists {
                d.diffPairs.append(DifferentialPair(name: "\(na)/\(nb)", netA: idA, netB: idB, width: width, gap: gap, layer: layer))
            }
        }
        return ok(["diff_pair": "\(na)/\(nb)", "width": width, "gap": gap, "layer": layer.shortName,
                   "tracks_added": addedTracks, "total_diff_pairs": model.design.diffPairs.count])
    }

    private func arrangeComponents(_ args: [String: Any], model: EditorViewModel) -> String {
        let ids = componentIDs(args, key: "references", in: model.design)
        guard !ids.isEmpty else { return fail("references 里没有匹配的位号") }
        guard let action = string(args, "action") else { return fail("缺少 action") }
        let validActions: [String] = ["align_left", "align_right", "align_top", "align_bottom", "align_center_x", "align_center_y",
                                      "distribute_horizontal", "distribute_vertical", "flip_horizontal", "flip_vertical"]
        guard validActions.contains(action) else { return fail("action 无效，可用：\(validActions.joined(separator: "、"))") }
        if action.hasPrefix("align_") && ids.count < 2 { return fail("对齐至少需要 2 个器件") }
        if action.hasPrefix("distribute_") && ids.count < 3 { return fail("等距分布至少需要 3 个器件") }
        model.applyDesignChange("AI: \(action)") { d in
            switch action {
            case "align_left": d.alignComponents(ids, mode: .left)
            case "align_right": d.alignComponents(ids, mode: .right)
            case "align_top": d.alignComponents(ids, mode: .top)
            case "align_bottom": d.alignComponents(ids, mode: .bottom)
            case "align_center_x": d.alignComponents(ids, mode: .centerX)
            case "align_center_y": d.alignComponents(ids, mode: .centerY)
            case "distribute_horizontal": d.distributeComponents(ids, axis: .horizontal)
            case "distribute_vertical": d.distributeComponents(ids, axis: .vertical)
            case "flip_horizontal": d.flipComponents(ids, horizontal: true)
            case "flip_vertical": d.flipComponents(ids, horizontal: false)
            default: break
            }
        }
        let final: [[String: Any]] = model.design.components.filter { ids.contains($0.id) }.map {
            ["reference": $0.reference, "x": round2($0.position.x), "y": round2($0.position.y)]
        }
        return ok(["action": action, "components": final])
    }

    private func schematicAction(_ args: [String: Any], model: EditorViewModel) -> String {
        let action = string(args, "action") ?? "generate"
        switch action {
        case "generate":
            var symbolCount = 0
            model.applyDesignChange("AI: 由 PCB 生成原理图") { d in
                let s = SchematicEngine.generated(from: d)
                d.schematic = s
                symbolCount = s.symbols.count
            }
            let s = model.design.schematic
            return ok(["generated": true, "symbols": s?.symbols.count ?? symbolCount,
                       "wires": s?.wires.count ?? 0, "labels": s?.labels.count ?? 0])
        case "erc":
            var generatedNow = false
            var schematic = model.design.schematic
            if schematic == nil {
                let s = SchematicEngine.generated(from: model.design)
                model.applyDesignChange("AI: 由 PCB 生成原理图") { d in d.schematic = s }
                schematic = s
                generatedNow = true
            }
            guard let target = schematic else { return fail("无法生成原理图") }
            let issues = SchematicEngine.runERC(target)
            let list: [[String: Any]] = issues.map {
                ["kind": $0.kind.rawValue, "severity": $0.severity.title, "message": $0.message,
                 "x": round2($0.location.x), "y": round2($0.location.y)]
            }
            return ok(["issue_count": issues.count, "error_count": issues.filter { $0.severity == .error }.count,
                       "warning_count": issues.filter { $0.severity == .warning }.count,
                       "auto_generated_schematic": generatedNow, "issues": list])
        case "sync":
            guard let s = model.design.schematic else { return fail("当前还没有原理图，请先调用 schematic(action=generate)") }
            var payload: [String: Any] = [:]
            model.applyDesignChange("AI: 同步原理图到 PCB") { d in
                let r = SchematicEngine.sync(schematic: s, into: &d)
                payload = ["added_components": r.addedComponents, "updated_pads": r.updatedPads,
                           "created_nets": r.createdNets, "missing_footprints": r.missingFootprints,
                           "design_only_components": r.designOnlyComponents, "value_changes": r.valueChanges]
            }
            return ok(payload)
        default:
            return fail("action 只能是 generate、erc 或 sync")
        }
    }

    // MARK: - JSON builders

    private func designState(model: EditorViewModel) -> [String: Any] {
        let d = model.design
        let stats = d.stats
        let drcCount = DRCEngine.check(d).count
        let airwires = d.airwires()
        let schematicInfo: Any
        if let s = d.schematic {
            schematicInfo = ["symbols": s.symbols.count, "wires": s.wires.count, "labels": s.labels.count]
        } else {
            schematicInfo = NSNull()
        }
        return [
            "name": d.name,
            "board": ["width": d.board.width, "height": d.board.height, "corner_radius": d.board.cornerRadius,
                      "custom_outline": d.board.isCustomOutline,
                      "units": "mm", "coordinate_system": "原点在板左上角，x 向右，y 向下"],
            "rules": ["grid": d.rules.grid, "track_width": d.rules.trackWidth, "clearance": d.rules.clearance,
                      "edge_clearance": d.rules.edgeClearance, "via_diameter": d.rules.viaDiameter,
                      "via_drill": d.rules.viaDrill, "min_track_width": d.rules.minTrackWidth, "min_drill": d.rules.minDrill,
                      "copper_layer_count": d.rules.copperLayerCount, "teardrops_enabled": d.rules.teardropsEnabled,
                      "push_shove_enabled": d.rules.pushShoveEnabled],
            "pours": d.pours.map { p -> [String: Any] in
                ["id": p.id.uuidString, "net": d.netName(for: p.netID), "layer": p.layer.shortName,
                 "solid": p.isSolid, "hatch_spacing": p.hatchSpacing, "clearance": p.clearance, "area_mm2": round2(p.area)]
            },
            "keepouts": d.keepouts.map { k -> [String: Any] in
                ["id": k.id.uuidString, "name": k.name, "layers": k.layers.map { $0.shortName },
                 "no_tracks": k.noTracks, "no_vias": k.noVias, "no_pours": k.noPours, "area_mm2": round2(k.area)]
            },
            "diff_pairs": d.diffPairs.map { dp -> [String: Any] in
                ["id": dp.id.uuidString, "name": dp.name, "net_a": d.netName(for: dp.netA), "net_b": d.netName(for: dp.netB),
                 "width": dp.width, "gap": dp.gap, "layer": dp.layer.shortName]
            },
            "schematic": schematicInfo,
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

    nonisolated private func parsePoints(_ raw: Any?) -> [Vec2] {
        guard let list = raw as? [Any] else { return [] }
        var pts: [Vec2] = []
        for item in list {
            if let pair = item as? [Any], pair.count >= 2, let x = doubleValue(pair[0]), let y = doubleValue(pair[1]) {
                pts.append(Vec2(x, y))
            } else if let dict = item as? [String: Any], let x = number(dict, "x"), let y = number(dict, "y") {
                pts.append(Vec2(x, y))
            }
        }
        return pts
    }

    nonisolated private func rectOutline(x1: Double, y1: Double, x2: Double, y2: Double) -> [Vec2] {
        let minX = min(x1, x2), maxX = max(x1, x2), minY = min(y1, y2), maxY = max(y1, y2)
        return [Vec2(minX, minY), Vec2(maxX, minY), Vec2(maxX, maxY), Vec2(minX, maxY)]
    }

    nonisolated private func componentIDs(_ args: [String: Any], key: String, in design: Design) -> [UUID] {
        guard let refs = args[key] as? [Any] else { return [] }
        var ids: [UUID] = []
        for item in refs {
            guard let ref = item as? String else { continue }
            if let c = design.components.first(where: { $0.reference.caseInsensitiveCompare(ref) == .orderedSame }) {
                ids.append(c.id)
            }
        }
        return ids
    }

    nonisolated private func parseCopperLayer(_ raw: String?) -> LayerID? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "f.cu", "top", "topcopper", "top_copper", "f_cu", "顶层", "顶层铜箔": return .topCopper
        case "b.cu", "bottom", "bottomcopper", "bottom_copper", "b_cu", "底层", "底层铜箔": return .bottomCopper
        case "in1.cu", "in1_cu", "in1", "内层1", "内层1铜箔", "inner1": return .inner1
        case "in2.cu", "in2_cu", "in2", "内层2", "内层2铜箔", "inner2": return .inner2
        case "in3.cu", "in3_cu", "in3", "内层3", "内层3铜箔", "inner3": return .inner3
        case "in4.cu", "in4_cu", "in4", "内层4", "内层4铜箔", "inner4": return .inner4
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