import Foundation

// MARK: - STEP 导出（0.5，盒体近似 B-rep）

/// 3D 向量（OBJ / 3D 预览用）。
public struct Vec3: Equatable, Sendable {
    public var x: Double, y: Double, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
}

/// OBJ 网格解析（0.5）：用于 3D 预览加载真实封装模型（Documents/Models/<footprint>.obj）。
public struct OBJMesh: Equatable, Sendable {
    public var vertices: [Vec3]
    public var triangles: [(Int, Int, Int)]
    public var boundingBox: (min: Vec3, max: Vec3)

    public init(vertices: [Vec3], triangles: [(Int, Int, Int)]) {
        self.vertices = vertices
        self.triangles = triangles
        if vertices.isEmpty {
            boundingBox = (Vec3(0, 0, 0), Vec3(0, 0, 0))
        } else {
            var mn = vertices[0], mx = vertices[0]
            for v in vertices {
                mn.x = min(mn.x, v.x); mn.y = min(mn.y, v.y); mn.z = min(mn.z, v.z)
                mx.x = max(mx.x, v.x); mx.y = max(mx.y, v.y); mx.z = max(mx.z, v.z)
            }
            boundingBox = (mn, mx)
        }
    }

    public static func == (a: OBJMesh, b: OBJMesh) -> Bool {
        a.vertices == b.vertices && a.triangles.count == b.triangles.count
            && zip(a.triangles, b.triangles).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 && $0.2 == $1.2 }
    }

    public static func parse(_ text: String) -> OBJMesh {
        var verts: [Vec3] = []
        var tris: [(Int, Int, Int)] = []
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let head = parts.first else { continue }
            if head == "v", parts.count >= 4, let x = Double(parts[1]), let y = Double(parts[2]), let z = Double(parts[3]) {
                verts.append(Vec3(x, y, z))
            } else if head == "f", parts.count >= 4 {
                let idx: [Int] = parts.dropFirst().compactMap { token in
                    let s = token.split(separator: "/").first.map(String.init) ?? ""
                    guard let raw = Int(s) else { return nil }
                    return raw < 0 ? verts.count + raw : raw - 1
                }
                guard idx.count >= 3 else { continue }
                for k in 1..<(idx.count - 1) {
                    if idx[0] >= 0, idx[k] >= 0, idx[k + 1] >= 0, idx[0] < verts.count, idx[k] < verts.count, idx[k + 1] < verts.count {
                        tris.append((idx[0], idx[k], idx[k + 1]))
                    }
                }
            }
        }
        return OBJMesh(vertices: verts, triangles: tris)
    }
}

/// STEP AP203/214 导出（0.5）：把板框 + 器件本体导出为 MANIFOLD_SOLID_BREP 盒体（mm）。
public enum STEPExporter {

    private final class Builder {
        var lines: [String] = []
        var next = 14
        func add(_ body: String) -> Int {
            let id = next
            next += 1
            lines.append("#\(id) = \(body);")
            return id
        }
        /// 引用已有 id 的占位（已在 #id 定义时用）。
        func ref(_ id: Int) -> String { "#\(id)" }
    }

