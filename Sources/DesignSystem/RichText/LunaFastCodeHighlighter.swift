import Foundation
import SwiftUI

// MARK: - 无依赖纯 Swift 极速单趟词法代码着色器（零 JS 运行时，单块 <0.1ms，后台预编译安全）

public enum LunaFastCodeHighlighter {
    /// 超长代码超过 16,000 字符时跳过着色，避免超大代码块在后台消耗多余内存。
    public static let maxHighlightCharacters = 16_000

    private static let swiftKeywords: Set<String> = [
        "import", "struct", "class", "enum", "actor", "protocol", "extension", "func", "init", "deinit",
        "let", "var", "if", "else", "guard", "switch", "case", "default", "for", "in", "while", "repeat",
        "return", "throw", "throws", "rethrows", "try", "catch", "do", "break", "continue", "defer",
        "public", "private", "fileprivate", "internal", "open", "static", "final", "override", "mutating",
        "nonisolated", "async", "await", "some", "any", "where", "as", "is", "nil", "true", "false",
        "self", "Self", "super", "typealias", "associatedtype", "weak", "unowned", "inout"
    ]

    private static let jsKeywords: Set<String> = [
        "import", "export", "from", "default", "const", "let", "var", "function", "return", "if", "else",
        "switch", "case", "break", "continue", "for", "while", "do", "try", "catch", "finally", "throw",
        "new", "class", "extends", "super", "this", "typeof", "instanceof", "in", "of", "async", "await",
        "true", "false", "null", "undefined", "interface", "type", "enum", "implements", "readonly",
        "public", "private", "protected", "as"
    ]

    private static let pythonKeywords: Set<String> = [
        "import", "from", "as", "def", "class", "return", "yield", "if", "elif", "else", "for", "in",
        "while", "break", "continue", "pass", "try", "except", "finally", "raise", "with", "lambda",
        "and", "or", "not", "is", "None", "True", "False", "async", "await", "global", "nonlocal", "del"
    ]

