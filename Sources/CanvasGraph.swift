import SwiftUI
import AppKit

// Layout is independent of AppKit and of the scroll position. A leaf occupies
// one row; a branch sits midway between its first and last visible child.
struct CanvasTreeLayout {
    static let card = CGSize(width: 150, height: 72)
    private(set) var nodes = [String: KnowledgeNode]()
    private(set) var children = [String: [String]]()
    private(set) var collapsed = Set<String>()
    private(set) var frames = [String: CGRect]()
    private(set) var visible = [String]()
    private(set) var extent = CGSize.zero

    mutating func update(_ source: [KnowledgeNode], selection: String) {
        let oldChildren = children
        nodes.removeAll(keepingCapacity: true)
        children.removeAll(keepingCapacity: true)
        for node in source {
            nodes[node.id] = node
            if let parent = node.parent { children[parent, default: []].append(node.id) }
        }
        // Leave manual folds alone when a reply finishes or a turn is appended.
        collapsed = collapsed.filter { children[$0] != nil }
        for id in children.keys where oldChildren[id] == nil {
            if nodes[id]?.kind == "问答" || (source.count > 30 && nodes[id]?.kind == "主题") {
                collapsed.insert(id)
            }
        }
        collapsed.subtract(path(to: selection).dropLast())
        arrange()
    }

    func path(to id: String) -> [String] {
        var result = [String](), next = nodes[id]
        while let node = next, !result.contains(node.id) {
            result.append(node.id)
            next = node.parent.flatMap { nodes[$0] }
        }
        return result.reversed()
    }

    mutating func reveal(_ id: String) {
        if frames[id] != nil { return }
        collapsed.subtract(path(to: id).dropLast())
        arrange()
    }

    mutating func toggle(_ id: String) {
        guard children[id] != nil else { return }
        if !collapsed.insert(id).inserted { collapsed.remove(id) }
        arrange()
    }

    private mutating func arrange() {
        frames.removeAll(keepingCapacity: true)
        visible.removeAll(keepingCapacity: true)
        extent = .zero
        var nextY: CGFloat = 0
        let size = Self.card
        func place(_ id: String, depth: Int) -> CGFloat {
            let ids = collapsed.contains(id) ? [] : children[id] ?? []
            visible.append(id)
            let y: CGFloat
            if ids.isEmpty {
                y = nextY
                nextY += size.height + 14
            } else {
                let firstY = place(ids[0], depth: depth + 1)
                var lastY = firstY
                for child in ids.dropFirst() { lastY = place(child, depth: depth + 1) }
                y = (firstY + lastY) / 2
            }
            let rect = CGRect(origin: CGPoint(x: CGFloat(depth) * (size.width + 30), y: y), size: size)
            frames[id] = rect
            extent.width = max(extent.width, rect.maxX)
            extent.height = max(extent.height, rect.maxY)
            return y
        }
        if let root = nodes.values.first(where: { $0.parent == nil }) { _ = place(root.id, depth: 0) }
    }
}

struct CanvasGraph: View {
    let nodes: [KnowledgeNode]
    let selection: String
    let focusToken: Int
    let onSelect: (String) -> Void
    @State private var zoom: CGFloat = 1
    @State private var locate = 0

    var body: some View {
        TreeSurface(nodes: nodes, selection: selection, focusToken: focusToken,
                    locate: locate, zoom: $zoom, onSelect: onSelect)
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 0) {
                    Button { zoom = max(0.55, zoom - 0.1) } label: {
                        Image(systemName: "minus").frame(width: 28, height: 25)
                    }.help("缩小").disabled(zoom <= 0.55)
                    Button { zoom = 1 } label: {
                        Text(zoom, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit().frame(width: 42, height: 25)
                    }.help("恢复原大小")
                    Button { zoom = min(1.65, zoom + 0.1) } label: {
                        Image(systemName: "plus").frame(width: 28, height: 25)
                    }.help("放大").disabled(zoom >= 1.65)
                    Divider().frame(height: 14)
                    Button { locate += 1 } label: {
                        Image(systemName: "scope").frame(width: 32, height: 25)
                    }.help("回到选中节点")
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                .padding(3).background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(.primary.opacity(0.10)))
                .padding(9)
            }
            .clipped()
    }
}

