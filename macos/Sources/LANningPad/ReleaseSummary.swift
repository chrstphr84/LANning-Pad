import Foundation

/// A few lines for the update prompt, from a release's Markdown notes (the CHANGELOG section):
/// the first "Added" items, shortened to their lead phrase, then one line for everything else.
/// The full notes stay one click away under Release Notes.
enum ReleaseSummary {
    static func text(_ notes: String, maxItems: Int = 3) -> String {
        var sections: [String: [String]] = [:]
        var current = ""
        for raw in notes.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                current = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces).lowercased()
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                sections[current, default: []].append(String(line.dropFirst(2)))
            }
        }
        let added = sections["added"] ?? []
        let others = sections.filter { $0.key != "added" }.values.reduce(0) { $0 + $1.count }
        guard !added.isEmpty || others > 0 else { return "" }

        var lines = added.prefix(maxItems).map { "• " + headline($0) }
        let more = added.count - lines.count
        if more > 0 || others > 0 {
            lines.append(lines.isEmpty ? "Bug fixes and improvements." : "Plus more improvements and bug fixes.")
        }
        return lines.joined(separator: "\n")
    }

    /// "History: once the pad has gone…" → "History". Cut at the first colon or sentence end,
    /// then at a word boundary if it's still long.
    static func headline(_ item: String, limit: Int = 60) -> String {
        // A bold lead ("**Check for Updates…** in the menu…") is the item's name; use just that.
        if item.hasPrefix("**"), let end = item.dropFirst(2).range(of: "**") {
            let name = item[item.index(item.startIndex, offsetBy: 2)..<end.lowerBound]
            if name.count >= 2 { return String(name) }
        }
        var s = item.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        for stop in [": ", ". ", "; "] {
            if let r = s.range(of: stop) { s = String(s[..<r.lowerBound]) }
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " .:;"))
        if s.count > limit {
            let cut = s.prefix(limit)
            s = (cut.range(of: " ", options: .backwards).map { String(cut[..<$0.lowerBound]) } ?? String(cut))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,(")) + "…"
        }
        return s
    }
}
