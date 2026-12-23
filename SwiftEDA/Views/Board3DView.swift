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
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        uiView.scene = Self.buildScene(design)
    }

    // MARK: - Scene construction

    private static func v3(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNVector3 {
        SCNVector3(x: Float(x), y: Float(y), z: Float(z))
    }

    private static func v3(_ x: Double, _ y: Double, _ z: Double) -> SCNVector3 {
        SCNVector3(x: Float(x), y: Float(y), z: Float(z))
    }

    private static func material(_ color: UIColor, metal: CGFloat = 0.0) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.metalness.contents = metal
        m.roughness.contents = 0.5
        m.lightingModel = .physicallyBased
        return m
    }

    static func buildScene(_ design: Design) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = UIColor(hex: 0x0C1016)

        let board = design.board
        let w: CGFloat = CGFloat(max(board.width, 1))
        let h: CGFloat = CGFloat(max(board.height, 1))
        let thickness: CGFloat = 1.6
        let topY: CGFloat = thickness / 2
        let boardCenter = v3(w / 2, 0, h / 2)

        // 1. 板材
        let boardGeo = SCNBox(width: w, height: thickness, length: h, chamferRadius: 0.35)
        let boardMat = SCNMaterial()
        boardMat.diffuse.contents = UIColor(hex: 0x14532D)
        boardMat.specular.contents = UIColor(white: 0.25, alpha: 1)
        boardMat.lightingModel = .blinn
        boardGeo.materials = [boardMat]
        let boardNode = SCNNode(geometry: boardGeo)
        boardNode.position = boardCenter
        scene.rootNode.addChildNode(boardNode)

        let gold = material(UIColor(hex: 0xE3B341), metal: 0.8)
        let dark = material(UIColor(hex: 0x1F2937), metal: 0.1)
        let red = material(UIColor(hex: 0xE5484D), metal: 0.4)
        let blue = material(UIColor(hex: 0x3B82F6), metal: 0.4)
        let green = material(UIColor(hex: 0x22C55E), metal: 0.4)
        let holeMat = material(UIColor(hex: 0x05070A), metal: 0.0)

        // 2. 走线
        addTracks(to: scene, design: design, topY: topY, red: red, blue: blue, green: green)
        // 3. 焊盘 / 器件
        addComponents(to: scene, design: design, thickness: thickness, topY: topY, gold: gold, dark: dark, holeMat: holeMat)
        // 4. 过孔
        addVias(to: scene, design: design, thickness: thickness, gold: gold, holeMat: holeMat)
        // 5. 相机与灯光
        addCameraAndLights(to: scene, w: w, h: h, center: boardCenter)
        return scene
    }

    private static func addTracks(to scene: SCNScene, design: Design, topY: CGFloat, red: SCNMaterial, blue: SCNMaterial, green: SCNMaterial) {
        for t in design.tracks where t.layer.isCopper {
            let dx: Double = t.end.x - t.start.x
            let dy: Double = t.end.y - t.start.y
            let len: Double = (dx * dx + dy * dy).squareRoot()
            guard len > 1e-6 else { continue }
            let isBottom: Bool = (t.layer == .bottomCopper)
            let yPos: CGFloat = isBottom ? (-topY - 0.03) : (topY + 0.03)
            let boxW: CGFloat = CGFloat(len)
            let boxL: CGFloat = CGFloat(max(t.width, 0.1))
            let geo = SCNBox(width: boxW, height: 0.06, length: boxL, chamferRadius: 0.02)
            if isBottom {
                geo.materials = [blue]
            } else if t.layer == .topCopper {
                geo.materials = [red]
            } else {
                geo.materials = [green]
            }
            let node = SCNNode(geometry: geo)
            let mx: Double = (t.start.x + t.end.x) / 2
            let mz: Double = (t.start.y + t.end.y) / 2
            node.position = v3(mx, Double(yPos), mz)
            let angle: Float = Float(-atan2(dy, dx))
            node.eulerAngles = SCNVector3(x: 0, y: angle, z: 0)
            scene.rootNode.addChildNode(node)
        }
    }

    private static func addComponents(to scene: SCNScene, design: Design, thickness: CGFloat, topY: CGFloat, gold: SCNMaterial, dark: SCNMaterial, holeMat: SCNMaterial) {
        for c in design.components {
            for p in c.pads {
                if p.isThroughHole {
                    let d: CGFloat = CGFloat(max(p.size.width, p.size.height))
                    let cyl = SCNCylinder(radius: d / 2, height: thickness + 0.9)
                    cyl.materials = [gold]
                    let node = SCNNode(geometry: cyl)
                    node.position = v3(p.position.x, 0.25, p.position.y)
                    scene.rootNode.addChildNode(node)
                    let drillR: CGFloat = CGFloat(max(p.drill, 0.2)) / 2
                    let drill = SCNCylinder(radius: drillR, height: thickness + 0.95)
                    drill.materials = [holeMat]
                    let dn = SCNNode(geometry: drill)
                    dn.position = node.position
                    scene.rootNode.addChildNode(dn)
                } else {
                    let padGeo = SCNBox(width: CGFloat(p.size.width), height: 0.08, length: CGFloat(p.size.height), chamferRadius: CGFloat(p.cornerRadius))
                    padGeo.materials = [gold]
                    let node = SCNNode(geometry: padGeo)
                    node.position = v3(p.position.x, Double(topY) + 0.04, p.position.y)
                    scene.rootNode.addChildNode(node)
                }
            }
            let bodyH: CGFloat = c.isThroughHole ? 4.0 : 1.6
            let bodyW: CGFloat = CGFloat(max(c.body.width, 1))
            let bodyL: CGFloat = CGFloat(max(c.body.height, 1))
            let bodyGeo = SCNBox(width: bodyW, height: bodyH, length: bodyL, chamferRadius: 0.25)
            bodyGeo.materials = [dark]
            let bodyNode = SCNNode(geometry: bodyGeo)
            bodyNode.position = v3(c.position.x, Double(topY + bodyH / 2 + 0.1), c.position.y)
            scene.rootNode.addChildNode(bodyNode)
        }
    }

    private static func addVias(to scene: SCNScene, design: Design, thickness: CGFloat, gold: SCNMaterial, holeMat: SCNMaterial) {
        for v in design.vias {
            let r: CGFloat = CGFloat(v.diameter / 2 + 0.25)
            let cyl = SCNCylinder(radius: r, height: thickness + 0.3)
            cyl.materials = [gold]
            let node = SCNNode(geometry: cyl)
            node.position = v3(v.position.x, 0.0, v.position.y)
            scene.rootNode.addChildNode(node)
            let drillR: CGFloat = CGFloat(v.drill / 2)
            let drill = SCNCylinder(radius: drillR, height: thickness + 0.4)
            drill.materials = [holeMat]
            let dn = SCNNode(geometry: drill)
            dn.position = node.position
            scene.rootNode.addChildNode(dn)
        }
    }

    private static func addCameraAndLights(to scene: SCNScene, w: CGFloat, h: CGFloat, center: SCNVector3) {
        let span: CGFloat = max(w, h)
        let camX: CGFloat = CGFloat(center.x) + span * 0.35
        let camY: CGFloat = span * 0.95
        let camZ: CGFloat = CGFloat(center.z) + span * 1.05
        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 42
        cameraNode.camera?.zNear = 0.05
        cameraNode.camera?.zFar = 2000
        cameraNode.position = v3(camX, camY, camZ)
        cameraNode.look(at: center)
        scene.rootNode.addChildNode(cameraNode)

        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.intensity = 900
        let keyX: CGFloat = w
        let keyY: CGFloat = span * 1.4
        let keyZ: CGFloat = h
        keyLight.position = v3(keyX, keyY, keyZ)
        keyLight.look(at: center)
        scene.rootNode.addChildNode(keyLight)

        let fillLight = SCNNode()
        fillLight.light = SCNLight()
        fillLight.light?.type = .ambient
        fillLight.light?.intensity = 520
        fillLight.light?.color = UIColor(white: 0.85, alpha: 1)
        scene.rootNode.addChildNode(fillLight)
    }
}