    public static func export(_ design: Design, includeComponents: Bool = true) -> String {
        let b = Builder()
        let half = 2.0
        var boxes: [(name: String, x0: Double, y0: Double, z0: Double, x1: Double, y1: Double, z1: Double)] = []
        let board = design.board
        let box = board.box
        let t = max(0.4, design.rules.effectiveStackup.totalThickness)
        boxes.append(("PCB", box.minX, box.minY, 0, box.maxX, box.maxY, t))
        if includeComponents {
            for c in design.components {
                let bx = c.bodyBox
                let top = c.pads.contains { $0.isBottomSide && !$0.isThroughHole }
                let z0 = top ? -1.5 : t
                let z1 = top ? 0 : t + 1.5
                boxes.append((c.reference, bx.minX, bx.minY, z0, bx.maxX, bx.maxY, z1))
            }
        }

        // 单位立方体拓扑：顶点位序 0:(0,0,0) 1:(1,0,0) 2:(1,1,0) 3:(0,1,0) 4:(0,0,1) 5:(1,0,1) 6:(1,1,1) 7:(0,1,1)
        let corners: [(Double, Double, Double)] = [
            (0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0),
            (0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1)
        ]
        // 12 条共享棱
        let edges: [(Int, Int)] = [
            (0, 1), (1, 2), (2, 3), (3, 0),
            (4, 5), (5, 6), (6, 7), (7, 4),
            (0, 4), (1, 5), (2, 6), (3, 7)
        ]
        // 6 个面（外法向逆时针）
        let faces: [[Int]] = [
            [0, 3, 2, 1], // -Z
            [4, 5, 6, 7], // +Z
            [0, 1, 5, 4], // -Y
            [3, 7, 6, 2], // +Y
            [0, 4, 7, 3], // -X
            [1, 2, 6, 5]  // +X
        ]
        // 每个面的平面原点与法向/参考方向
        let facePlanes: [(origin: (Double, Double, Double), axis: (Double, Double, Double), refDir: (Double, Double, Double))] = [
            ((0, 0, 0), (0, 0, -1), (1, 0, 0)),
            ((0, 0, 1), (0, 0, 1), (1, 0, 0)),
            ((0, 0, 0), (0, -1, 0), (1, 0, 0)),
            ((0, 1, 0), (0, 1, 0), (1, 0, 0)),
            ((0, 0, 0), (-1, 0, 0), (0, 1, 0)),
            ((1, 0, 0), (1, 0, 0), (0, 1, 0))
        ]

        func coord(_ p: (Double, Double, Double), _ x0: Double, _ y0: Double, _ z0: Double, _ x1: Double, _ y1: Double, _ z1: Double) -> (Double, Double, Double) {
            (x0 + p.0 * (x1 - x0), y0 + p.1 * (y1 - y0), z0 + p.2 * (z1 - z0))
        }
        func fmt(_ v: Double) -> String { String(format: "%.6f", v) }
        func dirStr(_ d: (Double, Double, Double)) -> String { "(\(fmt(d.0)),\(fmt(d.1)),\(fmt(d.2)))" }
        func ptStr(_ p: (Double, Double, Double)) -> String { "(\(fmt(p.0)),\(fmt(p.1)),\(fmt(p.2)))" }

        var solids: [Int] = []
        for boxDef in boxes {
            let x0 = boxDef.x0, y0 = boxDef.y0, z0 = boxDef.z0, x1 = boxDef.x1, y1 = boxDef.y1, z1 = boxDef.z1
            if x1 - x0 < 1e-6 || y1 - y0 < 1e-6 || z1 - z0 < 1e-6 { continue }
            // 顶点
            var vp: [Int] = []
            var vertex: [Int] = []
            for c in corners {
                let p = coord(c, x0, y0, z0, x1, y1, z1)
                let pt = b.add("CARTESIAN_POINT('',\(ptStr(p)))")
                vp.append(pt)
                vertex.append(b.add("VERTEX_POINT('',#\(pt))"))
            }
            // 棱
            var edgeIDs: [Int] = []
            for e in edges {
                let pa = coord(corners[e.0], x0, y0, z0, x1, y1, z1)
                let pb = coord(corners[e.1], x0, y0, z0, x1, y1, z1)
                let d = (pb.0 - pa.0, pb.1 - pa.1, pb.2 - pa.2)
                let len = (d.0 * d.0 + d.1 * d.1 + d.2 * d.2).squareRoot()
                let dir = b.add("DIRECTION('',\(dirStr((d.0 / len, d.1 / len, d.2 / len))))")
                let vec = b.add("VECTOR('',#\(dir),1.)")
                let line = b.add("LINE('',#\(vp[e.0]),#\(vec))")
                edgeIDs.append(b.add("EDGE_CURVE('',#\(vertex[e.0]),#\(vertex[e.1]),#\(line),.T.)"))
            }
            // 棱 → 面定向查找
            func orientedEdge(_ a: Int, _ c: Int) -> Int {
                for (i, e) in edges.enumerated() {
                    if e.0 == a && e.1 == c { return b.add("ORIENTED_EDGE('',*,*,#\(edgeIDs[i]),.T.)") }
                    if e.0 == c && e.1 == a { return b.add("ORIENTED_EDGE('',*,*,#\(edgeIDs[i]),.F.)") }
                }
                return 0
            }
            var faceIDs: [Int] = []
            for (fi, face) in faces.enumerated() {
                var oe: [Int] = []
                for k in 0..<4 {
                    let a = face[k], c = face[(k + 1) % 4]
                    let id = orientedEdge(a, c)
                    if id != 0 { oe.append(id) }
                }
                let loop = b.add("EDGE_LOOP('',(\(oe.map { "#\($0)" }.joined(separator: ","))))")
                let bound = b.add("FACE_OUTER_BOUND('',#\(loop),.T.)")
                let fp = facePlanes[fi]
                let org3 = fp.origin
                let org = coord(org3, x0, y0, z0, x1, y1, z1)
                let opt = b.add("CARTESIAN_POINT('',\(ptStr(org)))")
                let ax = b.add("DIRECTION('',\(dirStr(fp.axis)))")
                let rf = b.add("DIRECTION('',\(dirStr(fp.refDir)))")
                let place = b.add("AXIS2_PLACEMENT_3D('',#\(opt),#\(ax),#\(rf))")
                let plane = b.add("PLANE('',#\(place))")
                faceIDs.append(b.add("ADVANCED_FACE('',(#\(bound)),#\(plane),.T.)"))
            }
            let shell = b.add("CLOSED_SHELL('',(\(faceIDs.map { "#\($0)" }.joined(separator: ","))))")
            solids.append(b.add("MANIFOLD_SOLID_BREP('\(boxDef.name)',#\(shell))"))
        }

        let axisPt = b.add("CARTESIAN_POINT('',(0.,0.,0.))")
        let axisZ = b.add("DIRECTION('',(0.,0.,1.))")
        let axisX = b.add("DIRECTION('',(1.,0.,0.))")
        let axisPlacement = b.add("AXIS2_PLACEMENT_3D('',#\(axisPt),#\(axisZ),#\(axisX))")
        let items = ([axisPlacement] + solids).map { "#\($0)" }.joined(separator: ",")
        let shapeRep = b.add("ADVANCED_BREP_SHAPE_REPRESENTATION('\(design.name)',(\(items)),#5)")
        _ = b.add("SHAPE_DEFINITION_REPRESENTATION(#13,#\(shapeRep))")

        let header = """
        ISO-10303-21;
        HEADER;
        FILE_DESCRIPTION(('SwiftEDA STEP export (board + component boxes)'),'2;1');
        FILE_NAME('\(design.name).step','\(ISO8601DateFormatter().string(from: Date()))',('SwiftEDA'),(''),'SwiftEDA','SwiftEDA','');
        FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));
        ENDSEC;
        DATA;
        #1 = ( LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.) );
        #2 = ( NAMED_UNIT(*) PLANE_ANGLE_UNIT() SI_UNIT($,.RADIAN.) );
        #3 = ( NAMED_UNIT(*) SI_UNIT($,.STERADIAN.) SOLID_ANGLE_UNIT() );
        #4 = UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-06),#1,'distance_accuracy_value','confusion accuracy');
        #5 = ( GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((#4)) GLOBAL_UNIT_ASSIGNED_CONTEXT((#1,#2,#3)) REPRESENTATION_CONTEXT('Context3D','3D') );
        #6 = APPLICATION_CONTEXT('core data for automotive mechanical design processes');
        #7 = APPLICATION_PROTOCOL_DEFINITION('international standard','automotive_design',2000,#6);
        #8 = PRODUCT_CONTEXT('',#6,'mechanical');
        #9 = PRODUCT('\(design.name)','\(design.name)','',(#8));
        #10 = PRODUCT_DEFINITION_FORMATION('','',#9);
        #11 = PRODUCT_DEFINITION_CONTEXT('part definition',#6,'design');
        #12 = PRODUCT_DEFINITION('design','',#10,#11);
        #13 = PRODUCT_DEFINITION_SHAPE('','',#12);

        """
        return header + b.lines.joined(separator: "\n") + "\nENDSEC;\nEND-ISO-10303-21;\n"
    }
}

// MARK: - ODB++ 导出（0.5）

/// ODB++ 文本导出（0.5）：生成 ODB++ 目录结构（misc/info、matrix/matrix、steps/pcb/layers/<layer>/features 等），App 打包为 .tgz/.zip 分享。
public enum ODBPlusPlusExporter {

    public static func files(_ design: Design) -> [(path: String, content: String)] {
        var out: [(path: String, content: String)] = []
        let layers = design.rules.activeCopperLayers

        out.append(("misc/info", """
        UNITS=MM
        ODB_VERSION=7.0
        JOB_NAME=\(design.name)
        CREATION_DATE=\(ISO8601DateFormatter().string(from: Date()))
        """))

        var matrix = "MATRIX FILE\n"
        matrix += "TYPE=PCBE\n"
        matrix += "DIM=3\n"
        matrix += "X=0.0\n"
        matrix += "PROFILE=0\n"
        for (i, l) in layers.enumerated() {
            matrix += "\(i) \(l.shortName) 1.0 0.0 0 0.0 0.0 0.0 0.0 M \(l.shortName)\n"
        }
        out.append(("matrix/matrix", matrix))

        out.append(("steps/pcb/stephdr", """
        UNITS=MM
        XDATUM=0.0
        YDATUM=0.0
        XSIZE=\(design.board.width)
        YSIZE=\(design.board.height)
        """))

        var pcb = "CONTENTS FILE\n"
        for (i, l) in layers.enumerated() {
            pcb += "\(i) \(l.shortName) 1.0 0.0 0 0.0 0.0 0.0 0.0 M \(l.shortName)\n"
        }
        out.append(("steps/pcb/pcb", pcb))

        for l in layers {
            var f = "NN\t\(l.shortName)\n"
            f += "$0\n"
            // 走线：L x1 y1 x2 y2 sym width polarity dcode
            for t in design.tracks where t.layer == l {
                f += "L \(t.start.x) \(t.start.y) \(t.end.x) \(t.end.y) 0 \(t.width) P 0\n"
            }
            // 过孔：P x y aptype apw aph sym polarity dcode
            for v in design.vias where v.spans(l) {
                f += "P \(v.position.x) \(v.position.y) 0 \(v.diameter) \(v.diameter) C P 0\n"
            }
            // 焊盘
            for c in design.components {
                for p in c.pads where p.sits(on: l) {
                    f += "P \(p.position.x) \(p.position.y) 0 \(p.size.width) \(p.size.height) \(p.shape == .circle ? "C" : "R") P 0\n"
                }
            }
            // 铺铜区域：S (surface) 用外包多边形
            for pour in design.pours where pour.layer == l {
                let pts = pour.outline.map { "\($0.x) \($0.y)" }.joined(separator: " ")
                f += "OB \(pts)\nS P 0\nOB 0 0\nSE\n"
            }
            out.append(("steps/pcb/layers/\(l.shortName)/features", f))
        }

        // 钻孔层
        var drill = "NN\tDRILL\n$0\n"
        for v in design.vias { drill += "P \(v.position.x) \(v.position.y) 0 \(v.drill) \(v.drill) C P 0\n" }
        for c in design.components { for p in c.pads where p.isThroughHole && p.drill > 0 { drill += "P \(p.position.x) \(p.position.y) 0 \(p.drill) \(p.drill) C P 0\n" } }
        out.append(("steps/pcb/layers/drill/features", drill))

        // 网表
        var netlist = "#\n# Netlist\n#\n"
        for (i, n) in design.nets.enumerated() {
            netlist += "\(i + 1) \(n.name) 1\n"
        }
        out.append(("steps/pcb/netlist", netlist))
        return out
    }
}

// MARK: - IPC-2581 导出（0.5）

/// IPC-2581 (Rev C 风格) XML 导出（0.5）：内容含层、走线折线、器件、BOM、逻辑网络。
public enum IPC2581Exporter {

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    public static func export(_ design: Design) -> String {
        var x = """
        <?xml version="1.0" encoding="UTF-8"?>
        <IPC-2581 revision="C" xmlns="http://webstds.ipc.org/2581">
          <Content roleRef="Owner">
            <FunctionMode mode="ASSEMBLY"/>
            <StepRef name="PCB"/>
            <LayerRef name="F.Cu"/>
        """
        for l in design.rules.activeCopperLayers.dropFirst() { x += "\n    <LayerRef name=\"\(l.shortName)\"/>" }
        x += "\n  </Content>\n  <Ecad name=\"SwiftEDA\">\n    <CadHeader units=\"MILLIMETER\"/>\n    <CadData>\n"

        for l in design.rules.activeCopperLayers {
            x += "      <Layer name=\"\(l.shortName)\" layerFunction=\"CONDUCTOR\" side=\"\(l == .topCopper ? "TOP" : (l == .bottomCopper ? "BOTTOM" : "INTERNAL"))\" polarity=\"POSITIVE\">\n        <LayerFeature>\n          <Set>\n            <Features>\n"
            for t in design.tracks where t.layer == l {
                x += "              <Polyline><PolyBegin x=\"\(t.start.x)\" y=\"\(t.start.y)\"/><PolylineSegment x=\"\(t.end.x)\" y=\"\(t.end.y)\"/><LineDesc type=\"\(t.width)\" Units=\"MILLIMETER\"/></Polyline>\n"
            }
            for c in design.components {
                for p in c.pads where p.sits(on: l) {
                    let r = max(p.size.width, p.size.height) / 2
                    x += "              <ArcDesc><Center x=\"\(p.position.x)\" y=\"\(p.position.y)\"/><Radius r=\"\(r)\"/></ArcDesc>\n"
                }
            }
            x += "            </Features>\n          </Set>\n        </LayerFeature>\n      </Layer>\n"
        }
        x += "    </CadData>\n  </Ecad>\n"

        // 逻辑网络
        x += "  <LogicalNetlist>\n"
        for (i, n) in design.nets.enumerated() {
            x += "    <LogicalNet name=\"\(esc(n.name))\" netId=\"\(i + 1)\">\n"
            for c in design.components {
                for p in c.pads where p.netID == n.id {
                    x += "      <PinRef componentRef=\"\(esc(c.reference))\" pin=\"\(esc(p.number))\"/>\n"
                }
            }
            x += "    </LogicalNet>\n"
        }
        x += "  </LogicalNetlist>\n"

        // 器件
        x += "  <Components>\n"
        for (i, c) in design.components.enumerated() {
            x += "    <Component refDes=\"\(esc(c.reference))\" packageRef=\"\(esc(c.footprint))\" layerRef=\"\(c.pads.first(where: { $0.isBottomSide && !$0.isThroughHole }) != nil ? "B.Cu" : "F.Cu")\" index=\"\(i + 1)\"><Xform><Rotation angle=\"\(c.rotation)\"/></Xform><Location x=\"\(c.position.x)\" y=\"\(c.position.y)\"/></Component>\n"
        }
        x += "  </Components>\n"

        // BOM
        x += "  <Bom>\n"
        for (i, c) in design.components.enumerated() {
            x += "    <BomItem refDes=\"\(esc(c.reference))\" quantity=\"1\" packageRef=\"\(esc(c.footprint))\" value=\"\(esc(c.value))\" index=\"\(i + 1)\"/>\n"
        }
        x += "  </Bom>\n</IPC-2581>\n"
        return x
    }
}

// MARK: - 钻孔表（0.5，自定义格式）

public struct DrillTool: Equatable, Sendable {
    public var diameter: Double
    public var plated: Bool
    public var positions: [Vec2]
    public var count: Int { positions.count }
}

public enum DrillTableFormat: String, CaseIterable, Sendable {
    case csv, tsv, markdown, html, json

    public var title: String {
        switch self {
        case .csv: return "CSV（逗号分隔）"
        case .tsv: return "TSV（制表符分隔）"
        case .markdown: return "Markdown 表格"
        case .html: return "HTML 表格"
        case .json: return "JSON"
        }
    }
}

/// 钻孔表：按孔径与是否电镀分组，支持自定义列/分隔符/多种格式导出。
public enum DrillTableExporter {

    public static let allColumns = ["Tool", "Diameter(mm)", "Plated", "Count", "X", "Y"]

    public static func build(_ design: Design) -> [DrillTool] {
        var groups: [String: DrillTool] = [:]
        func add(_ dia: Double, plated: Bool, _ pos: Vec2) {
            let d = (dia * 1000).rounded() / 1000
            let key = "\(d)-\(plated)"
            var t = groups[key] ?? DrillTool(diameter: d, plated: plated, positions: [])
            t.positions.append(pos)
            groups[key] = t
        }
        for v in design.vias { add(v.drill, plated: true, v.position) }
        for c in design.components {
            for p in c.pads where p.isThroughHole && p.drill > 0 { add(p.drill, plated: true, p.position) }
        }
        return groups.keys.sorted().map { groups[$0]! }
    }

    public static func render(_ tools: [DrillTool], format: DrillTableFormat = .markdown, columns: [String]? = nil, delimiter: String? = nil, limit: Int = 200) -> String {
        let cols = (columns?.isEmpty == false ? columns! : allColumns).filter { allColumns.contains($0) }
        // 展开为行（每个孔一行）
        var rows: [[String]] = []
        for (ti, t) in tools.enumerated() {
            for pos in t.positions.prefix(max(0, limit - rows.count)) {
                var row: [String] = []
                for c in cols {
                    switch c {
                    case "Tool": row.append("T\(ti + 1)")
                    case "Diameter(mm)": row.append(String(format: "%.3f", t.diameter))
                    case "Plated": row.append(t.plated ? "PTH" : "NPTH")
                    case "Count": row.append("\(t.count)")
                    case "X": row.append(String(format: "%.3f", pos.x))
                    case "Y": row.append(String(format: "%.3f", pos.y))
                    default: row.append("")
                    }
                }
                rows.append(row)
            }
        }
        switch format {
        case .csv, .tsv:
            let sep = delimiter ?? (format == .csv ? "," : "\t")
            var out = cols.joined(separator: sep) + "\n"
            for r in rows {
                out += r.map { c in c.contains(sep) ? "\"\(c)\"" : c }.joined(separator: sep) + "\n"
            }
            return out
        case .markdown:
            var out = "| " + cols.joined(separator: " | ") + " |\n"
            out += "| " + cols.map { _ in "---" }.joined(separator: " | ") + " |\n"
            for r in rows { out += "| " + r.joined(separator: " | ") + " |\n" }
            return out
        case .html:
            var out = "<table border=\"1\"><thead><tr>" + cols.map { "<th>\($0)</th>" }.joined() + "</tr></thead><tbody>\n"
            for r in rows { out += "<tr>" + r.map { "<td>\($0)</td>" }.joined() + "</tr>\n" }
            out += "</tbody></table>\n"
            return out
        case .json:
            let arr: [[String: Any]] = rows.map { r in
                var d: [String: Any] = [:]
                for (i, c) in cols.enumerated() { d[c] = r[i] }
                return d
            }
            let data = (try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted, .sortedKeys])) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// 按工具汇总（不展开）的表格。
    public static func summaryMarkdown(_ tools: [DrillTool]) -> String {
        var out = "| Tool | 孔径 (mm) | 类型 | 数量 |\n| --- | --- | --- | --- |\n"
        for (i, t) in tools.enumerated() {
            out += "| T\(i + 1) | \(String(format: "%.3f", t.diameter)) | \(t.plated ? "PTH" : "NPTH") | \(t.count) |\n"
        }
        return out
    }
}

// MARK: - Gerber 导入为可编辑 PCB（0.5）

/// Gerber 导入：把 Gerber RS-274X 文本还原为可编辑的 Design 对象（走线 / 焊盘 / 铺铜区域）。
public enum GerberImporter {

    public enum ImportError: Error, LocalizedError {
        case empty
        public var errorDescription: String? { "Gerber 文件里没有可导入的图元" }
    }

    /// 把 `text` 解析为 `layer` 上的铜箔对象写入 design。`flipY` > 0 时执行 y' = flipY - y（Gerber 的 y 向上 → 板坐标 y 向下）。
    public static func importInto(design: inout Design, gerberText: String, layer: LayerID, flipY: Double? = nil) throws {
        var primitives = GerberParser.parse(gerberText)
        guard !primitives.isEmpty else { throw ImportError.empty }
        // Gerber 原始坐标系 y 向上：默认按板高翻转（传 0 可关闭）
        let fy = flipY ?? design.board.height
        if fy > 0 {
            primitives = GerberParser.flipped(primitives, topY: fy)
        }

        var pads: [Pad] = []
        var padIndex = 0
        for prim in primitives {
            switch prim {
            case .line(let a, let b, let ap):
                let w = ap.halfWidth * 2
                design.addTrack(from: a, to: b, layer: layer, width: max(w, design.rules.minTrackWidth), netID: nil)
            case .flash(let at, let ap):
                padIndex += 1
                let w = ap.halfWidth * 2
                let h = ap.halfHeight * 2
                var shape: PadShape = .circle
                switch ap {
                case .circle: shape = .circle
                case .rectangle: shape = .rectangle
                case .obround: shape = .oval
                }
                pads.append(Pad(number: "\(padIndex)", position: at, size: Size2(w, h), shape: shape, isThroughHole: false, drill: 0))
            case .region(let pts):
                guard pts.count >= 3 else { continue }
                design.pours.append(CopperPour(netID: nil, layer: layer, outline: pts, clearance: design.rules.clearance, hatchSpacing: 0, hatchWidth: 0))
            }
        }
        if !pads.isEmpty {
            let comp = Component(reference: "G\(design.components.count + 1)", value: "GERBER", footprint: "gerber-import", position: Vec2(design.board.width / 2, design.board.height / 2), rotation: 0, body: Size2(0.01, 0.01), pads: pads)
            design.components.append(comp)
        }
    }
}

// MARK: - Altium 导入（0.5，PCB ASCII / OLE 二进制容器）

/// Altium Designer 导入（0.5）：支持 Altium 导出的 PCB ASCII 文件（`|RECORD=...|KEY=VALUE|` 行格式，10 mil = 0.254 mm，y 轴向上翻转到板坐标）。
/// 解析 Track / Via / Pad / Component / Net 记录；不解析多边形铺铜与 3D 体。
public enum AltiumImporter {

    public enum ImportError: Error, LocalizedError {
        case invalidFile
        case noContent
        public var errorDescription: String? {
            switch self {
            case .invalidFile: return "不是有效的 Altium PCB ASCII 文件"
            case .noContent: return "Altium 文件中没有可导入的走线/焊盘/过孔"
            }
        }
    }

    static let unit = 0.254 // 10 mil

    public static func parse(_ text: String, name: String = "Altium 导入") throws -> Design {
        var records: [[String: String]] = []
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("|") else { continue }
            var dict: [String: String] = [:]
            for field in line.split(separator: "|") {
                guard let eq = field.firstIndex(of: "=") else { continue }
                let k = String(field[field.startIndex..<eq]).uppercased()
                let v = String(field[field.index(after: eq)...])
                dict[k] = v
            }
            if !dict.isEmpty { records.append(dict) }
        }
        guard !records.isEmpty else { throw ImportError.invalidFile }

        func num(_ d: [String: String], _ keys: String...) -> Double? {
            for k in keys { if let s = d[k], let v = Double(s) { return v } }
            return nil
        }
        func str(_ d: [String: String], _ keys: String...) -> String? {
            for k in keys { if let s = d[k], !s.isEmpty { return s } }
            return nil
        }
        func mapLayer(_ raw: String?) -> LayerID {
            guard let raw, let n = Int(raw) else { return .topCopper }
            switch n {
            case 1: return .topCopper
            case 32: return .bottomCopper
            case 2: return .inner1
            case 3: return .inner2
            case 4: return .inner3
            case 5: return .inner4
            default: return n <= 16 ? .inner1 : .bottomCopper
            }
        }

        // 找最大 Y（用于翻转 y 轴）
        var maxY = 0.0
        for d in records {
            for k in ["Y", "Y1", "Y2"] {
                if let v = num(d, k) { maxY = max(maxY, v) }
            }
        }

        var design = Design(name: name, board: BoardShape(width: 60, height: 40, cornerRadius: 0), rules: DesignRules())
        var netByName: [String: UUID] = [:]
        func netID(_ name: String?) -> UUID? {
            guard let name, !name.isEmpty else { return nil }
            if let id = netByName[name] { return id }
            let n = Net(name: name)
            design.nets.append(n)
            netByName[name] = n.id
            return n.id
        }

        var componentsByIndex: [Int: Int] = [:] // Altium COMPONENT 索引 -> design.components 下标
        var pendingPads: [(index: Int?, record: [String: String])] = []
        var trackCount = 0, viaCount = 0, padCount = 0

        for (ri, d) in records.enumerated() {
            let record = str(d, "RECORD") ?? ""
            if record.caseInsensitiveCompare("Net") == .orderedSame, let n = str(d, "NAME") {
                _ = netID(n)
            } else if record.caseInsensitiveCompare("Component") == .orderedSame {
                let ref = str(d, "SOURCEDESIGNATOR", "DESIGNATOR", "NAME") ?? "U\(design.components.count + 1)"
                let x = (num(d, "X", "LOCATION.X") ?? 0) * unit
                let y = (num(d, "Y", "LOCATION.Y") ?? 0) * unit
                let comp = Component(reference: ref, value: str(d, "COMMENT", "DESCRIPTION") ?? "", footprint: str(d, "PATTERN", "FOOTPRINT") ?? "Altium", position: Vec2(x, y), rotation: 0, body: Size2(4, 4), pads: [])
                design.components.append(comp)
                componentsByIndex[ri] = design.components.count - 1
                if let idxStr = str(d, "COMPONENT"), let ci = Int(idxStr) { componentsByIndex[ci] = design.components.count - 1 }
            } else if record.caseInsensitiveCompare("Track") == .orderedSame {
                guard let x1 = num(d, "X1"), let y1 = num(d, "Y1"), let x2 = num(d, "X2"), let y2 = num(d, "Y2") else { continue }
                let w = (num(d, "WIDTH") ?? 10) * unit
                let layer = mapLayer(str(d, "LAYER"))
                let n = netID(str(d, "NET"))
                design.addTrack(from: Vec2(x1 * unit, maxY * unit - y1 * unit), to: Vec2(x2 * unit, maxY * unit - y2 * unit), layer: layer, width: max(w, 0.05), netID: n)
                trackCount += 1
            } else if record.caseInsensitiveCompare("Via") == .orderedSame {
                if num(d, "X") == nil && num(d, "X1") == nil { continue }
                let x = (num(d, "X", "X1") ?? 0) * unit
                let y = (num(d, "Y", "Y1") ?? 0) * unit
                let dia = (num(d, "DIAMETER", "WIDTH") ?? 24) * unit
                let hole = (num(d, "HOLESIZE", "VIAHOLEWIDTH") ?? 12) * unit
                let start = mapLayer(str(d, "LAYER_START"))
                let end = mapLayer(str(d, "LAYER_END"))
                let through = (str(d, "LAYER_START") == "1" && str(d, "LAYER_END") == "32") || (str(d, "LAYER_START") == nil)
                design.vias.append(Via(position: Vec2(x, maxY * unit - y), diameter: dia, drill: hole, netID: netID(str(d, "NET")),
                                       spanStart: through ? nil : start, spanEnd: through ? nil : end))
                viaCount += 1
            } else if record.caseInsensitiveCompare("Pad") == .orderedSame {
                pendingPads.append((str(d, "COMPONENT").flatMap { Int($0) }, d))
            }
        }

        for (compIndex, d) in pendingPads {
            guard let x = num(d, "X"), let y = num(d, "Y") else { continue }
            let w = (num(d, "TOPWIDTH", "WIDTH", "PADSIZE.WIDTH") ?? 60) * unit
            let h = (num(d, "TOPHEIGHT", "HEIGHT", "PADSIZE.HEIGHT") ?? 60) * unit
            let hole = (num(d, "HOLESIZE") ?? 0) * unit
            let shapeNum = Int(str(d, "SHAPE") ?? "3") ?? 3
            let shape: PadShape = shapeNum == 1 ? .rectangle : (shapeNum == 2 ? .oval : .circle)
            let layerRaw = Int(str(d, "LAYER") ?? "1") ?? 1
            let isTH = hole > 0
            var pad = Pad(number: str(d, "DESIGNATOR", "NAME") ?? "\(padCount + 1)", position: Vec2(x * unit, maxY * unit - y * unit), size: Size2(w, h), shape: shape, isThroughHole: isTH, drill: hole, netID: netID(str(d, "NET")))
            if !isTH && layerRaw == 32 { pad.isBottomSide = true }
            let target: Int
            if let ci = compIndex, let idx = componentsByIndex[ci] {
                target = idx
            } else if let last = componentsByIndex.values.max() {
                target = last
            } else {
                design.components.append(Component(reference: "U\(design.components.count + 1)", value: "", footprint: "Altium", position: pad.position, rotation: 0, body: Size2(2, 2), pads: []))
                target = design.components.count - 1
                componentsByIndex[-1] = target
            }
            design.components[target].pads.append(pad)
            padCount += 1
        }

        guard trackCount + viaCount + padCount > 0 else { throw ImportError.noContent }
        if let firstTrack = design.tracks.first {
            let maxX = design.tracks.flatMap { [max($0.start.x, $0.end.x), $0.end.x] }.max() ?? 60
            let maxYy = design.tracks.flatMap { [$0.start.y, $0.end.y] }.max() ?? 40
            design.board = BoardShape(width: ceil(max(maxX, 60) + 5), height: ceil(max(maxYy, 40) + 5), cornerRadius: 0)
            _ = firstTrack
        }
        return design
    }
}

// MARK: - 立创EDA 工程文件夹 (.eprj3) 与 SQLite 工程 (.eprj2) 支持（0.5）

extension EasyEDAProImporter {

