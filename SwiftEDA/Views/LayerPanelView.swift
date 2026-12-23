import SwiftUI
import SwiftEDACore

/// 左侧图层面板：眼睛切换可见性，点按铜层设为当前布线层。
struct LayerPanelView: View {
    @ObservedObject var model: EditorViewModel

    private var displayOrder: [LayerID] {
        var order: [LayerID] = model.design.rules.activeCopperLayers
        order.append(contentsOf: [.topSilk, .boardOutline, .bottomSilk])
        return order
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("图层")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Color.edTextTertiary)
                Spacer()
                Text("当前 \(model.activeLayer.shortName)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.edAccent)
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)

            ForEach(displayOrder, id: \.self) { layer in
                layerRow(layer)
            }

            Text("点按铜层设为布线层；眼睛按钮控制显隐")
                .font(.system(size: 10))
                .foregroundStyle(Color.edTextTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
                .padding(.top, 2)
                .padding(.bottom, 2)
        }
        .padding(10)
        .frame(width: 186)
        .glassPanel(cornerRadius: 20)
    }

    private func layerRow(_ layer: LayerID) -> some View {
        let visible = model.layerVisibility[layer] ?? true
        let isActiveCopper = layer.isCopper && model.activeLayer == layer

        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(layer.tint)
                .frame(width: 4, height: 24)
                .opacity(visible ? 1 : 0.3)

            VStack(alignment: .leading, spacing: 1) {
                Text(layer.displayName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(visible ? Color.edTextPrimary : Color.edTextTertiary)
                    .lineLimit(1)
                Text(layer.shortName)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.edTextTertiary)
            }

            Spacer(minLength: 2)

            if isActiveCopper {
                Circle()
                    .fill(Color.edAccent)
                    .frame(width: 6, height: 6)
            }

            Button {
                model.toggleLayer(layer)
            } label: {
                Image(systemName: visible ? "eye.fill" : "eye.slash")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(visible ? Color.edTextSecondary : Color.edTextTertiary.opacity(0.6))
                    .frame(width: 28, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isActiveCopper ? Color.edAccent.opacity(0.12) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onTapGesture {
            if layer.isCopper {
                model.activeLayer = layer
                model.showToast("当前布线层：\(layer.displayName)")
            }
        }
    }
}