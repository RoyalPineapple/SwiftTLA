import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ZZPanel {
    protocol Panel: Sendable {
        func pressed() -> Bool
        func color() -> Light
        func log(n: Int)
    }
    enum Light: Hashable, Sendable, CaseIterable { case red, green, blue }
    @Service var panel: any Panel
    private(set) var n = 0
    private(set) var light: Light = .red
    @Action mutating func press() throws {
        try #when(n < 2)
        n += 1
        panel.log(n: n)
        if panel.pressed() { let c = panel.color(); light = c }
    }
    @Invariant var bounded: Bool { n <= 2 }
    @Reachable var isBlue: Bool { light == .blue }
}

@TLAModel
struct ZZPing {
    protocol Pinger: Sendable { func ping() }
    @Service var pinger: any Pinger
    private(set) var n = 0
    @Action mutating func ping() throws { pinger.ping() }
    @Action mutating func bump() throws { try #when(n < 1); n += 1 }
}

@TLAModel
struct ZZPanelHolder {
    @Owned private(set) var p = ZZPanel()
    private(set) var k = 0
    @Action mutating func go() throws { try p.press(); k += 1 }
}

@TLAModel
struct ZZOne {
    protocol Oracle: Sendable { func only() -> Single; func yes() -> Bool }
    enum Single: Hashable, Sendable, CaseIterable { case alone }
    @Service var oracle: any Oracle
    private(set) var a = 0
    private(set) var b = 0
    @Action mutating func step() throws {
        try #when(a + b < 3)
        let s = oracle.only()
        if s == .alone { a += 1 }
        if oracle.yes() { b += 1 } else { a += 1 }
    }
}
