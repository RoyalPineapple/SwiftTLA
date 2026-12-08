import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum RecordUnionSentinelModel {
    package enum Sentinel: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case noBlock = "NoBlock"
        package static var defaultValue: Self { .noBlock }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct Block: Hashable, Sendable, FormalCollectionElement { package let account: FormalString; package let balance: Int }
    package struct SignedBlock: Hashable, Sendable, FormalCollectionElement { package let block: Block; package let signature: FormalString }
    package typealias Value = OneOf<SignedBlock, Sentinel>

    package struct State {
        package var value: Value
    }

    package enum Action: String, CaseIterable, Sendable {
        case create
        case advance
        case clear
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecordUnionSentinel") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                value: .oneOf(Set<Value>([
                Value.second(Sentinel.noBlock),
                Value.first(SignedBlock(block: Block(account: "NoBlock", balance: 0), signature: "NoBlock")),
                Value.first(SignedBlock(block: Block(account: "account", balance: 3), signature: "signature"))
            ])))

            Do(Action.create, when: state.value == Value.second(Sentinel.noBlock)) {
                Assign(state.value, to: Value.first(SignedBlock(
                    block: Block(account: "NoBlock", balance: 0), signature: "NoBlock")))
            }
            Do(Action.advance) {
                Guard(state.value != Value.second(Sentinel.noBlock))
                let signed = state.value.assuming(SignedBlock.self)
                Guard(signed.block.balance < 3)
                Assign(state.value, to: Value.first(SignedBlock.expression(
                    block: Block.expression(account: signed.block.account, balance: signed.block.balance + 1),
                    signature: signed.signature)))
            }
            Do(Action.clear, when: state.value != Value.second(Sentinel.noBlock)) {
                Assign(state.value, to: Value.second(Sentinel.noBlock))
            }
            let recordsAndModelValueSentinel = Validation(label: "Records and model-value sentinel") {}
            recordsAndModelValueSentinel
        }
    }
}

@TLAModel
package enum RecordUnionOrderingModel {
    package struct First: Hashable, Sendable, FormalCollectionElement { package let a: Int; package let z: Int }
    package struct Second: Hashable, Sendable, FormalCollectionElement { package let a: Int; package let b: Int }
    package struct Third: Hashable, Sendable, FormalCollectionElement { package let a: [Int]; package let c: Bool }
    package typealias Tail = OneOf<Second, Third>
    package typealias Value = OneOf<First, Tail>

    package struct State {
        package var value: Value
    }

    package enum Action: String, CaseIterable, Sendable {
        case finish
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecordUnionOrdering") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                value: .oneOf(Set<Value>([
                Value.first(First(a: 2, z: 0)),
                Value.second(Tail.first(Second(a: 2, b: -1))),
                Value.second(Tail.second(Third(a: [1], c: true))),
                Value.first(First(a: 0, z: 2)),
                Value.second(Tail.first(Second(a: 1, b: 9))),
                Value.second(Tail.second(Third(a: [], c: false)))
            ])))

            let SelectRecord = Algorithm {
                Do(Action.finish) { Assign(state.value, to: state.value); Stop() }
            }
            SelectRecord
            let allRecordAlternatives = Validation(label: "All record alternatives") {}
            allRecordAlternatives
        }
    }
}

@TLAModel
package enum RecordUnionFieldDomainModel {
    package struct Count: Hashable, Sendable, FormalCollectionElement { package let value: Int }
    package struct Flag: Hashable, Sendable, FormalCollectionElement { package let value: Bool }
    package typealias Value = OneOf<Count, Flag>

    package struct State {
        package var value: Value
    }

    package enum Action: String, CaseIterable, Sendable {
        case finish
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecordUnionFieldDomain") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                value: .oneOf(Set<Value>([
                Value.second(Flag(value: true)), Value.first(Count(value: 0)),
                Value.second(Flag(value: false)), Value.first(Count(value: -1))
            ])))

            let SelectRecord = Algorithm {
                Do(Action.finish) { Assign(state.value, to: state.value); Stop() }
            }
            SelectRecord
            let allFieldDomains = Validation(label: "All field domains") {}
            allFieldDomains
        }
    }
}

@TLAModel
package enum SignedBlockAlternativesModel {
    package enum NoBlock: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case value = "NoBlock"
        package static var defaultValue: Self { .value }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct Genesis: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString; package let account: FormalString; package let balance: Int
    }
    package struct Send: Hashable, Sendable, FormalCollectionElement {
        package let previous: FormalString; package let balance: Int; package let destination: FormalString; package let type: FormalString
    }
    package struct Open: Hashable, Sendable, FormalCollectionElement {
        package let account: FormalString; package let source: FormalString; package let rep: FormalString; package let type: FormalString
    }
    package struct Receive: Hashable, Sendable, FormalCollectionElement {
        package let previous: FormalString; package let source: FormalString; package let type: FormalString
    }
    package struct ChangeRep: Hashable, Sendable, FormalCollectionElement {
        package let previous: FormalString; package let rep: FormalString; package let type: FormalString
    }
    package typealias Remaining = OneOf<Receive, ChangeRep>
    package typealias OtherBlocks = OneOf<Open, Remaining>
    package typealias NonGenesis = OneOf<Send, OtherBlocks>
    package typealias Block = OneOf<Genesis, NonGenesis>
    package struct Signature: Hashable, Sendable, FormalCollectionElement { package let data: FormalString; package let signedWith: FormalString }
    package struct SignedBlock: Hashable, Sendable, FormalCollectionElement { package let block: Block; package let signature: Signature }
    package typealias Value = OneOf<SignedBlock, NoBlock>

    package struct State {
        package var value: Value
        package var ledger: [FormalString: Value]
        package var pending: [Value]
    }

    package enum Action: String, CaseIterable, Sendable {
        case finish
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SignedBlockAlternatives") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                value: .oneOf(Set<Value>([
                .first(SignedBlock(
                    block: .first(Genesis(type: "genesis", account: "public", balance: 2)),
                    signature: Signature(data: "hash", signedWith: "private"))),
                .first(SignedBlock(
                    block: .second(.first(Send(
                        previous: "hash", balance: 1, destination: "public", type: "send"))),
                    signature: Signature(data: "hash", signedWith: "private"))),
                .first(SignedBlock(
                    block: .second(.second(.first(Open(
                        account: "public", source: "hash", rep: "public", type: "open")))),
                    signature: Signature(data: "hash", signedWith: "private"))),
                .first(SignedBlock(
                    block: .second(.second(.second(.first(Receive(
                        previous: "hash", source: "hash", type: "receive"))))),
                    signature: Signature(data: "hash", signedWith: "private"))),
                .first(SignedBlock(
                    block: .second(.second(.second(.second(ChangeRep(
                        previous: "hash", rep: "public", type: "change"))))),
                    signature: Signature(data: "hash", signedWith: "private"))),
                .second(NoBlock.value)
            ])),
                ledger: .value(["hash": .second(NoBlock.value)]),
                pending: .value([.second(NoBlock.value)]))

            let CheckBlock = Algorithm {
                Do(Action.finish) {
                    Assign(state.value, to: state.value)
                    Assign(state.ledger, to: state.ledger)
                    Assign(state.pending, to: state.pending)
                    Stop()
                }
            }
            CheckBlock
            let allAlternatives = Validation(label: "All signed-block alternatives") {}
            allAlternatives
        }
    }
}
