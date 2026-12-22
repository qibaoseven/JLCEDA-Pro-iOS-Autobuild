import Foundation

/// 画布命中测试结果。
public enum DesignHit: Equatable, Sendable {
    case component(UUID)
    case pad(componentID: UUID, padID: UUID)
    case track(UUID)
    case via(UUID)
}

// MARK: - Lookup & hit testing

extension Design {

    public func component(withID id: UUID) -> Component? {
        components.first { $0.id == id }
    }

    public func componentIndex(withID id: UUID) -> Int? {
        components.firstIndex { $0.id == id }
    }

    public func pad(withID id: UUID) -> Pad? {
        for c in components {
            if let p = c.pads.first(where: { $0.id == id }) { return p }
        }
        return nil
    }

    public func track(withID id: UUID) -> Track? {
        tracks.first { $0.id == id }
    }

    public func via(withID id: UUID) -> Via? {
        vias.first { $0.id == id }
    }

    /// 按「过孔 → 焊盘 → 走线 → 器件本体」的优先级做命中测试。
    /// - Parameters:
    ///   - point: 板坐标（mm）
    ///   - tolerance: 额外容差（mm），通常取 10pt / 当前缩放
    ///   - visibleLayers: 当前可见图层，隐藏的铜层不参与命中
    public func hitTest(_ point: Vec2, tolerance: Double, visibleLayers: Set<LayerID> = Set(LayerID.allCases)) -> DesignHit? {
        let copperVisible = visibleLayers.contains(.topCopper) || visibleLayers.contains(.bottomCopper)

        // 1. 过孔
        if copperVisible {
            var best: (id: UUID, score: Double)?
            for v in vias {
                let d = point.distance(to: v.position) - v.diameter / 2
                if d <= tolerance {
                    if best == nil || d < best!.score { best = (v.id, d) }
                }
            }
            if let b = best { return .via(b.id) }
        }

        // 2. 焊盘
        var bestPad: (hit: DesignHit, score: Double)?
        for c in components {
            for p in c.pads {
                let layerVisible = p.isThroughHole ? copperVisible : visibleLayers.contains(.topCopper)
                guard layerVisible else { continue }
                guard p.contains(point, tolerance: tolerance) else { continue }
                // 距焊盘边缘越近（越小）越优先
                let d = max(0, point.distance(to: p.position) - min(p.size.width, p.size.height) / 2)
                if bestPad == nil || d < bestPad!.score {
                    bestPad = (.pad(componentID: c.id, padID: p.id), d)
                }
            }
        }
        if let b = bestPad { return b.hit }

        // 3. 走线
        var bestTrack: (id: UUID, score: Double)?
        for t in tracks where visibleLayers.contains(t.layer) {
            let d = t.distance(to: point)
            if d <= tolerance {
                if bestTrack == nil || d < bestTrack!.score { bestTrack = (t.id, d) }
            }
        }
        if let b = bestTrack { return .track(b.id) }

        // 4. 器件本体（丝印框）
        for c in components.reversed() {
            if c.bodyBox.contains(point, margin: tolerance) { return .component(c.id) }
        }
        return nil
    }

    /// 找出某点处可继承的网络（用于走线起点 / 过孔）。
    public func netID(at point: Vec2, tolerance: Double = 0.05) -> UUID? {
        for c in components {
            for p in c.pads where p.netID != nil && p.contains(point, tolerance: tolerance) {
                return p.netID
            }
        }
        for v in vias where v.netID != nil && point.distance(to: v.position) <= v.diameter / 2 + tolerance {
            return v.netID
        }
        for t in tracks where t.netID != nil && t.distance(to: point) <= tolerance {
            return t.netID
        }
        return nil
    }

    /// 命中点处是否落在某个焊盘上，返回该焊盘及所属器件。
    public func padHit(at point: Vec2, tolerance: Double = 0.05) -> (component: Component, pad: Pad)? {
        for c in components {
            for p in c.pads where p.contains(point, tolerance: tolerance) {
                return (c, p)
            }
        }
        return nil
    }
}

// MARK: - Editing

extension Design {

    /// 为新器件生成下一个未占用的位号，如 R1 → R2。
    public func nextReference(prefix: String) -> String {
        var maxIndex = 0
        for c in components where c.reference.hasPrefix(prefix) {
            let suffix = c.reference.dropFirst(prefix.count)
            if let n = Int(suffix) { maxIndex = max(maxIndex, n) }
        }
        return "\(prefix)\(maxIndex + 1)"
    }

