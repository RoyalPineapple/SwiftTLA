import Foundation

extension ConfiguredInt64 {
    /// Decode the configured view used by mathematical source checks. The actual
    /// helper block has to match before any of its callers can change meaning.
    package static func checkingModuleView(_ text: String) throws -> String {
        try checkingModuleComponents(text).view
    }

    package static func checkingModuleComponents(_ text: String) throws -> (wire: Self?, view: String) {
        guard isDeclared(in: text) else { return (nil, text) }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let markers = lines.dropFirst().prefix(while: { $0.hasPrefix("\\*") })
            .indices.filter { lines[$0] == Substring(declaration) }
        guard markers.count == 1, let marker = markers.first else { throw invalidCheckingView() }
        lines.remove(at: marker)
        let mathSuffix = "Math == INSTANCE Integers"
        let prefixes = lines.compactMap { line -> String? in
            guard line.hasPrefix("LOCAL "), line.hasSuffix(mathSuffix) else { return nil }
            let prefix = String(line.dropFirst("LOCAL ".count).dropLast(mathSuffix.count))
            return prefix.isEmpty ? nil : prefix
        }
        let body = lines.joined(separator: "\n")
        let helpers = prefixes.map(ConfiguredInt64.init(prefix:)).filter {
            body.components(separatedBy: $0.definitions).count == 2
        }
        guard helpers.count == 1, let wire = helpers.first,
              let definitions = body.range(of: wire.definitions) else { throw invalidCheckingView() }
        let start = body[..<definitions.lowerBound].utf8.count
        guard try ViewToken.scan(Array(body.utf8)).contains(where: { $0.start == start && $0.text == "LOCAL" }) else {
            throw invalidCheckingView()
        }
        var fragment = body
        fragment.removeSubrange(definitions)
        return (wire, try wire.checkingView(fragment))
    }

    /// Decode only calls to this instance's names and explicitly tagged literal
    /// operands. Text outside those spans, including quotations, stays intact.
    package func checkingView(_ text: String) throws -> String {
        let bytes = Array(text.utf8)
        let tokens = try ViewToken.scan(bytes)
        let brackets: [String: String] = ["(": ")", "[": "]", "{": "}", "<<": ">>"]
        let closes = Set(brackets.values)
        var opens: [ViewGroup] = []
        var groups: [Int: ViewGroup] = [:]
        for (i, token) in tokens.enumerated() {
            if let closing = brackets[token.text] {
                opens.append(.init(start: i, closing: closing))
            } else if closes.contains(token.text) {
                guard var group = opens.popLast(), group.closing == token.text else {
                    throw Self.invalidCheckingView()
                }
                group.end = i
                groups[group.start] = group
            } else if token.text == ",", !opens.isEmpty {
                opens[opens.count - 1].commas.append(i)
            }
        }
        guard opens.isEmpty else { throw Self.invalidCheckingView() }

        let comparisons = [add: "+", less: "<", lessEqual: "<=", greater: ">", greaterEqual: ">="]
        let marker = "\"\(Self.tag)\""
        var replacements: [Int: (end: Int, text: String)] = [:]
        var tags: Set<Int> = []

        func render(_ indices: Range<Int>, bytes sourceRange: Range<Int>) throws -> String {
            var result = ""
            var i = indices.lowerBound
            var cursor = sourceRange.lowerBound
            while i < indices.upperBound {
                if let replacement = replacements[i] {
                    guard replacement.end < indices.upperBound else { throw Self.invalidCheckingView() }
                    result += String(decoding: bytes[cursor..<tokens[i].start], as: UTF8.self)
                    result += replacement.text
                    cursor = tokens[replacement.end].end
                    i = replacement.end + 1
                } else {
                    i += 1
                }
            }
            return result + String(decoding: bytes[cursor..<sourceRange.upperBound], as: UTF8.self)
        }

        for i in tokens.indices.reversed() {
            let token = tokens[i].text
            if token == "<<" && i + 1 < tokens.count && tokens[i + 1].text == marker {
                guard let group = groups[i] else { throw Self.invalidCheckingView() }
                let fields = group.fields
                guard fields.count == 5, fields[0].count == 1 else { throw Self.invalidCheckingView() }
                let numbers = fields.dropFirst().compactMap { field -> Int? in
                    let spelling = tokens[field].map(\.text)
                    if spelling.count == 1, let n = Int(spelling[0]), String(n) == spelling[0] { return n }
                    if spelling.count == 2, spelling[0] == "-", let n = Int("-" + spelling[1]),
                       n < 0, String(n.magnitude) == spelling[1], tokens[field.lowerBound].end == tokens[field.lowerBound + 1].start {
                        return n
                    }
                    return nil
                }
                guard let value = Self.checkedLiteralValue(numbers) else { throw Self.invalidCheckingView() }
                replacements[i] = (group.end, StraightLineRenderedActionCheck.checkedIntegerLiteral(value))
                tags.insert(i + 1)
            } else if comparisons[token] != nil || token == canAdd || token == inRange {
                guard let group = groups[i + 1], tokens[i + 1].text == "(" else {
                    throw Self.invalidCheckingView()
                }
                let fields = group.fields
                guard fields.count == (token == inRange ? 1 : 2),
                      fields.allSatisfy({ !$0.isEmpty }) else { throw Self.invalidCheckingView() }
                let operands = try fields.map { field in
                    try render(field, bytes: tokens[field.lowerBound].start..<tokens[field.upperBound - 1].end)
                }
                let lhs = operands[0]
                let replacement: String
                if token == inRange {
                    replacement = StraightLineRenderedActionCheck.initialIntStatePredicate(named: lhs)
                } else if let op = comparisons[token] {
                    replacement = "(\(lhs) \(op) \(operands[1]))"
                } else {
                    replacement = Self.mathematicalAdditionGuard(lhs, operands[1])
                }
                replacements[i] = (group.end, replacement)
            }
        }
        guard tokens.indices.allSatisfy({ tokens[$0].text != marker || tags.contains($0) }) else {
            throw Self.invalidCheckingView()
        }
        return try render(tokens.indices, bytes: 0..<bytes.count)
    }

