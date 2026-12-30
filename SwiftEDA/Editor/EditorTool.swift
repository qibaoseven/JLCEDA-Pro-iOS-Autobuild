import Foundation
import SwiftEDACore

/// 编辑器工具。
enum EditorTool: String, CaseIterable, Identifiable {
    case select
    case boxSelect
    case route
    case diffPair
    case via
    case place
    case measure
    case pour
    case keepout
    case annotate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "选择"
        case .boxSelect: return "框选"
        case .route: return "走线"
        case .diffPair: return "差分对"
        case .via: return "过孔"
        case .place: return "放置"
        case .measure: return "测量"
        case .pour: return "铺铜"
        case .keepout: return "禁布区"
        case .annotate: return "批注"
        }
    }

    /// SF Symbols 名称。
    var icon: String {
        switch self {
        case .select: return "cursorarrow"
        case .boxSelect: return "rectangle.dashed"
        case .route: return "scribble"
        case .diffPair: return "arrow.left.arrow.right"
        case .via: return "circle.circle"
        case .place: return "square.grid.2x2"
        case .measure: return "ruler"
        case .pour: return "square.dashed.inset.filled"
        case .keepout: return "nosign"
        case .annotate: return "pencil.tip"
        }
    }

    /// 底栏提示文案。
    var hint: String {
        switch self {
        case .select: return "点按选中，拖动器件移动，空白处拖动平移画布"
        case .boxSelect: return "拖出选框多选器件；点按器件加选/取消；右侧可复制、阵列、对齐、分布"
        case .route: return "从焊盘或空白处按住拖动走线，松手完成"
        case .diffPair: return "从焊盘按住拖动：沿中心线自动生成等距双线差分对（需先在右侧选择网络）"
        case .via: return "点按画布放置过孔（贯通顶层与底层）"
        case .place: return "点按画布放置器件，可连续放置"
        case .measure: return "按住拖动测量两点距离"
        case .pour: return "拖出矩形区域自动铺铜（右侧可选网格/实心与填充间距）"
        case .keepout: return "拖出矩形区域放置禁止区域（禁走线 / 禁过孔 / 禁铺铜）"
        case .annotate: return "Apple Pencil 自由书写，双指缩放平移"
        }
    }
}

/// 画布选中对象。
enum Selection: Equatable {
    case component(UUID)
    case pad(componentID: UUID, padID: UUID)
    case track(UUID)
    case via(UUID)
}

/// 正在拖拽中的走线预览。
struct DraftRoute: Equatable {
    var start: Vec2
    var end: Vec2
    var layer: LayerID
    var width: Double
    var netID: UUID?
    var path: [Vec2]

    var length: Double { RouteEngine.length(of: path) }
}

/// 两点测量。
struct Measurement: Equatable {
    var start: Vec2
    var end: Vec2

    var distance: Double { start.distance(to: end) }
    var dx: Double { abs(end.x - start.x) }
    var dy: Double { abs(end.y - start.y) }
    var mil: Double { distance / 0.0254 }
}

/// 轻提示。
struct Toast: Equatable, Identifiable {
    let id = UUID()
    let text: String
    var isError: Bool = false
}

// MARK: - Inspector models

struct InfoRow: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let value: String
}

enum InspectorAction: String, Identifiable {
    case rotate
    case flipSide
    case delete
    case deselect

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rotate: return "顺时针旋转 90°"
        case .flipSide: return "翻转到另一面（顶层 ↔ 底层）"
        case .delete: return "删除"
        case .deselect: return "取消选中"
        }
    }

    var icon: String {
        switch self {
        case .rotate: return "rotate.right"
        case .flipSide: return "arrow.triangle.2.circlepath"
        case .delete: return "trash"
        case .deselect: return "xmark"
        }
    }
}

struct InspectorContent: Equatable {
    let kind: String
    let title: String
    let accentHex: UInt32
    let rows: [InfoRow]
    let actions: [InspectorAction]
}