    /// 按模板添加一个器件；每个焊盘自动获得独立网络（Net-(R1-1) 形式）。
    @discardableResult
    public mutating func place(template: PartTemplate, at position: Vec2, rotation: Double = 0, autoNets: Bool = true) -> UUID {
        let reference = nextReference(prefix: template.referencePrefix)
        var pads = template.makePads(at: position, rotation: rotation)
        var newNets: [Net] = []
        if autoNets {
            for i in pads.indices {
                let net = Net(name: "Net-(\(reference)-\(pads[i].number))")
                newNets.append(net)
                pads[i].netID = net.id
            }
        }
        let component = Component(
            reference: reference,
            value: template.defaultValue,
            footprint: template.footprint,
            position: position,
            rotation: normalizeAngle(rotation),
            body: template.rotatedBody(rotation: rotation),
            pads: pads
        )
        components.append(component)
        nets.append(contentsOf: newNets)
        return component.id
    }

    /// 直接添加一个已构造好的器件。
    @discardableResult
    public mutating func addComponent(_ component: Component) -> UUID {
        components.append(component)
        return component.id
    }

    public mutating func removeComponent(_ id: UUID) {
        components.removeAll { $0.id == id }
    }

    public mutating func removeTrack(_ id: UUID) {
        tracks.removeAll { $0.id == id }
    }

    public mutating func removeVia(_ id: UUID) {
        vias.removeAll { $0.id == id }
    }

    public mutating func delete(_ hit: DesignHit) {
        switch hit {
        case .component(let id):
            removeComponent(id)
        case .pad(let componentID, let padID):
            if let idx = componentIndex(withID: componentID) {
                components[idx].pads.removeAll { $0.id == padID }
            }
        case .track(let id):
            removeTrack(id)
        case .via(let id):
            removeVia(id)
        }
    }

    /// 清理由器件/走线/过孔都不再引用的悬空网络。
    public mutating func pruneUnusedNets() {
        var used = Set<UUID>()
        for c in components { for p in c.pads { if let n = p.netID { used.insert(n) } } }
        for t in tracks { if let n = t.netID { used.insert(n) } }
        for v in vias { if let n = v.netID { used.insert(n) } }
        nets.removeAll { !used.contains($0.id) }
    }

    // MARK: Move

    public mutating func setComponentPosition(_ id: UUID, to newPosition: Vec2) {
        guard let idx = componentIndex(withID: id) else { return }
        var c = components[idx]
        let delta = newPosition - c.position
        guard delta.lengthSquared > 0 else { return }
        c.position = newPosition
        for i in c.pads.indices {
            c.pads[i].position = c.pads[i].position + delta
        }
        components[idx] = c
    }

    public mutating func translateComponent(_ id: UUID, by delta: Vec2) {
        guard let c = component(withID: id) else { return }
        setComponentPosition(id, to: c.position + delta)
    }

    // MARK: Rotate

    /// 绕器件原点顺时针旋转（只建议使用 90° 的整数倍）。
    public mutating func rotateComponent(_ id: UUID, byDegrees degrees: Double) {
        guard let idx = componentIndex(withID: id) else { return }
        var c = components[idx]
        c.rotation = normalizeAngle(c.rotation + degrees)
        let quarterTurns = Int((degrees / 90).rounded())
        let swapAxes = abs(quarterTurns) % 2 == 1
        for i in c.pads.indices {
            let rel = c.pads[i].position - c.position
            c.pads[i].position = c.position + rel.rotated(byDegrees: degrees)
            if swapAxes { c.pads[i].size = c.pads[i].size.swapped }
        }
        if swapAxes { c.body = c.body.swapped }
        components[idx] = c
    }

    // MARK: Add copper

    @discardableResult
    public mutating func addTrack(from start: Vec2, to end: Vec2, layer: LayerID, width: Double, netID: UUID? = nil) -> UUID? {
        guard start.distance(to: end) > 1e-6 else { return nil }
        let copperLayer: LayerID = layer == .bottomCopper ? .bottomCopper : .topCopper
        let track = Track(layer: copperLayer, start: start, end: end, width: width, netID: netID)
        tracks.append(track)
        return track.id
    }

    /// 沿折线一次添加多段走线。
    @discardableResult
    public mutating func addTrackPath(_ points: [Vec2], layer: LayerID, width: Double, netID: UUID? = nil) -> [UUID] {
        guard points.count >= 2 else { return [] }
        var ids: [UUID] = []
        for i in 0..<(points.count - 1) {
            if let id = addTrack(from: points[i], to: points[i + 1], layer: layer, width: width, netID: netID) {
                ids.append(id)
            }
        }
        return ids
    }

    @discardableResult
    public mutating func addVia(at position: Vec2, diameter: Double, drill: Double, netID: UUID? = nil) -> UUID {
        let via = Via(position: position, diameter: diameter, drill: drill, netID: netID)
        vias.append(via)
        return via.id
    }
}

/// 归一化角度到 [0, 360)。
public func normalizeAngle(_ angle: Double) -> Double {
    let m = angle.truncatingRemainder(dividingBy: 360)
    return m < 0 ? m + 360 : m
}