@_spi(Checking) @testable import SwiftTLA
import Testing

/// A manual specification with no declaration of network ownership. Before
/// the cut, this started a second implementation by enumerating the boxes.
private protocol ManualRoot: SystemSpecification where Configuration == EmptyModelConfiguration,
    Action == _CheckedSubject<LampShelf>.Action, Property == _CheckedSubject<LampShelf>.Property, Output == Never,
    SystemEffects == NoWiredEffects, OwnAction == Never {}

private extension ManualRoot {
    static func _visitOwnerInputs(_: Model, pools _: MemberIDPools, _: (Action) throws -> Void) throws {}
    static func _isInput(_: Action) -> Bool { false }
    static func _acceptsArguments(_: Action, on _: Model, refusals: RefusalReasons?) throws -> Bool { false }
    static func _sends(_: Action) -> LinkSlots { .none }
    static func _sends(_: _OwnedTurn) -> LinkSlots { .none }
    static var _ownerFieldNames: [String] { [] }
    static var name: String { "MissingOwnedStart" }
    static var _transport: WritableKeyPath<Model, _InstalledTransport?>? { nil }
    static var members: [SystemMember<Self>] {
        [SystemMember(_CheckedSubject<LampShelf>.self, role: "shelf", action: { $0 }, memberAction: { $0 }, property: { $0 })]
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
    static var stuckMailbox: Property? { nil }
    static func output(_: TransitionEffectObservation) throws -> Output {
        throw ModelCompositionError.missingBinding(Model.self, "output")
    }
    static func load(_: SystemModels) throws -> Model { throw ModelCompositionError.missingBinding(Model.self, "load") }
    static func perform(_ action: Action, on _: inout Model, choices _: ChoiceScript?,
                        assertions _: _AuthoredAssertions?) throws -> TransitionEffectObservation? {
        throw ModelCompositionError.unsupportedInput(Model.self, action)
    }
    static func store(_: Model, into _: SystemModels) throws -> [SystemMemberState] {
        throw ModelCompositionError.missingBinding(Model.self, "store")
    }
}

private enum MissingOwnedStart: ManualRoot { typealias Model = LampRoom }
private enum UnsupportedOwner: ManualRoot {
    static func _ownedInitialValues(configuration _: EmptyModelConfiguration, checking _: inout _FixedConfiguration?) throws -> [Model] {
        [Model()]
    }
    // This value has a structural identity but no executable turns.
    struct Model: _HeldFields, Sendable {
        static func _heldFields<Visitor: _HeldFieldVisitor<Self>>(into visitor: inout Visitor) throws(Visitor.Failure) {}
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
        [try models.stored(0, as: _CheckedSubject<LampShelf>.self, model.shelf)]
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
        typealias Manual = SystemSnapshot<MissingOwnedStart>
        #expect(throws: ModelCompositionError.missingBinding(LampRoom.self, "owned initial values")) { try Manual.initialMachines() }
    }

    @Test func absentAuthorConformanceRefusesPureTree() {
        typealias Manual = SystemSnapshot<UnsupportedOwner>
        #expect(throws: ModelCompositionError.missingBinding(UnsupportedOwner.Model.self, "owned execution")) {
            try Manual.initialMachines()
        }
    }

    @Test func typedResultsAreFinal() throws {
        let empty = try SystemSnapshot<NoAlternatives>.initialMachines()
        #expect(empty.isEmpty)
        #expect(throws: BadInitializer.Failure.self) { try SystemSnapshot<BadInitializer>.initialMachines() }
    }

    @Test func declaredNetworkSkipsTypedStart() throws {
        let start = try #require(try SystemSnapshot<DeclaredNetwork>.initialMachines().first)
        #expect(start.snapshot.owned == nil)
        let shelf = try #require(start.snapshot.members.first?.base as? _CheckedSubject<LampShelf>)
        #expect(try !shelf._liveState.lamp.on)
        let direct = try #require(try _CheckedSubject<LampRoom>.initialMachines().first)
        #expect(start.owner == direct.owner)
        #expect(direct.owned != nil)
    }

    @Test func generatedLayouts() throws {
        let nested = try #require(try _CheckedSubject<LampRoom>.initialMachines().first)
        let copies = try #require(try _CheckedSubject<WO_OC_NNN>.initialMachines(copies: ["p.ms": 0]).first)
        #expect(nested.snapshot.owned != nil)
        #expect(copies.snapshot.owned != nil)

        let network = try #require(try _CheckedSubject<T_L1_NNN>.initialMachines().first)
        let shell = try #require(try _CheckedSubject<WO_L1_NNN>.initialMachines().first)
        let family = try #require(try _CheckedSubject<WO_LC_NNN>.initialMachines(copies: ["p.ms": 0]).first)
        #expect(network.snapshot.owned == nil)
        #expect(shell.snapshot.owned == nil)
        #expect(family.snapshot.owned == nil)
    }
}
