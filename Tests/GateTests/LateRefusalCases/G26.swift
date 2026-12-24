import SwiftTLA
import SwiftTLAMacros

@TLAModel public struct G26A {
    public private(set) var n = 0
    @Action public mutating func bump() throws {
        try #when(n < 2)
        n += 1
    }
}

@TLAModel public struct G26B {
    public private(set) var open = false
    public private(set) var n = 0
    private func check() throws { try #when(open) }
    @Action public mutating func bump() throws {
        try check()
        n += 1
    }
    @Action public mutating func openUp() { open = true }
}

@TLAModel public struct G26 {
    @Owned public private(set) var a = G26A()
    @Owned public private(set) var b = G26B()
    public init() {}
    @Action public mutating func go() throws {
        try a.bump()
        try b.bump()
    }
    @Action public mutating func opener() throws {
        try #when(!b.open)
        b.openUp()
    }
    @Invariant public var together: Bool { a.n == b.n }
}
