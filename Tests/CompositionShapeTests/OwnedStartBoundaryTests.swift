@_spi(Checking) @testable import SwiftTLA
import Testing

/// A manual specification with no declaration of network ownership. Before
/// the cut, this started a second implementation by enumerating the boxes.
private protocol ManualRoot: SystemSpecification where Configuration == EmptyModelConfiguration,
    Action == LampShelf.Interleaving.Action, Property == LampShelf.Interleaving.Property, Output == Never,
    SystemEffects == NoWiredEffects, OwnAction == Never {}

private extension ManualRoot {
    static func _visitOwnerInputs(_: Model, pools _: MemberIDPools, _: (Action) throws -> Void) throws {}
    static func _isInput(_: Action) -> Bool { false }
    static func _acceptsArguments(_: Action, on _: Model, refusals: RefusalReasons?) throws -> Bool { false }
    static func _sends(_: Action) -> LinkSlots { .none }
    static func _sends(_: _OwnedTurn) -> LinkSlots { .none }
    static var _ownerFieldNames: [String] { [] }
    static var name: String { "MissingOwnedStart" }
    static var members: [SystemMember<Self>] {
        [SystemMember(LampShelf.Interleaving.self, role: "shelf", action: { $0 }, memberAction: { $0 }, property: { $0 })]
    }
    static var _links: [SystemLink] { [] }
    static func _insideAction(_: Action) -> (Int, any Hashable & Sendable)? { nil }
    static var wires: [SystemWire<Self>] { [] }
    static var handlers: [SystemHandler<Self>] { [] }
    static var _valueSymmetry: ValueSymmetryRecord? { nil }
    static var claims: [SystemClaim<Self>] { [] }
    static var _assumptions: [SystemAssumption<Model>] { [] }
    static var _stateConstraints: [SystemStateConstraint<Model>] { [] }
    static var _actionConstraints: [SystemActionConstraint<Model>] { [] }
    static var queueOverfill: Property? { nil }
    static var unacceptedMessage: Property? { nil }
    static func output(_: TransitionEffectObservation) throws -> Output { throw SystemMachineError.memberMismatch }
    static func load(_: SystemModels) throws -> Model { throw SystemMachineError.memberMismatch }
    static func perform(_: Never, on _: inout Model, choices _: ChoiceScript?,
                        assertions _: _AuthoredAssertions?) throws -> TransitionEffectObservation? {}
    static func store(_: Model, into _: SystemModels) throws -> [SystemMemberState] { throw SystemMachineError.memberMismatch }
}

private enum MissingOwnedStart: ManualRoot { typealias Model = LampRoom }
private enum UnsupportedOwner: ManualRoot {
    // This value has a structural identity but no executable turns.
    struct Model: _HeldFields, Sendable {
        static func _heldFields<Visitor: _HeldFieldVisitor<Self>>(into visitor: inout Visitor) throws {}
    }
}
private enum NoAlternatives: ManualRoot {
    typealias Model = LampRoom
    static func _ownedInitialValues(configuration _: EmptyModelConfiguration, checking _: inout _FixedConfiguration?) throws -> [Model] {
        []
    }
}
private enum DeclaredNetwork: ManualRoot {
    typealias Model = LampRoom
    static var _hasLinkedMembers: Bool { true }
    static func _networkRoots(_ parts: SystemModels) throws -> [Model] { [LampRoom()] }
    static func load(_ models: SystemModels) throws -> Model { try models._root(as: Model.self) }
    static func store(_ model: Model, into models: SystemModels) throws -> [SystemMemberState] {
        [try models.stored(0, as: LampShelf.Interleaving.self, model.shelf)]
    }
}
private enum BadInitializer: ManualRoot {
    typealias Model = LampRoom
    enum Failure: Error { case refused }
    static func _ownedInitialValues(configuration _: EmptyModelConfiguration, checking _: inout _FixedConfiguration?) throws -> [Model] {
        throw Failure.refused
    }
}

struct OwnedStartBoundaryTests {
    @Test func missingTypedStartRefusesPureTree() {
        typealias Manual = SystemMachine<MissingOwnedStart>
        #expect(throws: SystemMachineError.memberMismatch) { try Manual.initialMachines() }
    }

    @Test func absentAuthorConformanceRefusesPureTree() {
        typealias Manual = SystemMachine<UnsupportedOwner>
        #expect(throws: SystemMachineError.memberMismatch) { try Manual.initialMachines() }
    }

    @Test func typedResultsAreFinal() throws {
        let empty = try SystemMachine<NoAlternatives>.initialMachines()
        #expect(empty.isEmpty)
        #expect(throws: BadInitializer.Failure.self) { try SystemMachine<BadInitializer>.initialMachines() }
    }

    @Test func declaredNetworkSkipsTypedStart() throws {
        let start = try #require(try SystemMachine<DeclaredNetwork>.initialMachines().first)
        #expect(start.snapshot.owned == nil)
        let shelf = try #require(start.snapshot.members.first?.base as? LampShelf.Interleaving)
        #expect(try !shelf._liveState.lamp.on)
        let direct = try #require(try LampRoom.Interleaving.initialMachines().first)
        #expect(start.snapshot.owner == direct.snapshot.owner)
        #expect(start.snapshot != direct.snapshot)
    }

    @Test func generatedLayouts() throws {
        let nested = try #require(try LampRoom.Interleaving.initialMachines().first)
        let copies = try #require(try WO_OC_NNN.Interleaving.initialMachines(copies: ["p.ms": 0]).first)
        #expect(nested.snapshot.owned != nil)
        #expect(copies.snapshot.owned != nil)

        let network = try #require(try T_L1_NNN.Interleaving.initialMachines().first)
        let shell = try #require(try WO_L1_NNN.Interleaving.initialMachines().first)
        let family = try #require(try WO_LC_NNN.Interleaving.initialMachines(copies: ["p.ms": 0]).first)
        #expect(network.snapshot.owned == nil)
        #expect(shell.snapshot.owned == nil)
        #expect(family.snapshot.owned == nil)
    }
}