    package static func checkedLiteralValue(_ limbs: [Int]) -> Int? {
        guard limbs.count == 4, let high = Int16(exactly: limbs[0]),
              let first = UInt16(exactly: limbs[1]), let second = UInt16(exactly: limbs[2]),
              let low = UInt16(exactly: limbs[3]) else { return nil }
        let bits = UInt64(UInt16(bitPattern: high)) << 48 | UInt64(first) << 32
            | UInt64(second) << 16 | UInt64(low)
        return Int(exactly: Int64(bitPattern: bits))
    }

    private static func mathematicalAdditionGuard(_ lhs: String, _ rhs: String) -> String {
        let low = StraightLineRenderedActionCheck.checkedIntegerLiteral(.min)
        let high = StraightLineRenderedActionCheck.checkedIntegerLiteral(.max)
        let small = "(\(lhs) >= -1000000000 /\\ \(lhs) <= 1000000000 /\\ \(rhs) >= -1000000000 /\\ \(rhs) <= 1000000000)"
        let exact = "(IF \(rhs) > 0 THEN \(lhs) <= \(high) - (\(rhs)) ELSE IF \(rhs) < 0 THEN \(lhs) >= \(low) - (\(rhs)) ELSE TRUE)"
        return "(IF \(small) THEN TRUE ELSE \(exact))"
    }

    private static func invalidCheckingView() -> CompilationDiagnostic {
        CompiledValueType.diagnostic("rendering.configuredInt64",
            "expected canonical configured integer literals and calls with a matching emitted helper definition")
    }
}

private struct ViewGroup {
    let start: Int
    let closing: String
    var end = 0
    var commas: [Int] = []

    var fields: [Range<Int>] {
        zip([start] + commas, commas + [end]).map { lower, upper in (lower + 1)..<upper }
    }
}

private struct ViewToken {
    let start: Int
    let end: Int
    let text: String

    static func scan(_ bytes: [UInt8]) throws -> [Self] {
        func identifier(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte)
                || (48...57).contains(byte) || byte == 95
        }
        func pair(_ i: Int, _ a: UInt8, _ b: UInt8) -> Bool {
            i + 1 < bytes.count && bytes[i] == a && bytes[i + 1] == b
        }
        var result: [Self] = []
        var i = 0
        while i < bytes.count {
            let start = i
            switch bytes[i] {
            case 9...13, 32:
                i += 1
                continue
            case 92 where pair(i, 92, 42): // Line comment.
                while i < bytes.count, bytes[i] != 10 { i += 1 }
                continue
            case 40 where pair(i, 40, 42): // Block comments nest in TLA+.
                i += 2
                var depth = 1
                while i < bytes.count, depth > 0 {
                    if pair(i, 40, 42) { depth += 1; i += 2 }
                    else if pair(i, 42, 41) { depth -= 1; i += 2 }
                    else { i += 1 }
                }
                guard depth == 0 else { throw invalidToken() }
                continue
            case 34:
                i += 1
                while i < bytes.count, bytes[i] != 34 {
                    i += bytes[i] == 92 ? 2 : 1
                }
                guard i < bytes.count else { throw invalidToken() }
                i += 1
            case 60 where pair(i, 60, 60), 62 where pair(i, 62, 62):
                i += 2
            case let byte where identifier(byte):
                repeat { i += 1 } while i < bytes.count && identifier(bytes[i])
            default:
                i += 1
            }
            result.append(.init(start: start, end: i, text: String(decoding: bytes[start..<i], as: UTF8.self)))
        }
        return result
    }

    private static func invalidToken() -> CompilationDiagnostic {
        CompiledValueType.diagnostic("rendering.configuredInt64", "invalid configured integer checking view token")
    }
}
