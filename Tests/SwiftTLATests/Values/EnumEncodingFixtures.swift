import SwiftTLA
import SwiftTLAMacros

/// `Datum` mixes formal encodings: two cases are TLC model values and one is a string whose raw value is the
/// decomposed spelling of "é".
@TLAModel
struct EncodedEnumDomain {
    enum Datum: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case first = "d1", second = "d2", text = "e\u{301}"
        static var defaultValue: Self { .first }
        static let finiteValues = allCases
        var tlaValue: TLAValue {
            switch self {
            case .first, .second: .constant(rawValue)
            case .text: .string(rawValue)
            }
        }
    }

    @TLADomain(Set<Datum>([.first, .second])) package let nominal: Datum

    var chosen: Int = anyOf(Set([7]))
    var value: Datum = anyOf(Datum.allCases)
    var rawText: String = Datum.text.rawValue
    var texts: Set<String> = [Datum.text.rawValue, "é"]

    @Action("select") mutating func select(next: Datum) {
        value = next
        rawText = next == .text ? next.rawValue : Datum.text.rawValue
        texts.insert(rawText)
    }

    @Invariant("DistinctTags") var distinctTags: Bool {
        value == .first
            ? value != .second && value != .text
            : (value == .second
                ? value != .first && value != .text
                : value == .text && value != .first && value != .second)
    }

    @Invariant("ParameterMember") var parameterMember: Bool { nominal == .first || nominal == .second }

    @Invariant("RawValueSpelling") var rawValueSpelling: Bool {
        value.rawValue == (value == .first ? "d1" : (value == .second ? "d2" : "é"))
    }

    // A machine string is NFC: the decomposed tag text and "é" are one value.
    @Invariant("RawTextPreserved") var rawTextPreserved: Bool {
        Dictionary(uniqueKeysWithValues: texts.map { text in (text, 1) }).keys.count == 1
            && texts.count == 1 && rawText == "é"
    }
}
