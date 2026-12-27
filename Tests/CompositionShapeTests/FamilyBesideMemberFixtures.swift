import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct FamilyBesideMember {
    @Owned private(set) var lamp = OS_OwnLamp()
    private(set) var order: [Bool] = []

    @Process private static func run(_ member: Bool) async throws {
        try await record(member)
    }

    @Step private mutating func record(_ member: Bool) { order.append(member) }

    @Process private static func lighting() async throws {
        while true { try await tick() }
    }

    @Step private mutating func tick() throws {
        try #when(!lamp.on)
        lamp.toggle()
    }
}
