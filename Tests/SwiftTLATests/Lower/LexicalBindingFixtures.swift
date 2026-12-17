import SwiftTLA
import SwiftTLAMacros

/// One turn binds three successive values read before it writes `value`, then writes all three fields from them.
@TLAModel(named: "SavedValues")
struct SavedValuesMachine {
    var value: Int = 1
    var result: Int = 0
    var valid: Bool = false

    @Process("save", label: "Save")
    static func run() async throws {
        try await save()
    }

    mutating func save() {
        let first = value
        let second = first + 1
        let third = second + 1
        let matches = third == 3
        value = 9
        result = first * 100 + second * 10 + third
        valid = matches
    }
}
