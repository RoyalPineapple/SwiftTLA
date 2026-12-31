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
        let source = LinkedDoorbell(bell: bell, chime: LinkedDoor(chime, role: .member(0, "chime")), confirmed: 1, deliveries: 1)
        let mapped = LinkedDoorbell(bell: source.bell, chime: source.$chime, confirmed: source.confirmed, deliveries: source.deliveries)
        #expect(mapped.bell.rings == 2)
        #expect(mapped.$chime.member.heard == 1)
        let owned = OwnedDoorbell(bell: bell, chime: chime)
        #expect(owned.bell.rings == 2)
        #expect(owned.chime.heard == 1)
        #expect(LinkedDoorbell().bell.rings == 0)
    }

    @Test func aMappedDoorKeepsItsSender() throws {
        let door = LinkedDoor(LinkedChime(heard: 1, accepted: 1), role: .member(0, "chime"))._assigned(to: .member(1, "bell"))
        #expect(door.role == "bell")
        #expect(door.member.heard == 1)
        var supplied = LinkedDoor<LinkedChime>(_requiring: .requirement(0, "chime"))
        supplied._bindCaller(MemberID<LinkedBell>(number: 3))
        var mapped = supplied._assigned(to: .member(1, "bell"))
        var batch: _MemberRequests? = .init(accepting: false)
        mapped._exchangeRequests(&batch)
        try mapped.send(.hear)
        mapped._exchangeRequests(&batch)
        let requests = try #require(batch).items
        #expect(requests.map(\.callerCopy) == [3])
        #expect(requests.map(\.output.baseName) == ["_send_bell"])
    }

    #if os(macOS) || os(Linux)
    /// A door to a required link holds no member. Mapping it must not read one.
    @Test func aRequiredDoorCanBeMapped() async {
        await #expect(processExitsWith: .success) {
            var supplied = LinkedDoor<LinkedChime>(_requiring: .requirement(0, "chime"))
            supplied._bindCaller(MemberID<LinkedBell>(number: 2))
            var door = supplied._assigned(to: .member(1, "bell"))
            precondition(door.role == "bell")
            var batch: _MemberRequests? = .init(accepting: false)
            door._exchangeRequests(&batch)
            try door.send(.hear)
            door._exchangeRequests(&batch)
            precondition(batch?.items.map(\.callerCopy) == [2])
        }
    }
    #endif
}

extension FullModelInitializerTests {
    @Test func aFixedValueBelongsToNeitherStateNorSettings() throws {
        let model = FixedStride(limit: 4, value: 2)
        #expect(model.stride == 2)
        let configuration = FixedStride.Configuration(limit: 4)
        let start = try #require(FixedStride.initialMachines(configuration: configuration).first)
        var rng = SystemRandomNumberGenerator()
        #expect(try FixedStride(configuredWith: configuration) == start)
        #expect(try FixedStride(configuredWith: configuration, using: &rng) == start)
        #expect(try FixedStride(validating: start, configuredWith: configuration) == start)
        let next = try #require(start.successors(for: .advance).first)
        #expect(next == FixedStride(limit: 4, value: 2))
    }
}
