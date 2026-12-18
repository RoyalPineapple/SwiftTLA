// Nodes create and sign blocks, then validate received blocks against their own ledgers.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/NanoBlockchain/MCNano.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCNano")
package struct NanoBlockchainModel {
    package enum Atom: CaseIterable {
        case h1, h2, h3, h4, h5, prv1, prv2, pub1, pub2, n1, n2
        @TLAName("NoHashVal") case noHash
        @TLAName("NoBlockVal") case noBlock
        package static var defaultValue: Self { .noHash }
    }

    package struct Genesis: Hashable, Sendable {
        package let type: String
        package let account: Atom
        package let balance: Int
    }

    package struct Send: Hashable, Sendable {
        package let type: String
        package let previous: Atom
        package let balance: Int
        package let destination: Atom
    }

    package struct Open: Hashable, Sendable {
        package let type: String
        package let account: Atom
        package let source: Atom
        package let rep: Atom
    }

    package struct Receive: Hashable, Sendable {
        package let type: String
        package let previous: Atom
        package let source: Atom
    }

    package struct Change: Hashable, Sendable {
        package let type: String
        package let previous: Atom
        package let rep: Atom
    }

    package typealias AccountBlock = OneOf<Genesis, Open>
    package typealias Continuation = OneOf<Receive, Change>
    package typealias PreviousBlock = OneOf<Send, Continuation>
    package typealias Block = OneOf<AccountBlock, PreviousBlock>
    package struct Signature: Hashable, Sendable {
        package let data: Atom
        package let signedWith: Atom
    }
    package struct SignedBlock: Hashable, Sendable {
        package let block: Block
        package let signature: Signature
    }
    package typealias HashEntry = OneOf<Atom, Block>
    package typealias LedgerEntry = OneOf<Atom, SignedBlock>
    package typealias Ledger = [Atom: LedgerEntry]
    @TLAName("Hash") @TLADomain(Subsets(of: Set<Atom>([.h1, .h2, .h3, .h4, .h5])))
    package let hash: Set<Atom>

    private(set) package var hashFunction: [Atom: HashEntry]
    private(set) package var lastHash: Atom = Atom.noHash
    private(set) package var distributedLedger: [Atom: Ledger]
    private(set) package var received: [Atom: Set<SignedBlock>]

    private static let nodes = Set<Atom>([.n1, .n2])
    private static let privateKeys = Set<Atom>([.prv1, .prv2])
    private static let publicKeys = Set<Atom>([.pub1, .pub2])
    private static let genesisBalance = 3
    private static let unused: HashEntry = HashEntry.first(Atom.noBlock)
    private static let absent: LedgerEntry = LedgerEntry.first(Atom.noBlock)

    private var balances: ClosedRange<Int> { 0...Self.genesisBalance }
    private var keyPair: [Atom: Atom] {
        choose(from: Dictionary<Atom, Atom>.all(from: Self.privateKeys, to: Self.publicKeys)) { mapping in
            Self.publicKeys.allSatisfy { key in Self.privateKeys.contains { signer in mapping[signer]! == key } }
        }
    }
    private var ownership: [Atom: Atom] {
        choose(from: Dictionary<Atom, Atom>.all(from: Self.nodes, to: Self.privateKeys)) { mapping in
            Self.privateKeys.allSatisfy { key in Self.nodes.contains { node in mapping[node]! == key } }
        }
    }
    private var freeHashes: Set<Atom> { hash.filter { h in hashFunction[h]! == Self.unused } }

    init(hash: Set<Atom>) {
        self.hash = hash
        hashFunction = Dictionary(uniqueKeysWithValues: hash.map { h in (h, Self.unused) })
        distributedLedger = Dictionary(uniqueKeysWithValues: Self.nodes.map { node in
            (node, Dictionary(uniqueKeysWithValues: hash.map { h in (h, Self.absent) }))
        })
        received = Dictionary(uniqueKeysWithValues: Self.nodes.map { node in (node, Set<SignedBlock>()) })
    }

    @TLAName("BlockAt")
    private static func blockAt(_ ledger: Ledger, _ h: Atom) -> Block {
        ledger[h]!.secondValue!.block
    }

    @TLAName("ParentHash")
    private static func parentHash(_ b: Block) -> Atom {
        let previous = b.secondValue!
        return previous.firstValue != nil ? previous.firstValue!.previous
            : previous.secondValue!.firstValue != nil ? previous.secondValue!.firstValue!.previous
            : previous.secondValue!.secondValue!.previous
    }

    @TLAName("AccountOf")
    private static func accountOf(_ b: Block) -> Atom {
        let account = b.firstValue!
        return account.firstValue != nil ? account.firstValue!.account : account.secondValue!.account
    }

    @TLAName("PublicKeyOf")
    private static func publicKeyOf(_ ledger: Ledger, _ blockHash: Atom) -> Atom {
        func owner(_ h: Atom) -> Atom {
            let b = blockAt(ledger, h)
            return b.firstValue != nil ? accountOf(b) : owner(parentHash(b))
        }
        return owner(blockHash)
    }

    @TLAName("SourceHash")
    private static func sourceHash(_ b: Block) -> Atom {
        b.firstValue != nil ? b.firstValue!.secondValue!.source : b.secondValue!.secondValue!.firstValue!.source
    }

    @TLAName("SendAtSource")
    private static func sendAtSource(_ ledger: Ledger, _ b: Block) -> Send {
        blockAt(ledger, sourceHash(b)).secondValue!.firstValue!
    }

    @TLAName("BalanceAt")
    private static func balanceAt(_ ledger: Ledger, _ start: Atom) -> Int {
        func balance(_ h: Atom) -> Int {
            let b = blockAt(ledger, h)
            return b.firstValue != nil
                ? (b.firstValue!.firstValue != nil ? b.firstValue!.firstValue!.balance : 0)
                : (b.secondValue!.firstValue != nil ? b.secondValue!.firstValue!.balance
                    : balance(parentHash(b)) + (b.secondValue!.secondValue!.firstValue != nil
                        ? balance(sendAtSource(ledger, b).previous) - sendAtSource(ledger, b).balance : 0))
        }
        return balance(start)
    }

    @TLAName("HashOf")
    private func hashOf(_ b: Block) -> Atom {
        let entry: HashEntry = HashEntry.second(b)
        return hash.contains(where: { h in hashFunction[h]! == entry })
            ? choose(from: hash) { h in hashFunction[h]! == entry }
            : choose(from: freeHashes) { _ in true }
    }

    private mutating func broadcast(_ b: Block, _ signer: Atom) {
        let h = hashOf(b)
        let message = SignedBlock(block: b, signature: Signature(data: h, signedWith: signer))
        received = Dictionary(uniqueKeysWithValues: Self.nodes.map { node in
            (node, received[node]!.union(Set([message])))
        })
        lastHash = h
        hashFunction[h] = HashEntry.second(b)
    }

    private mutating func createGenesisBlock() throws {
        let key = try oneOf(Self.privateKeys)
        let genesis = Genesis(type: "genesis", account: keyPair[key]!, balance: Self.genesisBalance)
        let account: AccountBlock = AccountBlock.first(genesis)
        let b: Block = Block.first(account)
        let h = hashOf(b)
        let signed = SignedBlock(block: b, signature: Signature(data: h, signedWith: key))
        distributedLedger = Dictionary(uniqueKeysWithValues: Self.nodes.map { node in
            (node, Dictionary(uniqueKeysWithValues: hash.map { slot in
                (slot, slot == h ? LedgerEntry.second(signed) : distributedLedger[node]![slot]!)
            }))
        })
        lastHash = h
        hashFunction[h] = HashEntry.second(b)
    }

    private mutating func createBlock() throws {
        let node = try oneOf(Self.nodes)
        let ledger = distributedLedger[node]!
        let signer = ownership[node]!
        let account = keyPair[signer]!
        let openAccount = try oneOf([0, 1])
        if openAccount == 0 {
            let rep = try oneOf(Self.publicKeys)
            let src = try oneOf(hash)
            try require(ledger[src]! != Self.absent)
            let send = Self.blockAt(ledger, src)
            try require(send.secondValue != nil && send.secondValue!.firstValue != nil
                && send.secondValue!.firstValue!.destination == account)
            broadcast(Block.first(AccountBlock.second(Open(type: "open", account: account, source: src, rep: rep))), signer)
        } else {
            let prev = try oneOf(hash)
            try require(ledger[prev]! != Self.absent && Self.publicKeyOf(ledger, prev) == account)
            let kind = try oneOf([0, 1, 2])
            switch kind {
            case 0:
                let recipient = try oneOf(Self.publicKeys)
                let amount = try oneOf(balances)
                try require(amount <= Self.balanceAt(ledger, prev))
                broadcast(Block.second(PreviousBlock.first(Send(type: "send", previous: prev, balance: amount,
                    destination: recipient))), signer)
            case 1:
                let src = try oneOf(hash)
                try require(ledger[src]! != Self.absent)
                let send = Self.blockAt(ledger, src)
                try require(send.secondValue != nil && send.secondValue!.firstValue != nil
                    && send.secondValue!.firstValue!.destination == account)
                broadcast(Block.second(PreviousBlock.second(Continuation.first(Receive(type: "receive", previous: prev,
                    source: src)))), signer)
            default:
                let rep = try oneOf(Self.publicKeys)
                broadcast(Block.second(PreviousBlock.second(Continuation.second(Change(type: "change", previous: prev,
                    rep: rep)))), signer)
            }
        }
    }

    private mutating func processReceivedBlock() throws {
        let node = try oneOf(Self.nodes)
        let message = try oneOf(received[node]!)
        let b = message.block
        let ledger = distributedLedger[node]!
        let h = hashOf(b)
        let signer = keyPair[message.signature.signedWith]!
        try require(message.signature.data == h)
        if b.firstValue != nil {
            try require(b.firstValue!.secondValue != nil)
            let opened = b.firstValue!.secondValue!
            try require(ledger[opened.source]! != Self.absent)
            let send = Self.blockAt(ledger, opened.source)
            try require(send.secondValue != nil && send.secondValue!.firstValue != nil
                && send.secondValue!.firstValue!.destination == opened.account)
            try require(signer == opened.account)
            let accountAlreadyOpen = hash.contains(where: { x in
                ledger[x]! != Self.absent && Self.blockAt(ledger, x).firstValue != nil
                    && Self.accountOf(Self.blockAt(ledger, x)) == opened.account
            })
            try require(!accountAlreadyOpen)
        } else {
            let prev = Self.parentHash(b)
            try require(ledger[prev]! != Self.absent && Self.publicKeyOf(ledger, prev) == signer)
            if b.secondValue!.firstValue != nil {
                try require(b.secondValue!.firstValue!.balance <= Self.balanceAt(ledger, prev))
            } else if b.secondValue!.secondValue!.firstValue != nil {
                let src = b.secondValue!.secondValue!.firstValue!.source
                try require(ledger[src]! != Self.absent)
                let send = Self.blockAt(ledger, src)
                try require(send.secondValue != nil && send.secondValue!.firstValue != nil
                    && send.secondValue!.firstValue!.destination == signer)
                let sourceAlreadyReceived = hash.contains(where: { x in
                    ledger[x]! != Self.absent && Self.hasSource(Self.blockAt(ledger, x))
                        && Self.sourceHash(Self.blockAt(ledger, x)) == src
                })
                try require(!sourceAlreadyReceived)
            }
        }
        distributedLedger[node]![h] = LedgerEntry.second(message)
        received[node]!.remove(message)
        lastHash = h
        hashFunction[h] = HashEntry.second(b)
    }

    private static func hasSource(_ b: Block) -> Bool {
        b.firstValue != nil ? b.firstValue!.secondValue != nil
            : b.secondValue!.secondValue != nil && b.secondValue!.secondValue!.firstValue != nil
    }

    @TLAName("Next") @Action
    package mutating func next() throws {
        if !freeHashes.isEmpty {
            let kind = try oneOf([0, 1, 2])
            switch kind {
            case 0:
                try require(lastHash == Atom.noHash)
                try createGenesisBlock()
            case 1:
                try createBlock()
            default:
                try processReceivedBlock()
            }
        }
    }

    @TLAName("IsBlock")
    private func isBlock(_ b: Block) -> Bool {
        b.firstValue != nil ? isAccountBlock(b.firstValue!) : isPreviousBlock(b.secondValue!)
    }

    private func isAccountBlock(_ b: AccountBlock) -> Bool {
        b.firstValue != nil
            ? b.firstValue!.type == "genesis" && Self.publicKeys.contains(b.firstValue!.account)
                && b.firstValue!.balance == Self.genesisBalance
            : b.secondValue!.type == "open" && Self.publicKeys.contains(b.secondValue!.account)
                && hash.contains(b.secondValue!.source) && Self.publicKeys.contains(b.secondValue!.rep)
    }

    private func isPreviousBlock(_ b: PreviousBlock) -> Bool {
        b.firstValue != nil
            ? b.firstValue!.type == "send" && hash.contains(b.firstValue!.previous)
                && balances.contains(b.firstValue!.balance) && Self.publicKeys.contains(b.firstValue!.destination)
            : isContinuation(b.secondValue!)
    }

    private func isContinuation(_ b: Continuation) -> Bool {
        b.firstValue != nil
            ? b.firstValue!.type == "receive" && hash.contains(b.firstValue!.previous) && hash.contains(b.firstValue!.source)
            : b.secondValue!.type == "change" && hash.contains(b.secondValue!.previous)
                && Self.publicKeys.contains(b.secondValue!.rep)
    }

    @TLAName("IsSignedBlock")
    private func isSignedBlock(_ b: SignedBlock) -> Bool {
        isBlock(b.block) && hash.contains(b.signature.data) && Self.privateKeys.contains(b.signature.signedWith)
    }

    private func validHashEntry(_ h: Atom) -> Bool {
        let entry = hashFunction[h]!
        return entry == Self.unused || isBlock(entry.secondValue!)
    }

    private func validNodeContents(_ node: Atom) -> Bool {
        let ledger = distributedLedger[node]!
        return Set(ledger.keys) == hash
            && hash.allSatisfy { h in
                let entry = ledger[h]!
                return entry == Self.absent || isSignedBlock(entry.secondValue!)
            }
            && received[node]!.allSatisfy { b in isSignedBlock(b) }
    }

    @TLAName("TypeInvariant") @Invariant
    var typeInvariant: Bool {
        Set(hashFunction.keys) == hash
            && hash.allSatisfy { h in validHashEntry(h) }
            && (hash.contains(lastHash) || lastHash == Atom.noHash)
            && Set(distributedLedger.keys) == Self.nodes
            && Set(received.keys) == Self.nodes
            && Self.nodes.allSatisfy { node in validNodeContents(node) }
    }

    @TLAName("SafetyInvariant") @Invariant
    var safetyInvariant: Bool {
        Self.nodes.allSatisfy { node in hash.allSatisfy { h in
            let ledger = distributedLedger[node]!
            return ledger[h]! == Self.absent || (ledger[h]!.secondValue!.signature.data == h
                && keyPair[ledger[h]!.secondValue!.signature.signedWith]! == Self.publicKeyOf(ledger, h))
        } }
    }

    @StateView
    var ledgerAndMessages: Pair<[Atom: Ledger], [Atom: Set<SignedBlock>]> {
        Pair(first: distributedLedger, second: received)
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
