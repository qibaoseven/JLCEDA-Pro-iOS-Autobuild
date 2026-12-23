import SwiftUI
import SceneKit
import UIKit
import SwiftEDACore

/// 3D 预览面板：SceneKit 展示板子、焊盘、过孔、器件本体与走线，可单指旋转 / 双指缩放平移。
struct Board3DSheet: View {
    let design: Design
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomLeading) {
                Board3DSceneView(design: design)
                    .ignoresSafeArea()
                Text("单指拖动旋转 · 双指缩放/平移 · 简化 3D 模型（板厚 1.6 mm，器件按本体高度示意）")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.edTextSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
                    .padding(14)
            }
            .background(Color.edBackground.ignoresSafeArea())
            .navigationTitle("3D 预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.edAccent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct Board3DSceneView: UIViewRepresentable {
    let design: Design

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(hex: 0x0C1016)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.scene = Self.buildScene(design)
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        uiView.scene = Self.buildScene(design)
    }

    static func buildScene(_ design: Design) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = UIColor(hex: 0x0C1016)

        let board = design.board
        let w = max(board.width, 1)
        let h = max(board.height, 1)
        let thickness = 1.6
        let center = SCNVector3(w / 2, 0, h / 2)

        // 板材
        let boardGeo = SCNBox(width: CGFloat(w), height: CGFloat(thickness), length: CGFloat(h), chamferRadius: 0.35)
        let boardMat = SCNMaterial()
        boardMat.diffuse.contents = UIColor(hex: 0x14532D)
        boardMat.specular.contents = UIColor(white: 0.25, alpha: 1)
        boardMat.lightingModel = .blinn
        boardGeo.materials = [boardMat]
        let boardNode = SCNNode(geometry: boardGeo)
        boardNode.position = SCNVector3(w / 2, 0, h / 2)
        scene.rootNode.addChildNode(boardNode)

        func material(_ color: UIColor, metal: CGFloat = 0.0) -> SCNMaterial {
            let m = SCNMaterial()
            m.diffuse.contents = color
            m.metalness.contents = metal
            m.roughness.contents = 0.5
            m.lightingModel = .physicallyBased
            return m
        }
        let gold = material(UIColor(hex: 0xE3B341), metal: 0.8)
        let dark = material(UIColor(hex: 0x1F2937), metal: 0.1)
        let red = material(UIColor(hex: 0xE5484D), metal: 0.4)
        let blue = material(UIColor(hex: 0x3B82F6), metal: 0.4)
        let hole = material(UIColor(hex: 0x05070A), metal: 0.0)
        let topY = thickness / 2

        // 走线（细长盒体，略微浮在板面上）
        for t in design.tracks where t.layer.isCopper {
            let dx = t.end.x - t.start.x
            let dy = t.end.y - t.start.y
            let len = (dx * dx + dy * dy).squareRoot()
            guard len > 1e-6 else { continue }
            let isBottom = t.layer == .bottomCopper
            let y = CGFloat(isBottom ? -topY - 0.03 : topY + 0.03)
            let geo = SCNBox(width: CGFloat(len), height: 0.06, length: CGFloat(max(t.width, 0.1)), chamferRadius: 0.02)
            geo.materials = [isBottom ? blue : (t.layer == .topCopper ? red : material(UIColor(hex: 0x22C55E)))]
            let node = SCNNode(geometry: geo)
            node.position = SCNVector3((t.start.x + t.end.x) / 2, y, (t.start.y + t.end.y) / 2)
            node.eulerAngles = SCNVector3(0, CGFloat(-atan2(dy, dx)), 0)
            scene.rootNode.addChildNode(node)
        }

        // 焊盘 / 过孔 / 器件
        for c in design.components {
            for p in c.pads {
                if p.isThroughHole {
                    let d = CGFloat(max(p.size.width, p.size.height))
                    let cyl = SCNCylinder(radius: d / 2, height: CGFloat(thickness + 0.9))
                    cyl.materials = [gold]
                    let node = SCNNode(geometry: cyl)
                    node.position = SCNVector3(p.position.x, 0.25, p.position.y)
                    scene.rootNode.addChildNode(node)
                    let drill = SCNCylinder(radius: CGFloat(max(p.drill, 0.2)) / 2, height: CGFloat(thickness + 0.95))
                    drill.materials = [hole]
                    let dn = SCNNode(geometry: drill)
                    dn.position = node.position
                    scene.rootNode.addChildNode(dn)
                } else {
                    let padGeo = SCNBox(width: CGFloat(p.size.width), height: 0.08, length: CGFloat(p.size.height), chamferRadius: CGFloat(p.cornerRadius))
                    padGeo.materials = [gold]
                    let node = SCNNode(geometry: padGeo)
                    node.position = SCNVector3(p.position.x, topY + 0.04, p.position.y)
                    scene.rootNode.addChildNode(node)
                }
            }
            // 器件本体
            let bodyH: CGFloat = c.isThroughHole ? 4.0 : 1.6
            let bodyGeo = SCNBox(width: CGFloat(max(c.body.width, 1)), height: bodyH, length: CGFloat(max(c.body.height, 1)), chamferRadius: 0.25)
            bodyGeo.materials = [dark]
            let bodyNode = SCNNode(geometry: bodyGeo)
            bodyNode.position = SCNVector3(c.position.x, topY + bodyH / 2 + 0.1, c.position.y)
            scene.rootNode.addChildNode(bodyNode)
        }
        for v in design.vias {
            let r = CGFloat(v.diameter / 2 + 0.25)
            let cyl = SCNCylinder(radius: r, height: CGFloat(thickness + 0.3))
            cyl.materials = [gold]
            let node = SCNNode(geometry: cyl)
            node.position = SCNVector3(v.position.x, 0, v.position.y)
            scene.rootNode.addChildNode(node)
            let drill = SCNCylinder(radius: CGFloat(v.drill / 2), height: CGFloat(thickness + 0.4))
            drill.materials = [hole]
            let dn = SCNNode(geometry: drill)
            dn.position = node.position
            scene.rootNode.addChildNode(dn)
        }

        // 相机 + 灯光
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 42
        cameraNode.camera?.zNear = 0.05
        cameraNode.camera?.zFar = 2000
        let span = max(w, h)
        cameraNode.position = SCNVector3(center.x + span * 0.35, span * 0.95, center.z + span * 1.05)
        cameraNode.look(at: center)
        scene.rootNode.addChildNode(cameraNode)

        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.intensity = 900
        keyLight.position = SCNVector3(w, max(w, h) * 1.4, h)
        keyLight.look(at: center)
        scene.rootNode.addChildNode(keyLight)

        let fillLight = SCNNode()
        fillLight.light = SCNLight()
        fillLight.light?.type = .ambient
        fillLight.light?.intensity = 520
        fillLight.light?.color = UIColor(white: 0.85, alpha: 1)
        scene.rootNode.addChildNode(fillLight)

        return scene
    }
}