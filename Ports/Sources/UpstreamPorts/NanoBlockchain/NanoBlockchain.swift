// Nodes create and sign blocks, then validate received blocks against their own ledgers.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/NanoBlockchain/MCNano.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum NanoBlockchainModel {
    package enum Atom: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case h1, h2, h3, h4, h5, prv1, prv2, pub1, pub2, n1, n2
        case noHash = "NoHashVal", noBlock = "NoBlockVal"
        package static var defaultValue: Self { .noHash }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Genesis: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let account: Atom
        package let balance: Int
    }

    package struct Send: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let previous: Atom
        package let balance: Int
        package let destination: Atom
    }

    package struct Open: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let account: Atom
        package let source: Atom
        package let rep: Atom
    }

    package struct Receive: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let previous: Atom
        package let source: Atom
    }

    package struct Change: Hashable, Sendable, FormalCollectionElement {
        package let type: FormalString
        package let previous: Atom
        package let rep: Atom
    }

    package typealias AccountBlock = OneOf<Genesis, Open>
    package typealias Continuation = OneOf<Receive, Change>
    package typealias PreviousBlock = OneOf<Send, Continuation>
    package typealias Block = OneOf<AccountBlock, PreviousBlock>
    package struct Signature: Hashable, Sendable, FormalCollectionElement {
        package let data: Atom
        package let signedWith: Atom
    }
    package struct SignedBlock: Hashable, Sendable, FormalCollectionElement {
        package let block: Block
        package let signature: Signature
    }
    package typealias HashEntry = OneOf<Atom, Block>
    package typealias LedgerEntry = OneOf<Atom, SignedBlock>
    package typealias Ledger = FormalDictionary<Atom, LedgerEntry>
    package struct Configuration {
        @TLAName("Hash") @TLADomain(Subsets(of: FormalSet<Atom>([.h1, .h2, .h3, .h4, .h5]))) package let hash: FormalSet<Atom>
    }

    package struct State {
        package var hashFunction: FormalDictionary<Atom, HashEntry>
        package var lastHash: Atom = Atom.noHash
        package var distributedLedger: FormalDictionary<Atom, Ledger>
        package var received: FormalDictionary<Atom, FormalSet<SignedBlock>>
    }

    package enum Action: String, CaseIterable, Sendable {
        case next = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCNano") { (scope: SpecificationScope, config: Configuration.Fields) in
            let hashes = config.hash
            let Node = FormalSet<Atom>([.n1, .n2])
            let PrivateKey = FormalSet<Atom>([.prv1, .prv2])
            let PublicKey = FormalSet<Atom>([.pub1, .pub2])
            let GenesisBalance = 3
            let balances = IntRange(0, through: GenesisBalance)
            let keyPair = Select(from: Functions(from: PrivateKey, to: PublicKey)) { mapping in
                PublicKey.allSatisfy { key in PrivateKey.contains { signer in mapping[signer] == key } }
            }
            let ownership = Select(from: Functions(from: Node, to: PrivateKey)) { mapping in
                PrivateKey.allSatisfy { key in Node.contains { node in mapping[node] == key } }
            }
            let absent: LedgerEntry = LedgerEntry.first(Atom.noBlock)
            let unused: HashEntry = HashEntry.first(Atom.noBlock)
            let state = State.initially(in: scope,
                hashFunction: .value(FormalDictionary<Atom, HashEntry>.mapping(over: hashes) { _ in unused }),
                distributedLedger: .value(FormalDictionary<Atom, Ledger>.mapping(over: Node) { _ in
                FormalDictionary<Atom, LedgerEntry>.mapping(over: hashes) { _ in absent }
            }),
                received: .value(FormalDictionary<Atom, FormalSet<SignedBlock>>.mapping(over: Node) { _ in FormalSet<SignedBlock>() }))

            FormalDefinition("BlockAt", taking: Ledger.self, Atom.self) { ledger, h -> Expr<Block> in
                ledger[h].assuming(SignedBlock.self).block
            }
            FormalDefinition("ParentHash", taking: Block.self) { b -> Expr<Atom> in
                If(b.recordFields.contains("balance"), then: b.assuming(Send.self).previous,
                   else: If(b.recordFields.contains("source"), then: b.assuming(Receive.self).previous,
                            else: b.assuming(Change.self).previous))
            }
            FormalDefinition("AccountOf", taking: Block.self) { b -> Expr<Atom> in
                If(b.recordFields.contains("balance"), then: b.assuming(Genesis.self).account,
                   else: b.assuming(Open.self).account)
            }
            FormalDefinition("PublicKeyOf", taking: Ledger.self, Atom.self) { ledger, blockHash -> Expr<Atom> in
                LetRec("owner", taking: Atom.self, { (owner: LocalRecursion<Atom, Atom>, h: WithValue<Atom>) in
                    If(FormalCall(as: Block.self, "BlockAt", ledger, h).recordFields.contains("account"),
                       then: FormalCall(as: Atom.self, "AccountOf", FormalCall(as: Block.self, "BlockAt", ledger, h)),
                       else: owner(FormalCall(as: Atom.self, "ParentHash", FormalCall(as: Block.self, "BlockAt", ledger, h))))
                }, in: { owner in owner(blockHash) })
            }
            FormalDefinition("SourceHash", taking: Block.self) { b -> Expr<Atom> in
                If(b.recordFields.contains("account"), then: b.assuming(Open.self).source, else: b.assuming(Receive.self).source)
            }
            FormalDefinition("SendAtSource", taking: Ledger.self, Block.self) { ledger, b -> Expr<Send> in
                FormalCall(as: Block.self, "BlockAt", ledger, FormalCall(as: Atom.self, "SourceHash", b)).assuming(Send.self)
            }
            FormalDefinition("BalanceAt", taking: Ledger.self, Atom.self) { ledger, start -> Expr<Int> in
                LetRec("balance", taking: Atom.self, { (balance: LocalRecursion<Atom, Int>, h: WithValue<Atom>) in
                    If(FormalCall(as: Block.self, "BlockAt", ledger, h).recordFields.contains("balance"),
                       then: If(FormalCall(as: Block.self, "BlockAt", ledger, h).recordFields.contains("account"),
                                then: FormalCall(as: Block.self, "BlockAt", ledger, h).assuming(Genesis.self).balance,
                                else: FormalCall(as: Block.self, "BlockAt", ledger, h).assuming(Send.self).balance),
                       else: If(FormalCall(as: Block.self, "BlockAt", ledger, h).recordFields.contains("account"),
                                then: 0, else: balance(FormalCall(as: Atom.self, "ParentHash", FormalCall(as: Block.self, "BlockAt", ledger, h))))
                           + If(FormalCall(as: Block.self, "BlockAt", ledger, h).recordFields.contains("source"),
                                then: balance(FormalCall(as: Send.self, "SendAtSource", ledger, FormalCall(as: Block.self, "BlockAt", ledger, h)).previous)
                                    - FormalCall(as: Send.self, "SendAtSource", ledger, FormalCall(as: Block.self, "BlockAt", ledger, h)).balance,
                                else: 0))
                }, in: { balance in balance(start) })
            }
            let freeHashes = hashes.filter { h in state.hashFunction[h] == unused }
            FormalDefinition("HashOf", taking: Block.self) { b -> Expr<Atom> in
                If(hashes.contains { h in state.hashFunction[h] == HashEntry.second(b) },
                   then: Select(from: hashes) { h in state.hashFunction[h] == HashEntry.second(b) },
                   else: Select(from: freeHashes) { _ in true })
            }
            let broadcast = Macro { (b: MacroParameter<Block>, signer: MacroParameter<Atom>) in
                let h = FormalCall(as: Atom.self, "HashOf", b)
                let signed = SignedBlock.expression(block: b, signature: Signature.expression(data: h, signedWith: signer))
                Let(signed) { message in
                    state.received.set(FormalDictionary<Atom, FormalSet<SignedBlock>>.mapping(over: Node) { n in state.received[n].inserting(message) })
                }
                state.lastHash.set(h)
                state.hashFunction[h].set(HashEntry.second(b))
            }

            let createGenesisBlock = Macro {
                With(PrivateKey) { key in
                    let b = Block.first(AccountBlock.first(Genesis.expression(type: Expr<FormalString>("genesis"), account: keyPair[key], balance: GenesisBalance)))
                    let h = FormalCall(as: Atom.self, "HashOf", b)
                    let signed = SignedBlock.expression(block: b, signature: Signature.expression(data: h, signedWith: key))
                    state.distributedLedger.set(FormalDictionary<Atom, Ledger>.mapping(over: Node) { n in
                        FormalDictionary<Atom, LedgerEntry>.mapping(over: hashes) { slot in
                            If(slot == h, then: LedgerEntry.second(signed), else: state.distributedLedger[n][slot])
                        }
                    })
                    state.lastHash.set(h)
                    state.hashFunction[h].set(HashEntry.second(b))
                }
            }

            let createBlock = Macro {
                With(Node) { n in
                    let ledger = state.distributedLedger[n]
                    let signer = ownership[n]
                    let account = keyPair[signer]
                    Either {
                        When(true) {
                            With(PublicKey, hashes) { rep, src in
                                Guard(ledger[src] != absent)
                                let send = FormalCall(as: Block.self, "BlockAt", ledger, src)
                                Guard(send.recordFields.contains("destination") && send.assuming(Send.self).destination == account)
                                broadcast(Block.first(AccountBlock.second(Open.expression(type: Expr<FormalString>("open"), account: account, source: src, rep: rep))), signer)
                            }
                        }
                        When(true) {
                            With(hashes) { prev in
                                Guard(ledger[prev] != absent && FormalCall(as: Atom.self, "PublicKeyOf", ledger, prev) == account)
                                Either {
                                    When(true) {
                                        With(PublicKey, balances) { recipient, amount in
                                            Guard(amount <= FormalCall(as: Int.self, "BalanceAt", ledger, prev))
                                            broadcast(Block.second(PreviousBlock.first(Send.expression(type: Expr<FormalString>("send"), previous: prev, balance: amount, destination: recipient))), signer)
                                        }
                                    }
                                    When(true) {
                                        With(hashes) { src in
                                            Guard(ledger[src] != absent)
                                            let send = FormalCall(as: Block.self, "BlockAt", ledger, src)
                                            Guard(send.recordFields.contains("destination") && send.assuming(Send.self).destination == account)
                                            broadcast(Block.second(PreviousBlock.second(Continuation.first(Receive.expression(type: Expr<FormalString>("receive"), previous: prev, source: src)))), signer)
                                        }
                                    }
                                    When(true) {
                                        With(PublicKey) { rep in
                                            broadcast(Block.second(PreviousBlock.second(Continuation.second(Change.expression(type: Expr<FormalString>("change"), previous: prev, rep: rep)))), signer)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            let processReceivedBlock = Macro {
                With(Node) { n in
                    With(state.received[n]) { message in
                        let b = message.block
                        let ledger = state.distributedLedger[n]
                        let h = FormalCall(as: Atom.self, "HashOf", b)
                        let signer = keyPair[message.signature.signedWith]
                        Guard(message.signature.data == h)
                        If(b.recordFields.contains("account")) {
                            Guard(b.recordFields.contains("source"))
                            let opened = b.assuming(Open.self)
                            Guard(ledger[opened.source] != absent)
                            let send = FormalCall(as: Block.self, "BlockAt", ledger, opened.source)
                            Guard(send.recordFields.contains("destination") && send.assuming(Send.self).destination == opened.account)
                            Guard(signer == opened.account)
                            Guard(!hashes.contains { x in ledger[x] != absent && FormalCall(as: Block.self, "BlockAt", ledger, x).recordFields.contains("account")
                                && FormalCall(as: Atom.self, "AccountOf", FormalCall(as: Block.self, "BlockAt", ledger, x)) == opened.account })
                        } else: {
                            let prev = FormalCall(as: Atom.self, "ParentHash", b)
                            Guard(ledger[prev] != absent && FormalCall(as: Atom.self, "PublicKeyOf", ledger, prev) == signer)
                            If(b.recordFields.contains("balance")) {
                                Guard(b.assuming(Send.self).balance <= FormalCall(as: Int.self, "BalanceAt", ledger, prev))
                            }.ElseIf(b.recordFields.contains("source")) {
                                let src = b.assuming(Receive.self).source
                                Guard(ledger[src] != absent)
                                let send = FormalCall(as: Block.self, "BlockAt", ledger, src)
                                Guard(send.recordFields.contains("destination") && send.assuming(Send.self).destination == signer)
                                Guard(!hashes.contains { x in ledger[x] != absent && FormalCall(as: Block.self, "BlockAt", ledger, x).recordFields.contains("source")
                                    && FormalCall(as: Atom.self, "SourceHash", FormalCall(as: Block.self, "BlockAt", ledger, x)) == src })
                            }
                        }
                        state.distributedLedger[n][h].set(LedgerEntry.second(message))
                        state.received[n].remove(message)
                        state.lastHash.set(h)
                        state.hashFunction[h].set(HashEntry.second(b))
                    }
                }
            }

            Do(Action.next) {
                Either {
                    When(freeHashes.isEmpty) { Skip() }
                    When(!freeHashes.isEmpty) {
                        Either {
                            When(state.lastHash == Atom.noHash) {
                                createGenesisBlock()
                            }
                            When(true) {
                                createBlock()
                            }
                            When(true) {
                                processReceivedBlock()
                            }
                        }
                    }
                }
            }

            FormalDefinition("IsBlock", taking: Block.self) { b -> Expr<Bool> in
                (b.recordFields == Set<String>(["type", "account", "balance"])
                    && b.assuming(Genesis.self).type == "genesis"
                    && PublicKey.contains(b.assuming(Genesis.self).account)
                    && b.assuming(Genesis.self).balance == GenesisBalance)
                || (b.recordFields == Set<String>(["type", "previous", "balance", "destination"])
                    && b.assuming(Send.self).type == "send"
                    && hashes.contains(b.assuming(Send.self).previous)
                    && balances.contains(b.assuming(Send.self).balance)
                    && PublicKey.contains(b.assuming(Send.self).destination))
                || (b.recordFields == Set<String>(["type", "account", "source", "rep"])
                    && b.assuming(Open.self).type == "open"
                    && PublicKey.contains(b.assuming(Open.self).account)
                    && hashes.contains(b.assuming(Open.self).source)
                    && PublicKey.contains(b.assuming(Open.self).rep))
                || (b.recordFields == Set<String>(["type", "previous", "source"])
                    && b.assuming(Receive.self).type == "receive"
                    && hashes.contains(b.assuming(Receive.self).previous)
                    && hashes.contains(b.assuming(Receive.self).source))
                || (b.recordFields == Set<String>(["type", "previous", "rep"])
                    && b.assuming(Change.self).type == "change"
                    && hashes.contains(b.assuming(Change.self).previous)
                    && PublicKey.contains(b.assuming(Change.self).rep))
            }
            FormalDefinition("IsSignedBlock", taking: SignedBlock.self) { b -> Expr<Bool> in
                FormalCall(as: Bool.self, "IsBlock", b.block) && hashes.contains(b.signature.data) && PrivateKey.contains(b.signature.signedWith)
            }
            Invariant("TypeInvariant") {
                state.hashFunction.keys == hashes
                hashes.allSatisfy { h in state.hashFunction[h] == unused || FormalCall(as: Bool.self, "IsBlock", state.hashFunction[h].assuming(Block.self)) }
                hashes.contains(state.lastHash) || state.lastHash == Atom.noHash
                state.distributedLedger.keys == Node
                state.received.keys == Node
                Node.allSatisfy { n in
                    state.distributedLedger[n].keys == hashes && hashes.allSatisfy { h in
                        state.distributedLedger[n][h] == absent || FormalCall(as: Bool.self, "IsSignedBlock", state.distributedLedger[n][h].assuming(SignedBlock.self))
                    } && state.received[n].allSatisfy { b in FormalCall(as: Bool.self, "IsSignedBlock", b) }
                }
            }
            Invariant("SafetyInvariant") {
                Node.allSatisfy { n in hashes.allSatisfy { h in
                    state.distributedLedger[n][h] == absent || (state.distributedLedger[n][h].assuming(SignedBlock.self).signature.data == h
                        && keyPair[state.distributedLedger[n][h].assuming(SignedBlock.self).signature.signedWith] == FormalCall(as: Atom.self, "PublicKeyOf", state.distributedLedger[n], h))
                } }
            }
            StateView("ledgerAndMessages", Pair.literal(state.distributedLedger, state.received))
        }
    }
}

package enum NanoBlockchainChecks {
    package typealias Run = NanoBlockchainModel.Machine.ValidationScenario

    private static func run(_ name: String, _ configuration: NanoBlockchainModel.Machine.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeInvariant, .SafetyInvariant], view: .ledgerAndMessages)
    }
    package static var small: Run { get throws { try run("Small", .init(hash: [.h1, .h2, .h3])) } }
    package static var medium: Run { get throws { try run("Medium", .init(hash: [.h1, .h2, .h3, .h4])) } }
    package static var large: Run { get throws { try run("Large", .init(hash: [.h1, .h2, .h3, .h4, .h5])) } }
}
