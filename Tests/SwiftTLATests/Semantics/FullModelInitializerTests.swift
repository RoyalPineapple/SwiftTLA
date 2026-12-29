@testable import CheckFixtures
@testable import SwiftTLA
import Testing

@Suite struct FullModelInitializerTests {
    @Test func aMappingSuppliesTheStateInsteadOfRunningTheStart() {
        let model = StructCountdown(start: 2, count: 7)
        #expect(model.start == 2)
        #expect(model.count == 7)
    }

    @Test func fieldsFollowDeclarationOrderAndKeepTheirTypes() {
        let model = InterleavedModel(total: 9, limit: 6, stopped: true)
        #expect(model.total == 9)
        #expect(model.limit == 6)
        #expect(model.stopped)
        let start = InterleavedModel(limit: 6)
        #expect(start.total == 6)
        #expect(!start.stopped)
    }

    @Test func aPrivatePropertyCanBeMappedFromAnotherFile() {
        let mapped = HiddenCounter(limit: 3, count: 8)
        #expect(mapped.aboveLimit)
        #expect(!HiddenCounter(limit: 3).aboveLimit)
    }

    @Test func theOrdinaryMemberwiseInitializerKeepsItsDefaults() {
        #expect(StructHandshake().p == 0)
        #expect(StructHandshake(p: 1).c == 0)
        #expect(StructHandshake(p: 1, c: 1).c == 1)
    }

    @Test func aMappingSuppliesTheMembersByTheirAuthoredNames() {
        let bell = LinkedBell(rings: 2)
        let chime = LinkedChime(heard: 1, accepted: 1)
        let source = LinkedDoorbell(bell: bell, chime: LinkedDoor(chime, role: "chime"), confirmed: 1, deliveries: 1)
        let mapped = LinkedDoorbell(bell: source.bell, chime: source.$chime, confirmed: source.confirmed, deliveries: source.deliveries)
        #expect(mapped.bell.rings == 2)
        #expect(mapped.$chime.member.heard == 1)
        let owned = OwnedDoorbell(bell: bell, chime: chime)
        #expect(owned.bell.rings == 2)
        #expect(owned.chime.heard == 1)
        #expect(LinkedDoorbell().bell.rings == 0)
    }

    @Test func aMappedDoorKeepsItsSender() throws {
        let door = LinkedDoor(LinkedChime(heard: 1, accepted: 1), role: "chime")._assigned(to: "bell")
        #expect(door.role == "bell")
        #expect(door.member.heard == 1)
        var supplied = LinkedDoor<LinkedChime>(_requiring: "chime")
        supplied._bindCaller(MemberID<LinkedBell>(number: 3))
        let log = _AuthoredEffectLog()
        try _AuthoredEffectLog.$current.withValue(log) {
            try supplied._assigned(to: "bell").send(.hear)
        }
        let requests = log.takeRequests()
        #expect(requests.map(\.callerCopy) == [3])
        #expect(requests.map(\.output.baseName) == ["_send_bell"])
    }

    #if os(macOS) || os(Linux)
    /// A door to a required link holds no member. Mapping it must not read one.
    @Test func aRequiredDoorCanBeMapped() async {
        await #expect(processExitsWith: .success) {
            var supplied = LinkedDoor<LinkedChime>(_requiring: "chime")
            supplied._bindCaller(MemberID<LinkedBell>(number: 2))
            let door = supplied._assigned(to: "bell")
            precondition(door.role == "bell")
            let log = _AuthoredEffectLog()
            try _AuthoredEffectLog.$current.withValue(log) { try door.send(.hear) }
            precondition(log.takeRequests().map(\.callerCopy) == [2])
        }
    }
    #endif
}

extension FullModelInitializerTests {
    @Test func aFixedValueBelongsToNeitherStateNorSettings() throws {
        let model = FixedStride(limit: 4, value: 2)
        #expect(model.stride == 2)
        let configuration = FixedStride.Configuration(limit: 4)
        let start = try #require(FixedStride.Machine.initialMachines(configuration: configuration).first)
        let next = try #require(start.successors(for: .advance).first)
        #expect(next.state == FixedStride.State(value: 2))
    }
}
