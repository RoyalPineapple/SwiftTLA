import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LanguageExecutionBoundaryModel {
    var limit: Int = anyOf(0...1)
    var key: Int = anyOf(1...2)
    var table: [Int: Int] = [1: 8]
    var value = 0

    @Action("pick") mutating func pick() {
        let selected = oneOf(1...limit)
        value = selected
    }

    @Action("read") mutating func read() {
        value = 99
        value = table[key]!
    }

    @Action("guardedRead") mutating func guardedRead() {
        require(key == 1)
        value = table[key]!
    }
}
