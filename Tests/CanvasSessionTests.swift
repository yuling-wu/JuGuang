import Foundation

@main struct CanvasSessionTests {
    static func main() {
        let model = CanvasSession()
        func snap(_ id: String, _ add:Bool = false) -> CanvasSnapshot {
            var messages = [CanvasMessage(id:"one",isUser:true,text:"如何比较两组实验？"),
                            CanvasMessage(id:"two",isUser:false,text:"先确认样本来自独立重复。")]
            if add { messages.append(CanvasMessage(id:"three",isUser:true,text:"需要多少个种子？")) }
            return CanvasSnapshot(route:CanvasRoute(id:id,title:id),messages:messages,
                                  nodes:KnowledgeTree.build(title:id,messages:messages))
        }
        let one = snap("source")
        model.update(one)
        let original = model.selection
        precondition(model.selected?.kind == "问答" && model.question.isEmpty)
        model.question = "请解释这个判断"
        precondition(model.prompt.contains("来自独立重复") && model.prompt.contains("请解释这个判断"))
        model.select("root")
        precondition(model.question.isEmpty)
        model.search = "独立重复"
        model.find(1)
        precondition(model.results.contains(model.selection))
        model.select(original)
        model.update(snap("source",true))
        precondition(model.selection == original && model.question == "请解释这个判断")
        model.update(snap("other"))
        precondition(model.question.isEmpty && model.search.isEmpty)
        model.question = "别的草稿"
        model.update(one)
        precondition(model.question == "请解释这个判断")
        model.stop(clear:true)
        model.update(one)
        precondition(model.question.isEmpty)
        precondition(!CanvasComposer.isBlank(nil,placeholder:true))
        precondition(!CanvasComposer.isBlank("用户在输入",placeholder:true))
        precondition(!CanvasComposer.isBlank(" ",placeholder:true))
        precondition(!CanvasComposer.isBlank("\n",placeholder:false))
        precondition(CanvasComposer.isBlank("\n",placeholder:true))
        precondition(CanvasComposer.isBlank("",placeholder:false))
        let sample = CanvasComposer.key("## 测试里用了三个随机种子，请问够吗？")
        precondition(CanvasComposer.matches("测试里用了三个随机种子",in:sample))
        precondition(!CanvasComposer.matches("测试里用了十个随机种子",in:sample))
        precondition(!CanvasComposer.matches("测试",in:sample))
        print("Passed session switching, draft isolation, search and composer guards")
    }
}