    private static let shellKeywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "case", "esac", "function",
        "return", "exit", "local", "export", "unset", "readonly", "echo", "cd", "set", "true", "false"
    ]

    private static let sqlKeywords: Set<String> = [
        "SELECT", "FROM", "WHERE", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "ON", "GROUP", "BY",
        "ORDER", "ASC", "DESC", "LIMIT", "OFFSET", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE",
        "CREATE", "TABLE", "ALTER", "DROP", "INDEX", "AS", "AND", "OR", "NOT", "NULL", "IS", "IN",
        "EXISTS", "DISTINCT", "HAVING", "UNION", "ALL", "CASE", "WHEN", "THEN", "ELSE", "END", "COUNT"
    ]

    private static let goRustKeywords: Set<String> = [
        "package", "import", "func", "fn", "struct", "enum", "trait", "impl", "type", "interface", "map",
        "chan", "go", "defer", "select", "let", "mut", "var", "const", "pub", "use", "mod", "match",
        "if", "else", "for", "in", "while", "loop", "break", "continue", "return", "true", "false", "nil",
        "async", "await", "where", "self", "Self", "unsafe", "ref"
    ]

    private enum LanguageFamily {
        case swift, js, python, shell, json, sql, yaml, goRust, generic

        init(raw: String) {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "swift": self = .swift
            case "js", "javascript", "ts", "typescript", "jsx", "tsx": self = .js
            case "py", "python", "python3": self = .python
            case "sh", "bash", "zsh", "shell": self = .shell
            case "json", "jsonc": self = .json
            case "sql", "sqlite", "postgres", "mysql": self = .sql
            case "yaml", "yml": self = .yaml
            case "go", "golang", "rs", "rust": self = .goRust
            default: self = .generic
            }
        }

        var supportsHashComment: Bool {
            switch self { case .python, .shell, .yaml: return true; default: return false }
        }

        var supportsSlashComment: Bool {
            switch self { case .swift, .js, .goRust, .json, .generic: return true; default: return false }
        }

        var supportsDashComment: Bool {
            self == .sql
        }

        func isKeyword(_ word: String) -> Bool {
            switch self {
            case .swift: return swiftKeywords.contains(word)
            case .js: return jsKeywords.contains(word)
            case .python: return pythonKeywords.contains(word)
            case .shell: return shellKeywords.contains(word)
            case .json: return word == "true" || word == "false" || word == "null"
            case .sql: return sqlKeywords.contains(word.uppercased())
            case .yaml: return word == "true" || word == "false" || word == "null"
            case .goRust: return goRustKeywords.contains(word)
            case .generic: return swiftKeywords.contains(word) || jsKeywords.contains(word)
            }
        }
    }

    // 自适应语义色（浅色/暗黑模式均有良好对比度）
    private static let keywordColor = Color.purple
    private static let stringColor = Color.red.opacity(0.88)
    private static let commentColor = Color.secondary
    private static let numberColor = Color.blue
    private static let typeColor = Color.teal

    public nonisolated static func highlight(_ code: String, language: String) -> AttributedString {
        var result = AttributedString(code)
        guard !code.isEmpty, code.count <= maxHighlightCharacters else { return result }

        let family = LanguageFamily(raw: language)
        let chars = Array(code.unicodeScalars)
        let n = chars.count
        var scalarOffsets: [String.Index] = []
        scalarOffsets.reserveCapacity(n + 1)
        var cur = code.startIndex
        while cur < code.endIndex {
            scalarOffsets.append(cur)
            cur = code.unicodeScalars.index(after: cur)
        }
        scalarOffsets.append(code.endIndex)

        func applyColor(_ startIdx: Int, _ endIdx: Int, color: Color, bold: Bool = false) {
            guard startIdx < endIdx, endIdx <= n else { return }
            let sLower = scalarOffsets[startIdx]
            let sUpper = scalarOffsets[endIdx]
            guard let aLower = AttributedString.Index(sLower, within: result),
                  let aUpper = AttributedString.Index(sUpper, within: result) else { return }
            result[aLower..<aUpper].foregroundColor = color
            if bold {
                result[aLower..<aUpper].inlinePresentationIntent = .stronglyEmphasized
            }
        }

        func isIdentStart(_ u: UnicodeScalar) -> Bool {
            (u >= "a" && u <= "z") || (u >= "A" && u <= "Z") || u == "_" || u == "@"
        }

        func isIdentPart(_ u: UnicodeScalar) -> Bool {
            isIdentStart(u) || (u >= "0" && u <= "9")
        }

        func isDigit(_ u: UnicodeScalar) -> Bool {
            u >= "0" && u <= "9"
        }

        var i = 0
        while i < n {
            let c = chars[i]

            // 1. 单行/多行注释
            if family.supportsSlashComment, c == "/", i + 1 < n {
                if chars[i + 1] == "/" {
                    let start = i
                    i += 2
                    while i < n && chars[i] != "\n" { i += 1 }
                    applyColor(start, i, color: commentColor)
                    continue
                } else if chars[i + 1] == "*" {
                    let start = i
                    i += 2
                    while i + 1 < n && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i = min(n, i + 2)
                    applyColor(start, i, color: commentColor)
                    continue
                }
            }
            if family.supportsHashComment, c == "#" {
                let start = i
                i += 1
                while i < n && chars[i] != "\n" { i += 1 }
                applyColor(start, i, color: commentColor)
                continue
            }
            if family.supportsDashComment, c == "-", i + 1 < n, chars[i + 1] == "-" {
                let start = i
                i += 2
                while i < n && chars[i] != "\n" { i += 1 }
                applyColor(start, i, color: commentColor)
                continue
            }

            // 2. 字符串字面量（" / ' / `）
            if c == "\"" || c == "'" || (family == .js && c == "`") {
                let quote = c
                let start = i
                i += 1
                while i < n {
                    if chars[i] == "\\" {
                        i = min(n, i + 2)
                        continue
                    }
                    if chars[i] == quote {
                        i += 1
                        break
                    }
                    if chars[i] == "\n" && quote != "`" {
                        break
                    }
                    i += 1
                }
                // JSON key 区分着色（后跟冒号）
                if family == .json, quote == "\"" {
                    var peek = i
                    while peek < n && (chars[peek] == " " || chars[peek] == "\t") { peek += 1 }
                    if peek < n && chars[peek] == ":" {
                        applyColor(start, i, color: typeColor)
                        continue
                    }
                }
                applyColor(start, i, color: stringColor)
                continue
            }

            // 3. 数字字面量
            if isDigit(c) && (i == 0 || !isIdentPart(chars[i - 1])) {
                let start = i
                i += 1
                while i < n && (isDigit(chars[i]) || chars[i] == "." || chars[i] == "_" || chars[i] == "x" || chars[i] == "X" || (chars[i] >= "a" && chars[i] <= "f") || (chars[i] >= "A" && chars[i] <= "F")) {
                    i += 1
                }
                applyColor(start, i, color: numberColor)
                continue
            }

            // 4. 标识符 / 关键字 / 类型名 / 属性注解
            if isIdentStart(c) {
                let start = i
                i += 1
                while i < n && isIdentPart(chars[i]) { i += 1 }
                let word = String(code[scalarOffsets[start]..<scalarOffsets[i]])
                if word.hasPrefix("@") && family == .swift {
                    applyColor(start, i, color: keywordColor)
                } else if family.isKeyword(word) {
                    applyColor(start, i, color: keywordColor, bold: true)
                } else if let first = word.unicodeScalars.first, first >= "A" && first <= "Z", word.count >= 2, family != .sql {
                    applyColor(start, i, color: typeColor)
                }
                continue
            }

            i += 1
        }

        return result
    }
}
