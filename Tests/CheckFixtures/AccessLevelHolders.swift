import SwiftTLA
import SwiftTLAMacros

// A holder whose member asks a service, at each access level: the holder's `Services` and its machine's `Gateway` have
// the holder's own access. Building this target is the test.

@TLAModel
public struct PublicBell {
    public protocol Ringer: Sendable { func ring() -> Bool }
    @Service var ringer: any Ringer
    private(set) public var rang = false
    @Action public mutating func press() {
        let answer = ringer.ring()
        rang = answer
    }
}

@TLAModel
public struct PublicDoor {
    @Owned private(set) public var bell = PublicBell()
    @Action public mutating func press() { bell.press() }
}

@TLAModel
package struct PackageBell {
    package protocol Ringer: Sendable { func ring() -> Bool }
    @Service var ringer: any Ringer
    private(set) package var rang = false
    @Action package mutating func press() {
        let answer = ringer.ring()
        rang = answer
    }
}

@TLAModel
package struct PackageDoor {
    @Owned private(set) package var bell = PackageBell()
    @Action package mutating func press() { bell.press() }
}

@TLAModel
struct InternalBell {
    protocol Ringer: Sendable { func ring() -> Bool }
    @Service var ringer: any Ringer
    private(set) var rang = false
    @Action mutating func press() {
        let answer = ringer.ring()
        rang = answer
    }
}

@TLAModel
struct InternalDoor {
    @Owned private(set) var bell = InternalBell()
    @Action mutating func press() { bell.press() }
}
