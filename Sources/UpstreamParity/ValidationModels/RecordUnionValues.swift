import SwiftTLA
import SwiftTLAMacros

@TLAName("RecordUnionSentinel") @TLAModel
package struct RecordUnionSentinelModel {
    package enum Sentinel: CaseIterable {
        @TLAName("NoBlock") case noBlock
    }
    package struct Block: Hashable, Sendable, FormalCollectionElement { package let account: String; package let balance: Int }
    package struct SignedBlock: Hashable, Sendable, FormalCollectionElement { package let block: Block; package let signature: String }
    package typealias Value = OneOf<SignedBlock, Sentinel>

    private(set) package var value: Value = #anyOf(Set<Value>([
        Value.second(Sentinel.noBlock),
        Value.first(SignedBlock(block: Block(account: "NoBlock", balance: 0), signature: "NoBlock")),
        Value.first(SignedBlock(block: Block(account: "account", balance: 3), signature: "signature"))
    ]))

    @Action mutating func create() throws {
        try #when(value == Value.second(Sentinel.noBlock))
        value = Value.first(SignedBlock(block: Block(account: "NoBlock", balance: 0), signature: "NoBlock"))
    }

    @Action mutating func advance() throws {
        try #when(value != Value.second(Sentinel.noBlock))
        let signed = value.firstValue!
        try #when(signed.block.balance < 3)
        value = Value.first(SignedBlock(
            block: Block(account: signed.block.account, balance: signed.block.balance + 1),
            signature: signed.signature))
    }

    @Action mutating func clear() throws {
        try #when(value != Value.second(Sentinel.noBlock))
        value = Value.second(Sentinel.noBlock)
    }
}

extension RecordUnionSentinelModel {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [.init("recordsAndModelValueSentinel", label: "Records and model-value sentinel", checking: [])]
    }
}

@TLAName("RecordUnionOrdering") @TLAModel
package struct RecordUnionOrderingModel {
    package struct First: Hashable, Sendable, FormalCollectionElement { package let a: Int; package let z: Int }
    package struct Second: Hashable, Sendable, FormalCollectionElement { package let a: Int; package let b: Int }
    package struct Third: Hashable, Sendable, FormalCollectionElement { package let a: [Int]; package let c: Bool }
    package typealias Tail = OneOf<Second, Third>
    package typealias Value = OneOf<First, Tail>

    package enum Location: String, CaseIterable {
        case finish
        case done = "Done"
    }

    private(set) package var value: Value = #anyOf(Set<Value>([
        Value.first(First(a: 2, z: 0)),
        Value.second(Tail.first(Second(a: 2, b: -1))),
        Value.second(Tail.second(Third(a: [1], c: true))),
        Value.first(First(a: 0, z: 2)),
        Value.second(Tail.first(Second(a: 1, b: 9))),
        Value.second(Tail.second(Third(a: [], c: false)))
    ]))
    private(set) var pc: Location = .finish

    @Action mutating func finish() throws {
        try #when(pc == .finish)
        pc = .done
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try #when(pc == .done)
    }
}

extension RecordUnionOrderingModel {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [.init("allRecordAlternatives", label: "All record alternatives", checking: [])]
    }
}

@TLAName("RecordUnionFieldDomain") @TLAModel
package struct RecordUnionFieldDomainModel {
    package struct Count: Hashable, Sendable, FormalCollectionElement { package let value: Int }
    package struct Flag: Hashable, Sendable, FormalCollectionElement { package let value: Bool }
    package typealias Value = OneOf<Count, Flag>

    package enum Location: String, CaseIterable {
        case finish
        case done = "Done"
    }

    private(set) package var value: Value = #anyOf(Set<Value>([
        Value.second(Flag(value: true)), Value.first(Count(value: 0)),
        Value.second(Flag(value: false)), Value.first(Count(value: -1))
    ]))
    private(set) var pc: Location = .finish

    @Action mutating func finish() throws {
        try #when(pc == .finish)
        pc = .done
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try #when(pc == .done)
    }
}

extension RecordUnionFieldDomainModel {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [.init("allFieldDomains", label: "All field domains", checking: [])]
    }
}

@TLAName("SignedBlockAlternatives") @TLAModel
package struct SignedBlockAlternativesModel {
    package enum NoBlock: CaseIterable {
        @TLAName("NoBlock") case value
    }
    package struct Genesis: Hashable, Sendable, FormalCollectionElement {
        package let type: String; package let account: String; package let balance: Int
    }
    package struct Send: Hashable, Sendable, FormalCollectionElement {
        package let previous: String; package let balance: Int; package let destination: String; package let type: String
    }
    package struct Open: Hashable, Sendable, FormalCollectionElement {
        package let account: String; package let source: String; package let rep: String; package let type: String
    }
    package struct Receive: Hashable, Sendable, FormalCollectionElement {
        package let previous: String; package let source: String; package let type: String
    }
    package struct ChangeRep: Hashable, Sendable, FormalCollectionElement {
        package let previous: String; package let rep: String; package let type: String
    }
    package typealias Remaining = OneOf<Receive, ChangeRep>
    package typealias OtherBlocks = OneOf<Open, Remaining>
    package typealias NonGenesis = OneOf<Send, OtherBlocks>
    package typealias Block = OneOf<Genesis, NonGenesis>
    package struct Signature: Hashable, Sendable, FormalCollectionElement { package let data: String; package let signedWith: String }
    package struct SignedBlock: Hashable, Sendable, FormalCollectionElement { package let block: Block; package let signature: Signature }
    package typealias Value = OneOf<SignedBlock, NoBlock>

    package enum Location: String, CaseIterable {
        case finish
        case done = "Done"
    }

    private(set) package var value: Value = #anyOf(Set<Value>([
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
    ]))
    private(set) package var ledger: [String: Value] = ["hash": .second(NoBlock.value)]
    private(set) package var pending: [Value] = [.second(NoBlock.value)]
    private(set) var pc: Location = .finish

    @Action mutating func finish() throws {
        try #when(pc == .finish)
        pc = .done
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try #when(pc == .done)
    }
}

extension SignedBlockAlternativesModel {
    package static func scenarios() -> [CheckRequest<Machine>] {
        [.init("allAlternatives", label: "All signed-block alternatives", checking: [])]
    }
}
