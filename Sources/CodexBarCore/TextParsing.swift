import Foundation

public enum TextParsing {
    /// Removes ANSI escape sequences so regex parsing works on colored terminal output.
    public static func stripANSICodes(_ text: String) -> String {
        // CSI sequences: ESC [ ... ending in 0x40–0x7E. A capture cut off mid-sequence ends in a dangling ESC,
        // `ESC [` or unterminated parameters; drop that tail too so it never reaches a scraped value.
        let pattern = #"\u001B\[[0-?]*[ -/]*[@-~]|\u001B\[?[0-?]*[ -/]*\z"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    public static func firstNumber(pattern: String, text: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 2,
              let raw = Self.matchedText(match.range(at: 1), in: text) else { return nil }
        return Self.parseNumber(raw)
    }

    private static func parseNumber(_ raw: String) -> Double? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "\u{00A0}", with: "")
        text = text.replacingOccurrences(of: "\u{202F}", with: "")
        text = text.replacingOccurrences(of: " ", with: "")

        let hasComma = text.contains(",")
        let hasDot = text.contains(".")

        if hasComma, hasDot {
            if let lastComma = text.lastIndex(of: ","), let lastDot = text.lastIndex(of: ".") {
                if lastComma > lastDot {
                    text = text.replacingOccurrences(of: ".", with: "")
                    text = text.replacingOccurrences(of: ",", with: ".")
                } else {
                    text = text.replacingOccurrences(of: ",", with: "")
                }
            }
        } else if hasComma {
            if text.range(of: #"^\d{1,3}(,\d{3})+$"#, options: .regularExpression) != nil {
                text = text.replacingOccurrences(of: ",", with: "")
            } else {
                text = text.replacingOccurrences(of: ",", with: ".")
            }
        } else if hasDot {
            if text.range(of: #"^\d{1,3}(\.\d{3})+$"#, options: .regularExpression) != nil {
                text = text.replacingOccurrences(of: ".", with: "")
            }
        }

        return Double(text)
    }

    public static func firstInt(pattern: String, text: String) -> Int? {
        guard let v = firstNumber(pattern: pattern, text: text) else { return nil }
        return Int(v)
    }

    public static func firstLine(matching pattern: String, text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        return Self.matchedText(match.range(at: 0), in: text)
    }

    /// Reads `N% left` from a complete whole number only, never the `500` of `1500%` or the `5` of `12.5%`.
    public static func percentLeft(fromLine line: String) -> Int? {
        guard let pct = firstInt(pattern: #"(?<![0-9.,])([0-9]{1,3})%\s+left"#, text: line) else { return nil }
        return pct
    }

    public static func resetString(fromLine line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"(\()?resets?\s+(.+)"#, options: [.caseInsensitive])
        else {
            return nil
        }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, options: [], range: range),
              match.numberOfRanges >= 3,
              let text = Self.matchedText(match.range(at: 2), in: line)
        else {
            return nil
        }
        // Return the tail text only (drop the "resets" prefix and a bordered card's padding and right border).
        let tail = self.textBeforeBoxBorder(text)
        // A "(resets …" cut off before its ")" is incomplete: a truncated or wrapped "(resets 12:03 on 15 Dec)"
        // would otherwise resolve as today's 12:03.
        if match.range(at: 1).location != NSNotFound, !tail.contains(")") {
            return nil
        }
        return tail.isEmpty ? nil : tail
    }

    /// The text a regex match range covers, read by UTF-16 offset. `Range(_:in:)` returns nil on Linux when either
    /// end falls inside a grapheme cluster, such as between the `\r` and `\n` of a CRLF line ending, while Darwin
    /// returns the text; reading offsets gives both platforms the same result.
    static func matchedText(_ range: NSRange, in text: String) -> String? {
        guard range.location != NSNotFound else { return nil }
        let utf16 = text.utf16
        guard let lower = utf16.index(utf16.startIndex, offsetBy: range.location, limitedBy: utf16.endIndex),
              let upper = utf16.index(lower, offsetBy: range.length, limitedBy: utf16.endIndex)
        else { return nil }
        return String(utf16[lower..<upper])
    }

    /// Cuts `text` at its first box-drawing character (U+2500–U+257F, such as a card's `│` border) and trims the
    /// surrounding whitespace. Values scraped from a TUI card never contain box-drawing characters, so a bordered
    /// row and its unbordered equivalent yield the same value. Block elements such as `█` and `░` are kept.
    public static func textBeforeBoxBorder(_ text: String) -> String {
        let value = text.unicodeScalars.prefix { !(0x2500...0x257F).contains($0.value) }
        return String(String.UnicodeScalarView(value)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
