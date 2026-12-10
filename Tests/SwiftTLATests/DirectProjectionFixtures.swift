@testable import SwiftTLA

/// A generated-style identity that compares packets with their source `==`,
/// which ignores `count`, so formally distinct packets can share one key.
enum SourceEqualPacketIdentity: _NativeSetIdentity {
    static func equal(_ lhs: GeneratedSwiftRecord.Packet, _ rhs: GeneratedSwiftRecord.Packet) -> Bool { lhs == rhs }
    static func hash(_ value: GeneratedSwiftRecord.Packet, into hasher: inout Hasher) { hasher.combine(value) }
}

/// A generated-style structural identity over every packet field.
enum StructuralPacketIdentity: _NativeSetIdentity {
    static func equal(_ lhs: GeneratedSwiftRecord.Packet, _ rhs: GeneratedSwiftRecord.Packet) -> Bool {
        lhs.count == rhs.count && lhs.ready == rhs.ready
    }
    static func hash(_ value: GeneratedSwiftRecord.Packet, into hasher: inout Hasher) {
        hasher.combine(value.count)
        hasher.combine(value.ready)
    }
}

/// A structural identity over packet sets, distinct from the formal set identity.
enum StructuralPacketSetIdentity: _NativeSetIdentity {
    static func equal(_ lhs: FormalSet<GeneratedSwiftRecord.Packet>, _ rhs: FormalSet<GeneratedSwiftRecord.Packet>) -> Bool {
        lhs == rhs
    }
    static func hash(_ value: FormalSet<GeneratedSwiftRecord.Packet>, into hasher: inout Hasher) { hasher.combine(value) }
}

/// A structural identity over unions of packets and integers.
enum StructuralPacketOrIntIdentity: _NativeSetIdentity {
    static func equal(_ lhs: OneOf<GeneratedSwiftRecord.Packet, Int>, _ rhs: OneOf<GeneratedSwiftRecord.Packet, Int>) -> Bool {
        switch (lhs, rhs) {
        case (.first(let left), .first(let right)): StructuralPacketIdentity.equal(left, right)
        case (.second(let left), .second(let right)): left == right
        default: false
        }
    }
    static func hash(_ value: OneOf<GeneratedSwiftRecord.Packet, Int>, into hasher: inout Hasher) {
        switch value {
        case .first(let packet): hasher.combine(0); StructuralPacketIdentity.hash(packet, into: &hasher)
        case .second(let number): hasher.combine(1); hasher.combine(number)
        }
    }
}

/// Two identities over members whose formal read-back yields a different Swift value.
enum CollidingMemberIdentity: _NativeSetIdentity {
    static func equal(_ lhs: CollidingSetMember, _ rhs: CollidingSetMember) -> Bool { lhs.id == rhs.id }
    static func hash(_ value: CollidingSetMember, into hasher: inout Hasher) { hasher.combine(value.id) }
}

enum CollidingMemberRelabeledIdentity: _NativeSetIdentity {
    static func equal(_ lhs: CollidingSetMember, _ rhs: CollidingSetMember) -> Bool { lhs.id == rhs.id }
    static func hash(_ value: CollidingSetMember, into hasher: inout Hasher) { hasher.combine(value.id) }
}

/// The formal read-back: the generic entry point cannot see the native
/// collection overloads, so values of distinct Swift types take the product's
/// untyped round trip.
func formalReadBack<Source: TLAValueType, Target: TLAValueType>(_ source: Source, as _: Target.Type) throws -> Target {
    try _NativeMachineOperations.checkedProjection(source)
}