    /// `.eprj3` 工程文件夹：递归查找 `.epro/.epro2` 归档或 `.epru` 文档；
    /// 有 `project2.json` 时读取标题。
    public static func parseProjectDirectory(_ url: URL, name: String = "") throws -> (design: Design, report: EasyEDAImportReport) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw EasyEDAImportError.notProArchive
        }
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil) else {
            throw EasyEDAImportError.notProArchive
        }
        var title = name.isEmpty ? url.lastPathComponent : name
        var projectTitle: String?
        var archives: [URL] = []
        var largestEpru: URL?
        var largestSize = 0
        while let file = enumerator.nextObject() as? URL {
            let lower = file.lastPathComponent.lowercased()
            if lower == "project2.json" || lower == "project.json" {
                if let data = try? Data(contentsOf: file),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let t = obj["title"] as? String, !t.trimmingCharacters(in: .whitespaces).isEmpty {
                    projectTitle = t
                }
            } else if lower.hasSuffix(".epro") || lower.hasSuffix(".epro2") {
                archives.append(file)
            } else if lower.hasSuffix(".epru") {
                let size = (try? fm.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
                if size > largestSize { largestSize = size; largestEpru = file }
            }
        }
        if let pt = projectTitle { title = pt }
        for a in archives {
            if let data = try? Data(contentsOf: a), let r = try? parse(data, name: title) { return r }
        }
        if let epru = largestEpru, let data = try? Data(contentsOf: epru) {
            return try parseEpru(data, title: title)
        }
        throw EasyEDAImportError.notProArchive
    }

    /// `.eprj2`（SQLite 容器）：仅依赖纯 Swift，不引入 sqlite3。
    /// 扫描数据库文件中的可打印文本块，提取其中内嵌的 `.epru` 日志行（`["DOCTYPE"...` 开头）后按普通 Pro 日志解析。
    public static func parseSQLiteProject(_ data: Data, name: String = "") throws -> (design: Design, report: EasyEDAImportReport) {
        guard data.count > 16 else { throw EasyEDAImportError.notProArchive }
        // 提取可打印 ASCII/UTF-8 文本段（长度 ≥ 24），并收集疑似 JSON 数组行
        var collected: [String] = []
        let bytes = [UInt8](data)
        var start = -1
        func flush(_ end: Int) {
            guard start >= 0, end - start >= 24 else { start = -1; return }
            if let s = String(bytes: bytes[start..<end], encoding: .utf8) {
                for line in s.split(whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\u{0}" }) {
                    let t = line.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("[\"") && t.hasSuffix("]") { collected.append(t) }
                }
            }
            start = -1
        }
        for i in 0..<bytes.count {
            let c = bytes[i]
            let printable = (c >= 0x20 && c <= 0x7E) || c == 0x0A || c == 0x0D || c == 0x09 || c >= 0x80
            if printable {
                if start < 0 { start = i }
            } else {
                flush(i)
            }
        }
        flush(bytes.count)
        guard !collected.isEmpty else { throw EasyEDAImportError.notProArchive }
        let text = collected.joined(separator: "\n")
        var title = name
        if title.isEmpty, let r = text.range(of: "\"title\"") {
            let rest = text[r.upperBound...].drop(while: { $0 == ":" || $0 == " " || $0 == "\"" })
            let t = rest.prefix(while: { $0 != "\"" })
            if !t.isEmpty { title = String(t) }
        }
        return try parseEpru(Data(text.utf8), title: title.isEmpty ? "eprj2 导入" : title)
    }
}
