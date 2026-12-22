import TLAPlusSyntax
import TLAPlusSyntaxBuilder

extension ConfiguredInteger {
    /// Operators applied through the local Integers instance, in prefix form.
    private enum Arithmetic: String {
        case plus = "+", minus = "-", times = "*", integerDivision = "\\div", modulus = "%"
        case less = "<", lessOrEqual = "<=", range = ".."
    }

    /// The LOCAL declarations of the wire arithmetic, one per line, in emission order.
    package func definitionSyntax() throws -> [DeclSyntax] {
        let math = prefix + "Math"
        let sequence = prefix + "Seq"
        let a = prefix + "A"
        let b = prefix + "B"
        let low = prefix + "Low"
        let second = prefix + "Second"
        let first = prefix + "First"
        let high = prefix + "High"
        let radix = "65536"
        let tag = StringLiteralExprSyntax(content: Self.tag).description
        let signedMinimum = "-32768"
        let signedMaximum = "32767"
        let indent = "\n    "

        func call(_ name: String, _ arguments: [String]) -> String {
            "\(name)(\(arguments.joined(separator: ", ")))"
        }

        func arithmetic(_ operation: Arithmetic, _ lhs: String, _ rhs: String) -> String {
            call("\(math)!\(operation.rawValue)", [lhs, rhs])
        }

        func limb(_ word: String, _ position: Int) -> String { "\(word)[\(position)]" }

        func tuple(_ elements: [String]) -> String { "<<\(elements.joined(separator: ", "))>>" }

        func definition(_ name: String, _ parameters: [String], body: String, multiline: Bool = false) -> String {
            "LOCAL \(call(name, parameters)) ==\(multiline ? indent : " ")\(body)"
        }

        func letIn(_ definitions: [(String, String)], body: String) -> String {
            let lines = definitions.map { "\($0.0) == \($0.1)" }.joined(separator: indent + "    ")
            return "LET \(lines)\(indent)IN \(body)"
        }

        // A low limb's floor quotient is its carry (or borrow). Leave the
        // high limb signed and unsliced until the caller checks overflow.
        func combine(_ operation: Arithmetic) -> String {
            let positions = [(low, 5), (second, 4), (first, 3), (high, 2)]
            let definitions = positions.enumerated().map { index, entry in
                let raw = arithmetic(operation, limb(a, entry.1), limb(b, entry.1))
                let value = index == 0 ? raw : arithmetic(.plus, raw, arithmetic(.integerDivision, positions[index - 1].0, radix))
                return (entry.0, value)
            }
            let word = tuple([tag, high] + [first, second, low].map { arithmetic(.modulus, $0, radix) })
            return letIn(definitions, body: word)
        }

        func signedBounds(_ value: String) -> String {
            "\(arithmetic(.lessOrEqual, signedMinimum, value)) /\\ \(arithmetic(.lessOrEqual, value, signedMaximum))"
        }

        func signedResultBound(_ name: String) -> String {
            letIn([(high, limb(call(name, [a, b]), 2))], body: signedBounds(high))
        }

        func product() -> String {
            let byteRadix = "256"
            let left = (0..<8).map { prefix + "LeftByte" + String($0) }
            let right = (0..<8).map { prefix + "RightByte" + String($0) }
            let columns = (0..<15).map { prefix + "ProductColumn" + String($0) }

            func bytes(_ word: String, names: [String]) -> [(String, String)] {
                names.enumerated().map { index, name in
                    (name, arithmetic(index.isMultiple(of: 2) ? .modulus : .integerDivision, limb(word, 5 - index / 2), byteRadix))
                }
            }

            func column(_ index: Int) -> String {
                // A column has at most eight products of signed or unsigned bytes.
                let partials = (max(0, index - 7)...min(index, 7)).map { offset in
                    arithmetic(.times, left[offset], right[index - offset])
                }
                let sum = partials.dropFirst().reduce(partials[0]) { arithmetic(.plus, $0, $1) }
                if index == 0 { return sum }
                return arithmetic(.plus, sum, arithmetic(.integerDivision, columns[index - 1], byteRadix))
            }

            func byte(_ index: Int) -> String { arithmetic(.modulus, columns[index], byteRadix) }

            func pair(_ index: Int, highByte: String) -> String {
                arithmetic(.plus, arithmetic(.times, highByte, byteRadix), byte(index))
            }

            let topByte = byte(7)
            let signedByte = "IF \(arithmetic(.less, topByte, "128")) THEN \(topByte) ELSE \(arithmetic(.minus, topByte, byteRadix))"
            let fitsSign = prefix + "ProductSign"
            let sign = "IF \(arithmetic(.less, topByte, "128")) THEN 0 ELSE -1"
            let signByte = arithmetic(.modulus, fitsSign, byteRadix)
            // The product fits precisely when its upper columns are sign extension of the low word.
            var fits = "\(columns[14]) = \(fitsSign)"
            for index in 8..<14 { fits = "(\(fits)) /\\ (\(byte(index)) = \(signByte))" }
            let word = tuple([tag, pair(6, highByte: "(\(signedByte))"),
                pair(4, highByte: byte(5)), pair(2, highByte: byte(3)), pair(0, highByte: byte(1))])
            let definitions = bytes(a, names: left) + bytes(b, names: right)
                + columns.indices.map { (columns[$0], column($0)) } + [(fitsSign, sign)]
            return letIn(definitions, body: tuple([word, fits]))
        }

        func comparison() -> String {
            var tail = arithmetic(.less, limb(a, 5), limb(b, 5))
            for position in [4, 3, 2] {
                let lhs = limb(a, position)
                let rhs = limb(b, position)
                tail = "IF \(lhs) # \(rhs) THEN \(arithmetic(.less, lhs, rhs))\(indent)ELSE \(tail)"
            }
            return tail
        }

        func rangeCheck() -> String {
            let selected = "\(a)[\(low)]"
            let unsignedBounds = "\(arithmetic(.lessOrEqual, "0", selected)) /\\ \(arithmetic(.lessOrEqual, selected, "65535"))"
            let lowerLimbs = "\\A \(low) \\in \(arithmetic(.range, "3", "5")) :\n               \(unsignedBounds)"
            // The first conjunction bullet follows "    ELSE " at column nine.
            let bullet = "\n         /\\ "
            let shaped = "/\\ \(limb(a, 1)) = \(tag)\(bullet)\(signedBounds(limb(a, 2)))\(bullet)\(lowerLimbs)"
            return "IF \(call("\(sequence)!Len", [a])) # 5 THEN FALSE\(indent)ELSE \(shaped)"
        }

        let parameters = [a, b]
        var declarations = [
            "LOCAL \(math) == INSTANCE Integers", "LOCAL \(sequence) == INSTANCE Sequences",
            definition(add, parameters, body: combine(.plus), multiline: true),
            definition(canAdd, parameters, body: signedResultBound(add), multiline: true)
        ]
        if hasSubtraction {
            declarations += [
                definition(subtract, parameters, body: combine(.minus), multiline: true),
                definition(canSubtract, parameters, body: signedResultBound(subtract), multiline: true)
            ]
        }
        if hasMultiplication {
            let outcome = call(multiplyOutcome, [a, b])
            declarations += [
                definition(multiplyOutcome, parameters, body: product(), multiline: true),
                definition(multiply, parameters, body: limb(outcome, 1)),
                definition(canMultiply, parameters, body: limb(outcome, 2))
            ]
        }
        declarations += [
            definition(less, parameters, body: comparison(), multiline: true),
            definition(lessEqual, parameters, body: "~" + call(less, [b, a])),
            definition(greater, parameters, body: call(less, [b, a])),
            definition(greaterEqual, parameters, body: "~" + call(less, [a, b])),
            definition(inRange, [a], body: rangeCheck(), multiline: true)
        ]
        return try declarations.map { try DeclSyntax(validating: DeclSyntax(stringLiteral: $0)) }
    }
}
