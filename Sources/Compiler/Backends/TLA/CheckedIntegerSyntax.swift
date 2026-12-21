/// Spelling shared by the compiler's arithmetic operators and its checking view.
enum CheckedIntegerSyntax {
    static func checkedIntegerLiteral(_ value: Int) -> String {
        let radix = 1_000_000_000
        guard value.magnitude > UInt(radix) else { return String(value) }
        let digits = Array(String(value.magnitude))
        var firstCount = (digits.count - 1) % 9 + 1
        // The renderer stops at the radix itself, so its leading chunk can have ten digits.
        if firstCount == 1, digits.starts(with: Array(String(radix))) {
            firstCount += 9
        }
        let negative = value < 0
        var result = (negative ? "-" : "") + String(digits[..<firstCount])
        for start in stride(from: firstCount, to: digits.count, by: 9) {
            let remainder = Int(String(digits[start..<(start + 9)]))!
            result = "(\(result) * \(radix) \(negative && remainder != 0 ? "-" : "+") \(remainder))"
        }
        return result
    }

    static func initialIntStatePredicate(named name: String) -> String {
        let small = "(\(name) >= \(checkedIntegerLiteral(Int(Int32.min))) /\\ \(name) <= \(checkedIntegerLiteral(Int(Int32.max))))"
        let allowed = "\(name) \\in \(checkedIntegerLiteral(.min))..\(checkedIntegerLiteral(.max))"
        return "(IF \(small) THEN TRUE ELSE \(allowed))"
    }
}
