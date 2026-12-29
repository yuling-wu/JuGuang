import Foundation

@main struct CanvasOutlineTests {
    static func main() {
        func user(_ id: String, _ text: String) -> CanvasMessage { CanvasMessage(id:id,isUser:true,text:text) }
        func agent(_ id: String, _ text: String) -> CanvasMessage { CanvasMessage(id:id,isUser:false,text:text) }
        func build(_ messages: [CanvasMessage]) -> [KnowledgeNode] {
            let tree = KnowledgeTree.build(title:"问答整理",messages:messages)
            var seen = Set<String>()
            for n in tree {
                if let parent = n.parent { precondition(seen.contains(parent)) }
                else { precondition(n.id == "root") }
                precondition(!n.title.isEmpty && !n.body.isEmpty && seen.insert(n.id).inserted)
            }
            return tree
        }
        precondition(build([user("","  ")]).isEmpty)
        let urls = build([user("a",#"看看https\://github.com/owner/Alpha能适配吗"#),
                          user("b","看看 https://github.com/owner/Beta 能适配吗")])
        precondition(urls.first { $0.kind == "主题" }?.title == "看看 Alpha 能适配吗")
        precondition(urls.filter { $0.kind == "主题" }.count == 2)
        let answer = """
        报告里有两种解释。
        ## 观察结果
        尚无显著差异。p = 0.18。
        ~~~python
        # 代码注释
        print("## 并非标题")
        ~~~
        **待验证**
        需要复现。
        """
        let input = [
            user("a","阅读尺在哪里？"),agent("b","从菜单打开。"),
            user("c","W2 训练了多少轮？"),agent("d",answer),
            user("e","怎么调整阅读尺？"),agent("f","选择宽度。"),
            user("g","继续"),agent("h","更新完成。"),
            user("i","W2 数据是完整遍历吗？")
        ]
        let tree = build(input)
        precondition(tree == build(input))
        let topics = tree.filter { $0.kind == "主题" }
        let turns = tree.filter { $0.kind == "问答" }
        let sections = tree.filter { $0.kind == "小节" }
        precondition(topics.count == 2 && turns.count == 5)
        precondition(turns.map(\.turn) == [1,2,3,4,5])
        precondition(turns.map(\.parent) == [0,1,0,0,1].map { topics[$0].id })
        precondition(sections.map(\.title) == ["观察结果","待验证"])
        precondition(sections.first?.body.contains("# 代码注释") == true)
        precondition(turns[1].body.contains(answer))
        let question = "哪些证据能区分这些解释？"
        let prompt = KnowledgeTree.prompt(for:sections[1],question:question)
        precondition(prompt.contains("> 需要复现。") && prompt.hasSuffix(question))
        let shifted = [user("0","苹果价格")] + input + [user("j",prompt),agent("k","可以增加一组对照。")]
        let expanded = build(shifted)
        precondition(Set(tree.map(\.id)).isSubset(of:Set(expanded.map(\.id))))
        let follow = expanded.last!
        precondition(follow.body.contains(question) && !follow.body.contains("摘录"))
        precondition(follow.parent == topics[1].id)
        let prompt2 = KnowledgeTree.prompt(for:follow,question:"  ")
        precondition(prompt2.hasSuffix("追问：") && !prompt2.contains("需要复现。"))
        precondition(build(shifted + [user("q",prompt2)]).last?.parent == topics[1].id)
        let code = build([user("a","~~~sh\npwd\n~~~"),agent("b","let x = 2"),user("a","只问不答")])
        precondition(!code.contains { $0.title.contains("pwd") || $0.title.contains("let x") })
        let long = build([agent("1",String(repeating:"答复。\n",count:5000))])
        precondition(KnowledgeTree.prompt(for:long.last!,question:"再看").count < 1500)
        precondition(long.last!.body.count > 15000)
        let sample = (0..<300).flatMap { i in
            [user("u\(i)","W\(i%10) 参数如何变化？"),agent("a\(i)",answer)]
        }
        let start = Date()
        let result = build(sample)
        precondition(result.filter { $0.kind == "主题" }.count == 10)
        precondition(result.filter { $0.kind == "问答" }.count == 300)
        print("Knowledge tree checks passed, \(result.count) nodes in \(Date().timeIntervalSince(start)) s")
    }
}