private struct TreeSurface: NSViewRepresentable {
    let nodes: [KnowledgeNode]
    let selection: String
    let focusToken: Int
    let locate: Int
    @Binding var zoom: CGFloat
    let onSelect: (String) -> Void

    func makeNSView(context: Context) -> TreeDrawing { TreeDrawing() }
    func updateNSView(_ nsView: TreeDrawing, context: Context) {
        nsView.enabled = context.environment.isEnabled
        nsView.onSelect = onSelect
        nsView.onZoom = { zoom = $0 }
        nsView.display(nodes, selection: selection, token: focusToken, locate: locate, scale: zoom)
    }
}

// One native view, not a view hierarchy proportional to the size of the chat.
// Mouse and trackpad events stay scoped to the graph (no global event monitors).
final class TreeDrawing: NSView, NSViewToolTipOwner {
    var enabled = true {
        didSet { if !enabled { press = nil } }
    }
    var onSelect: (String) -> Void = { _ in }
    var onZoom: (CGFloat) -> Void = { _ in }
    private var source = [KnowledgeNode]()
    private var tree = CanvasTreeLayout()
    private var selection = "", token = 0, locate = 0
    private var path = Set<String>()
    private var origin = CGPoint.zero
    private var zoom: CGFloat = 1
    private var pendingFocus = false
    private var press: (point: CGPoint, origin: CGPoint, id: String?)?
    private var dragged = false
    private var viewport: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - 36)) }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func display(_ nodes: [KnowledgeNode], selection id: String, token next: Int, locate nonce: Int, scale: CGFloat) {
        let changed = source != nodes
        let focus = source.isEmpty || id != selection || token != next || nonce != locate
        guard changed || focus || scale != zoom else { return }
        if changed {
            let old = tree.frames[selection]
            source = nodes
            tree.update(nodes, selection: id)
            if !focus, let old, let current = tree.frames[selection] {
                origin.y += (old.minY - current.minY) * zoom
            }
        }
        selection = id
        token = next
        locate = nonce
        if focus {
            tree.reveal(id)
            pendingFocus = true
        }
        path = Set(tree.path(to: id))
        if let selected = tree.nodes[id] {
            setAccessibilityElement(true)
            setAccessibilityRole(.group)
            setAccessibilityLabel("知识画布，\(selected.kind)，\(selected.title)")
            setAccessibilityHelp("上下键选取节点，左右键切换层级，空格展开或收起分支。")
        }
        scaleTo(scale, at: CGPoint(x: viewport.midX, y: viewport.midY))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refresh()
    }

    private func scaleTo(_ target: CGFloat, at point: CGPoint) {
        let factor = target / zoom
        origin.x = point.x + (origin.x - point.x) * factor
        origin.y = point.y + (origin.y - point.y) * factor
        zoom = target
        refresh()
    }

    private func refresh() {
        let area = viewport
        guard !area.isEmpty else { return }
        if pendingFocus, let card = tree.frames[selection] ?? tree.visible.first.flatMap({ tree.frames[$0] }) {
            origin = CGPoint(x: area.midX - card.midX * zoom, y: area.midY - card.midY * zoom)
            pendingFocus = false
        }
        func clamp(_ proposed: CGFloat, span: CGFloat, total: CGFloat) -> CGFloat {
            let extra = span - total * zoom
            return extra >= 36 ? extra / 2 : min(18, max(extra - 18, proposed))
        }
        origin.x = clamp(origin.x, span: area.width, total: tree.extent.width)
        origin.y = clamp(origin.y, span: area.height, total: tree.extent.height)
        removeAllToolTips()
        for (_, rect) in cardsInView() { addToolTip(rect.intersection(bounds), owner: self, userData: nil) }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func screen(_ rect: CGRect) -> CGRect {
        CGRect(x: origin.x + rect.minX * zoom, y: origin.y + rect.minY * zoom,
               width: rect.width * zoom, height: rect.height * zoom)
    }

    private func cardsInView() -> [(String, CGRect)] {
        tree.visible.compactMap { id in
            guard let frame = tree.frames[id] else { return nil }
            let rect = screen(frame)
            return bounds.intersects(rect) ? (id, rect) : nil
        }
    }

    private func hit(_ point: CGPoint) -> String? {
        cardsInView().first(where: { $0.1.contains(point) })?.0
    }
    private func disclosure(_ id: String, _ point: CGPoint) -> Bool {
        guard tree.children[id] != nil, let frame = tree.frames[id] else { return false }
        let rect = screen(frame)
        return point.x >= rect.maxX - 43 * zoom && point.y <= rect.minY + 27 * zoom
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        guard let id = hit(point), let node = tree.nodes[id] else { return "" }
        if disclosure(id, point) { return tree.collapsed.contains(id) ? "展开分支" : "收起分支" }
        return node.title
    }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
        for (_, rect) in cardsInView() { addCursorRect(rect.intersection(bounds), cursor: .pointingHand) }
    }
    override func mouseDown(with event: NSEvent) {
        guard enabled else { return }
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        press = (p, origin, hit(p))
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = press else { return }
        let p = convert(event.locationInWindow, from: nil)
        let dx = p.x - start.point.x, dy = p.y - start.point.y
        guard dragged || hypot(dx, dy) >= 4 else { return }
        dragged = true
        NSCursor.closedHand.set()
        origin = CGPoint(x: start.origin.x + dx, y: start.origin.y + dy)
        refresh()
    }
    override func mouseUp(with event: NSEvent) {
        defer { press = nil; window?.invalidateCursorRects(for: self) }
        let p = convert(event.locationInWindow, from: nil)
        guard !dragged, let start = press, let id = start.id, id == hit(p),
              hypot(p.x - start.point.x, p.y - start.point.y) < 4 else { return }
        if disclosure(id, p) { fold(id) } else { onSelect(id) }
    }
    private func fold(_ id: String) {
        guard let old = tree.frames[id] else { return }
        tree.toggle(id)
        if let current = tree.frames[id] { origin.y += (old.minY - current.minY) * zoom }
        refresh()
        if tree.frames[selection] == nil { onSelect(id) }
    }
    override func scrollWheel(with event: NSEvent) {
        guard enabled else { return }
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 22
        if event.modifierFlags.contains(.command) {
            zoomAt(event, delta: event.scrollingDeltaY * unit * 0.005)
        } else {
            origin.x += event.scrollingDeltaX * unit
            origin.y += event.scrollingDeltaY * unit
            refresh()
        }
    }
    override func magnify(with event: NSEvent) { zoomAt(event, delta: event.magnification) }
    private func zoomAt(_ event: NSEvent, delta: CGFloat) {
        guard enabled else { return }
        scaleTo(min(1.65, max(0.55, zoom * (1 + delta))), at: convert(event.locationInWindow, from: nil))
        onZoom(zoom)
    }
    override func keyDown(with event: NSEvent) {
        guard enabled, let index = tree.visible.firstIndex(of: selection) else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 125 where index + 1 < tree.visible.count: onSelect(tree.visible[index + 1])
        case 126 where index > 0: onSelect(tree.visible[index - 1])
        case 123:
            if let parent = tree.nodes[selection]?.parent { onSelect(parent) }
        case 124:
            if let child = tree.children[selection]?.first { onSelect(child) }
        case 49 where tree.children[selection] != nil: fold(selection)
        default: super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let paper = dark ? NSColor(white: 0.116, alpha: 1) : NSColor(srgbRed: 0.973, green: 0.972, blue: 0.951, alpha: 1)
        let mint = dark ? NSColor(srgbRed: 0.48, green: 0.84, blue: 0.73, alpha: 1) : NSColor(srgbRed: 0.08, green: 0.39, blue: 0.33, alpha: 1)
        paper.setFill()
        dirtyRect.fill()
        let dots = NSBezierPath()
        for x in stride(from: origin.x.truncatingRemainder(dividingBy: 18), to: bounds.maxX, by: 18) {
            for y in stride(from: origin.y.truncatingRemainder(dividingBy: 18), to: bounds.maxY, by: 18) {
                dots.appendOval(in: CGRect(x: x, y: y, width: 1.4, height: 1.4))
            }
        }
        mint.withAlphaComponent(0.15).setFill()
        dots.fill()
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        var transform = AffineTransform()
        transform.translate(x: origin.x, y: origin.y)
        transform.scale(zoom)
        (transform as NSAffineTransform).concat()

        let normal = NSBezierPath(), active = NSBezierPath()
        for id in tree.visible {
            guard let parent = tree.nodes[id]?.parent, let a = tree.frames[parent], let b = tree.frames[id],
                  screen(a.union(b)).intersects(bounds) else { continue }
            let line = path.contains(id) ? active : normal
            let x = (a.maxX + b.minX) / 2
            let dy = b.midY - a.midY, arc = min(8, abs(dy) / 2) * (dy < 0 ? -1 : 1)
            line.move(to: CGPoint(x: a.maxX, y: a.midY))
            line.curve(to: CGPoint(x: x, y: a.midY + arc), controlPoint1: CGPoint(x: x - 4, y: a.midY), controlPoint2: CGPoint(x: x, y: a.midY))
            line.line(to: CGPoint(x: x, y: b.midY - arc))
            line.curve(to: CGPoint(x: b.minX, y: b.midY), controlPoint1: CGPoint(x: x, y: b.midY), controlPoint2: CGPoint(x: x + 4, y: b.midY))
        }
        mint.withAlphaComponent(0.32).setStroke()
        normal.lineWidth = 1.35
        normal.stroke()
        mint.setStroke()
        active.lineWidth = 2.2
        active.stroke()
        for (id, _) in cardsInView() {
            guard let node = tree.nodes[id], let rect = tree.frames[id] else { continue }
            let selected = id == selection
            let card = NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11)
            let base = dark ? NSColor(white: 0.17, alpha: 1) : NSColor.white
            let branch = base.blended(withFraction: node.parent == nil ? 0.15 : 0.065, of: mint) ?? base
            let green = NSColor(srgbRed: 0.09, green: 0.37, blue: 0.32, alpha: 1)
            (selected ? green : node.kind == "主题" || node.parent == nil ? branch : base).setFill()
            card.fill()
            (path.contains(id) ? mint : mint.withAlphaComponent(0.23)).setStroke()
            card.lineWidth = path.contains(id) ? 1.6 : 1
            card.stroke()
            let ink: NSColor = selected ? .white : .labelColor
            let tint: NSColor = selected ? .white.withAlphaComponent(0.85) : mint
            let label = node.kind == "问答" ? "第 \(node.turn) 轮" : node.kind
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: tint]
            (label as NSString).draw(at: CGPoint(x: rect.minX + 11, y: rect.minY + 7), withAttributes: attrs)
            if let count = tree.children[id]?.count {
                let text = "\(count)  " + (tree.collapsed.contains(id) ? "＋" : "−")
                let width = (text as NSString).size(withAttributes: attrs).width
                (text as NSString).draw(at: CGPoint(x: rect.maxX - width - 10, y: rect.minY + 7), withAttributes: attrs)
            }
            let titleBox = CGRect(x: rect.minX + 11, y: rect.minY + 26, width: rect.width - 22, height: 37)
            (node.title as NSString).draw(with: titleBox, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: ink])
        }
    }
}
