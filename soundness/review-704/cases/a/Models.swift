import SwiftTLA
import SwiftTLAMacros

/// Plain Swift assert in an action and a process turn.
@TLAModel
struct AsA {
    private(set) var a = 0
    private(set) var p = 0
    @Process private static func run() async throws { while try await walk() {} }
    @Step private mutating func walk() -> Bool {
        if p == 3 { return false }
        p += 1
        assert(p < 3)
        return true
    }
    @Action mutating func bump() throws {
        try #when(a < 3)
        a += 1
        assert(a < 2)
    }
}

/// A no-op `assert` declared in an extension in this file.
@TLAModel
struct AsB {
    private(set) var a = 0
    @Action mutating func bump() throws {
        try #when(a < 3)
        a += 1
        assert(a < 2)
    }
}
extension AsB {
    func assert(_ condition: Bool) {}
}

@TLAModel
struct AsC {
    private(set) var a = 0
    @Action mutating func bump() throws {
        try #when(a < 3)
        a += 1
        assert(a < 2)
    }
}
