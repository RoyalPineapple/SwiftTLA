import SwiftTLAFormalStrings

extension Prelude {
    /// TLC's Sequences operators index the ASCII spelling of a formal string.
    /// Restore the original bytes before comparing, including when a literal
    /// and a hex-encoded string appear in the same set.
    static func utf8Bytes(_ text: TLAName, fresh: (String) -> TLAName) -> TLA {
        let string = TLA.name(text), length = TLA.call(TLAName(known: "Len"), [string])
        let width = FormalStringEncoding.prefix.utf8.count
        let index = fresh("index")
        func slice(_ source: TLA, _ first: TLA, _ last: TLA) -> TLA {
            .call(TLAName(known: "SubSeq"), [source, first, last])
        }
        func rank(_ character: TLA, in alphabet: String) -> TLA {
            let digit = fresh("digit")
            let position = TLA.infix(.plus, .name(digit), .int(1))
            return .choose(digit, in: .infix(.range, .int(0), .int(alphabet.utf8.count - 1)),
                .infix(.equal, slice(.string(alphabet), position, position), character))
        }
        let tagged = TLA.ifThenElse(.infix(.greaterOrEqual, length, .int(width)),
            .infix(.equal, slice(string, .int(1), .int(width)), .formalStringPrefix), .bool(false))

        let hex = "0123456789ABCDEF"
        let count = TLA.infix(.integerDivision, .infix(.minus, length, .int(width)), .int(2))
        let start = fresh("start"), end = TLA.infix(.plus, .name(start), .int(1))
        let high = rank(slice(string, .name(start), .name(start)), in: hex)
        let low = rank(slice(string, end, end), in: hex)
        let offset = TLA.infix(.plus, .int(width - 1), .infix(.times, .int(2), .name(index)))
        let encoded = TLA.function(index, in: .infix(.range, .int(1), count),
            .letIn(start, offset, .infix(.plus, .infix(.times, .int(16), high), low)))

        let char = fresh("char")
        let printable = String(decoding: (32...126).map(UInt8.init), as: UTF8.self)
        var code = TLA.infix(.plus, .int(32), rank(.name(char), in: printable))
        for (escape, byte) in [("\t", 9), ("\n", 10), ("\u{c}", 12), ("\r", 13)] {
            code = .ifThenElse(.infix(.equal, .name(char), .string(escape)), .int(byte), code)
        }
        let literal = TLA.function(index, in: .infix(.range, .int(1), length),
            .letIn(char, slice(string, .name(index), .name(index)), code))
        return .ifThenElse(tagged, encoded, literal)
    }
}
