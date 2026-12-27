import Foundation
@main struct Check {
    static func main() {
        let samples: [(String, [String])] = [
            ("第一句。“可以吗？！”可以。", ["第一句。","“可以吗？！”","可以。"]),
            ("# 结果\n- **提升** 3.14%。接着读。\n2. 再看 [报告](file:///a.pdf)。",["结果","提升 3.14%。","接着读。","2. 再看 报告。"]),
            ("See Fig. 2 at https://example.org/b?q=1. Check v1.2.3! Yes?",["See Fig. 2 at https://example.org/b?q=1.","Check v1.2.3!","Yes?"]),
            ("\n\n   ", []),
            ("```py\n  a = '你好。'\n```\n运行 `print('好。')`。完成。",["  a = '你好。'","运行 `print('好。')`。","完成。"]),
            ("Test e.g. Apple. Next.\r\n行二",["Test e.g. Apple.","Next.","行二"]),
            ("🇨🇳 你好！👩‍🎓👩‍🎓再见。", ["🇨🇳 你好！", "👩‍🎓👩‍🎓再见。"]),
            ("p = 0.05。$x_i > 1.0$。", ["p = 0.05。","$x_i > 1.0$。"])
        ]
        for (input, expected) in samples {
            let got = Segments.split(input)
            precondition(got == expected, "\(got) ≠ \(expected)")
        }
        print("Passed \(samples.count) segment tests")
    }
}
