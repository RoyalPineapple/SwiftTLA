@testable import CheckFixtures
import SwiftTLA
import Testing

/// A report shows each value by its structure: cases by name, strings in quotes, and the members of a set or a
/// dictionary in one order every run, numbers by value.
@Suite("A report shows values the same way every run")
struct ReportValueTests {
    enum Customer: Hashable { case ann, bo }
    enum Step: Hashable { case serve(customer: Customer), pair(Int, Customer), wait }
    enum Buzzer: Int, CaseIterable { case one = 1, two, three, four }
    struct Box: Hashable { var items: Set<Int> }

    @Test("strings keep their quotes and their dots")
    func strings() {
        #expect(_reportValue("U.S.A") == "\"U.S.A\"")
        #expect(_reportValue(["a, b"]) == "[\"a, b\"]")
        #expect(_reportValue("") == "\"\"")
    }

    @Test("cases by their own names, with their labels")
    func cases() {
        #expect(_reportValue(Step.serve(customer: .bo)) == "serve(customer: bo)")
        #expect(_reportValue(Step.pair(1, .ann)) == "pair(1, ann)")
        #expect(_reportValue(Step.wait) == "wait")
        #expect(_reportValue(Optional(Customer.ann) as Any) == "ann")
    }

    @Test("sets and dictionaries in order, also inside other values")
    func order() {
        #expect(_reportValue(Set([10, 2, 7])) == "[2, 7, 10]")
        #expect(_reportValue([Customer.bo: 2, .ann: 1]) == "[ann: 1, bo: 2]")
        // A type that lists its cases gives their order.
        #expect(_reportValue(Set(Buzzer.allCases)) == "[one, two, three, four]")
        #expect(_reportValue([Buzzer.three: 3, .one: 1, .two: 2]) == "[one: 1, two: 2, three: 3]")
        #expect(_reportValue(TotalMap<Buzzer, Bool>(repeating: true)) == "[one: true, two: true, three: true, four: true]")
        #expect(_reportValue(Box(items: [3, 1, 2])) == "Box(items: [1, 2, 3])")
        // A struct inside another value keeps its own type name.
        #expect(_reportValue([Box(items: [1])]) == "[Box(items: [1])]")
        #expect(_reportValue(Box(items: [1]) as Any) == "Box(items: [1])")
        let slots = TotalMap(keys: [10, 2, 7]) { $0 == 7 ? Step.serve(customer: .ann) : .wait }
        #expect(_reportValue(slots) == "[2: wait, 7: serve(customer: ann), 10: wait]")
        #expect("\(slots)" == _reportValue(slots))
    }
}
