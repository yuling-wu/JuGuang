import Foundation

enum Segments {
    // Preserve code lines, math, decimals, technical names, and inline code.
    static func split(_ text: String, literalText: Bool = false) -> [String] {
        var parts = [String]()
        var fence: String?
        for raw in text.split(whereSeparator: { $0.isNewline }) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let f = fence {
                if line.hasPrefix(f) { fence = nil }
                else { parts.append(String(raw)) }
                continue
            }
            if !literalText && (line.hasPrefix("```") || line.hasPrefix("~~~")) {
                fence = String(line.prefix(3)); continue
            }
            let plain = literalText ? line : line.replacingOccurrences(of: #"^\s*(?:#{1,6}|[-*+]|>)\s+"#, with:"", options:.regularExpression)
                .replacingOccurrences(of: #"\[([^\]]+)\]\((?:[^()\s]|\([^()]*\))+\)"#, with:"$1", options:.regularExpression)
                .replacingOccurrences(of: #"\*\*([^*\n]+)\*\*"#, with:"$1", options:.regularExpression)
            if !literalText && ["---","***","___"].contains(plain) { continue }
            let chars = Array(plain)
            var start = 0, i = 0, literal = false, math = false
            while i < chars.count {
                let c = chars[i]
                if c == "`" { literal.toggle() }
                if c == "$" && !literal { math.toggle() }
                var boundary = "。！？…".contains(c)
                let next: Character = i+1 < chars.count ? chars[i+1] : " "
                if ".!?".contains(c) && (next.isWhitespace || "”’\"')】」".contains(next)) {
                    boundary = true
                    if c == "." {
                        let prefix = String(chars[max(start,i-8)...i]).lowercased()
                        let word = prefix.split(separator:" ").last.map(String.init) ?? ""
                        if ["e.g.","i.e.","dr.","mr.","mrs.","fig.","eq.","vs.","prof.","al.","a.m.","p.m."].contains(word)
                            || (i - start <= 3 && chars[start..<i].allSatisfy({ $0.isNumber }))
                            || (word.count == 2 && word.first?.isLetter == true) { boundary = false }
                    }
                }
                i += 1
                if boundary && !literal && !math {
                    while i < chars.count && "。！？!?…’”\"'」』】）》)".contains(chars[i]) { i += 1 }
                    let chunk = String(chars[start..<i]).trimmingCharacters(in:.whitespaces)
                    if !chunk.isEmpty { parts.append(chunk) }
                    while i < chars.count && chars[i].isWhitespace { i += 1 }
                    start = i
                }
            }
            if start < chars.count { parts.append(String(chars[start...])) }
        }
        return parts
    }
}
