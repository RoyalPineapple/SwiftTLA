import SwiftTLA
import SwiftTLAMacros

@TLAModel public struct G27Inner {
    public private(set) var open = false
    public private(set) var n = 0
    @Action public mutating func bump() throws {
        try #when(open)
        n += 1
    }
    @Action public mutating func openUp() { open = true }
}

@TLAModel public struct G27Mid {
    @Owned public private(set) var inner = G27Inner()
    @Action public mutating func bump() throws { try inner.bump() }
    @Action public mutating func openUp() { inner.openUp() }
}

@TLAModel public struct G27A {
    public private(set) var n = 0
    @Action public mutating func bump() throws {
        try #when(n < 2)
        n += 1
    }
}

@TLAModel public struct G27 {
    @Owned public private(set) var a = G27A()
    @Owned public private(set) var mid = G27Mid()
    public init() {}
    @Action public mutating func go() throws {
        try a.bump()
        try mid.bump()
    }
    @Action public mutating func opener() throws {
        try #when(!mid.inner.open)
        mid.openUp()
    }
    @Invariant public var together: Bool { a.n == mid.inner.n }
}
