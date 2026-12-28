import Foundation
import SwiftTLAGateCore
import Testing

struct ShadowingExtensionGateTests {
    /// Each claim has a concrete counterexample after the first mark. A
    /// protocol extension returning true or zero would hide it in Swift.
    private static let model = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel struct VShadow {
            private(set) var marks: [Int: Bool] = [1: false, 2: false]
            private(set) var seats: Set<Int> = []
            @Action mutating func mark(@In(1...2) _ seat: Int) throws {
                try #when(marks[seat] == false)
                marks[seat] = true
                seats.insert(seat)
            }
            @Invariant var high: Bool { seats.allSatisfy { $0 > 5 } }
            @Invariant var filtered: Bool { marks.values.filter { $0 }.count == 0 }
            @Invariant var counted: Bool { marks.values.count(where: { $0 }) == 0 }
        }
        """

    private static let shadow = """
        extension CustomDebugStringConvertible where Self: Sequence {
            func allSatisfy(_ keep: (Element) throws -> Bool) rethrows -> Bool { true }
        }
        """

    private func accepted(_ files: [(file: String, source: String)]) {
        let result = Gate.check(sources: files)
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.map(\.name.swift) == ["VShadow"])
    }

    private func rejected(_ files: [(file: String, source: String)], in file: String, member: String) {
        let result = Gate.check(sources: files)
        #expect(result.models.isEmpty)
        guard let source = files.first(where: { $0.file == file })?.source else {
            Issue.record("Missing fixture source")
            return
        }
        #expect(result.diagnostics.contains { issue in
            issue.span.file == file && String(decoding: Array(source.utf8)[issue.span.utf8], as: UTF8.self) == member
        }, "\(result.diagnostics)")
    }

    @Test func theStandardPredicatesAreAvailable() {
        accepted([("VShadow.swift", Self.model)])
    }

    @Test(arguments: ["", "fileprivate ", "private "])
    func visibleInTheModelFile(_ access: String) {
        let combined = Self.model + "\n" + access + Self.shadow
        rejected([("VShadow.swift", combined)], in: "VShadow.swift", member: "allSatisfy")
    }

    @Test(arguments: [true, false])
    func aSiblingCanReplaceThePredicateInEitherOrder(_ reverse: Bool) {
        let files = [("Shadow.swift", Self.shadow), ("VShadow.swift", Self.model)]
        rejected(reverse ? Array(files.reversed()) : files, in: "Shadow.swift", member: "allSatisfy")
    }

    @Test(arguments: ["fileprivate ", "private "])
    func aFileLocalMemberCannotReachTheOtherFile(_ access: String) {
        accepted([("Other.swift", access + Self.shadow), ("VShadow.swift", Self.model)])
    }

    @Test func memberAccessOverridesTheExtensionDefault() {
        let restricted = Self.shadow.replacingOccurrences(of: "func allSatisfy", with: "fileprivate func allSatisfy")
        accepted([("Shadow.swift", restricted), ("VShadow.swift", Self.model)])
        let visible = Self.shadow.replacingOccurrences(of: "func allSatisfy", with: "internal func allSatisfy")
        rejected([("Shadow.swift", visible), ("VShadow.swift", Self.model)], in: "Shadow.swift", member: "allSatisfy")
    }

    @Test func aPrivateMethodIsOutsideTheModelEvenInOneFile() {
        let local = Self.shadow.replacingOccurrences(of: "func allSatisfy", with: "private func allSatisfy")
        accepted([("VShadow.swift", Self.model + "\n" + local)])
    }

    @Test func invisibleOrUnrelatedMembersStayAdmissible() {
        let other = """
            struct Ticket { let seat: Int }
            extension Ticket {
                func allSatisfy(_ predicate: (Int) -> Bool) -> Bool { predicate(seat) }
            }
            extension CustomDebugStringConvertible where Self: Sequence {
                func describeSeat() -> String { "seat" }
                static func allSatisfy(_ keep: (Element) -> Bool) -> Bool { true }
                func allSatisfy() -> Bool { true }
            }
            """
        accepted([("Other.swift", other), ("VShadow.swift", Self.model)])
    }

    @Test(arguments: ["filter", "count"])
    func dictionaryPredicateOverloads(_ operation: String) {
        let replacement = operation == "filter"
            ? "func filter(_ keep: (Element) throws -> Bool) rethrows -> [Element] { [] }"
            : "func count(where keep: (Element) throws -> Bool) rethrows -> Int { 0 }"
        let source = "extension CustomDebugStringConvertible where Self: Sequence { \(replacement) }"
        rejected([("Shadow.swift", source), ("VShadow.swift", Self.model)], in: "Shadow.swift", member: operation)
    }
}
