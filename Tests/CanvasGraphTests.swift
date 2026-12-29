import AppKit

@main struct CanvasGraphTests {
    @MainActor static func main() {
        func node(_ id: String, _ parent: String?, _ kind: String) -> KnowledgeNode {
            KnowledgeNode(id: id, parent: parent, title: id, body: "", kind: kind, turn: 0)
        }
        let root = node("root", nil, "对话")
        let a = node("a", "root", "主题"), b = node("b", "root", "主题")
        let first = node("aa", "a", "问答"), second = node("ab", "a", "问答")
        let section = node("aaa", "aa", "小节")
        let source = [root, a, first, second, section, b]
        var tree = CanvasTreeLayout()
        tree.update(source, selection: "aa")
        precondition(tree.visible == ["root","a","aa","ab","b"])
        precondition(tree.frames["a"]!.midY == (tree.frames["aa"]!.midY + tree.frames["ab"]!.midY) / 2)
        precondition(tree.frames["aaa"] == nil)
        tree.reveal("aaa")
        precondition(tree.path(to:"aaa") == ["root","a","aa","aaa"])
        precondition(tree.visible == ["root","a","aa","aaa","ab","b"])
        for (id, rect) in tree.frames {
            precondition(rect.minX >= 0 && rect.minY >= 0)
            precondition(rect.maxX <= tree.extent.width && rect.maxY <= tree.extent.height)
            for (other, frame) in tree.frames where other != id { precondition(!rect.intersects(frame)) }
        }
        tree.toggle("a")
        precondition(tree.visible == ["root","a","b"])
        tree.update(source + [node("ba", "b", "问答")], selection:"b")
        precondition(tree.visible == ["root","a","b","ba"])
        tree.toggle("root")
        precondition(tree.visible == ["root"])
        tree.reveal("aaa")
        precondition(tree.frames["aaa"] != nil)

        var many = [root]
        for i in 0..<1000 {
            many.append(node("T\(i)", "root", "主题"))
            many.append(node("Q\(i)", "T\(i)", "问答"))
            many.append(node("S\(i)", "Q\(i)", "小节"))
        }
        tree = CanvasTreeLayout()
        tree.update(many, selection:"S999")
        precondition(tree.frames.count == 1003 && tree.frames["S999"] != nil)
        tree.reveal("S1")
        precondition(tree.frames["S1"] != nil && tree.frames["S999"] != nil)
        tree.update([], selection: "")
        precondition(tree.frames.isEmpty && tree.extent == .zero)
        mouseChecks([root, a, first])
        print("Passed knowledge graph layout, selection, mouse and 3,001-node traversal")
    }

    // Deliver synthetic events directly to a detached AppKit view.
    @MainActor private static func mouseChecks(_ nodes: [KnowledgeNode]) {
        let view = TreeDrawing(frame: CGRect(x:0, y:0, width:640, height:400))
        var selected = [String]()
        view.onSelect = { selected.append($0) }
        view.display(nodes, selection:"root", token:0, locate:0, scale:1)
        func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            let point = view.convert(CGPoint(x:x, y:y), to:nil)
            return NSEvent.mouseEvent(with:type, location:point, modifierFlags:[], timestamp:0,
                windowNumber:0, context:nil, eventNumber:0, clickCount:1, pressure:1)!
        }
        func click(_ x: CGFloat, _ y: CGFloat) {
            view.mouseDown(with:event(.leftMouseDown, x, y))
            view.mouseUp(with:event(.leftMouseUp, x, y))
        }
        click(320, 182)
        precondition(selected == ["a"])
        view.mouseDown(with:event(.leftMouseDown, 320, 182))
        view.mouseDragged(with:event(.leftMouseDragged, 480, 187))
        view.mouseUp(with:event(.leftMouseUp, 320, 182))
        precondition(selected.count == 1)
        click(375, 157) // Collapse the topic; next click hits empty space.
        click(500, 182)
        precondition(selected.count == 1)
        view.display(nodes, selection:"aa", token:1, locate:0, scale:1)
        click(500, 182)
        precondition(selected == ["a", "aa"])
    }
}
