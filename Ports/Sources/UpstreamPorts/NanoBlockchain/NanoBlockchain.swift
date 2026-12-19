// Nodes create and sign blocks, then validate received blocks against their own ledgers.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/NanoBlockchain/MCNano.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("MCNano") @TLAModel
package struct NanoBlockchainModel {
    package enum Atom: CaseIterable {
        case h1, h2, h3, h4, h5, prv1, prv2, pub1, pub2, n1, n2
        @TLAName("NoHashVal") case noHash
        @TLAName("NoBlockVal") case noBlock
        package static var defaultValue: Self { .noHash }
    }

    /// A block. The tag field is the published `type` string; the other fields are the published record fields.
    @TLATag("type")
    package enum Block: Hashable, Sendable {
        case genesis(account: Atom, balance: Int)
        case send(previous: Atom, balance: Int, destination: Atom)
        case open(account: Atom, source: Atom, rep: Atom)
        case receive(previous: Atom, source: Atom)
        case change(previous: Atom, rep: Atom)
    }

    package struct Signature: Hashable, Sendable {
        package let data: Atom
        package let signedWith: Atom
    }
    package struct SignedBlock: Hashable, Sendable {
        package let block: Block
        package let signature: Signature
    }
    /// What the hash function gives for a hash: nothing yet (upstream `NoBlockVal`), or the block it hashes.
    package enum HashEntry: Hashable, Sendable {
        case unused
        case block(Block)
    }
    /// What a ledger holds at a hash: nothing (upstream `NoBlockVal`), or a signed block.
    package enum LedgerEntry: Hashable, Sendable {
        case absent
        case signed(SignedBlock)
    }
    package typealias Ledger = TotalMap<Atom, LedgerEntry>

    /// The block a node appends after one of its account's blocks.
    enum Successor: CaseIterable { case sendBlock, receiveBlock, changeBlock }
    /// The kinds of `Next` step.
    enum Move: CaseIterable { case createGenesis, create, processReceived }

    @TLAName("Hash")
    package let hash: Set<Atom>

    private(set) package var hashFunction: TotalMap<Atom, HashEntry>
    private(set) package var lastHash: Atom = Atom.noHash
    private(set) package var distributedLedger: TotalMap<Atom, Ledger>
    private(set) package var received: TotalMap<Atom, Set<SignedBlock>>

    private static let nodes = Set<Atom>([.n1, .n2])
    private static let privateKeys = Set<Atom>([.prv1, .prv2])
    private static let publicKeys = Set<Atom>([.pub1, .pub2])
    private static let genesisBalance = 3

    private var balances: ClosedRange<Int> { 0...Self.genesisBalance }
    private var keyPair: TotalMap<Atom, Atom> {
        #choose(from: TotalMap<Atom, Atom>.all(from: Self.privateKeys, to: Self.publicKeys)) { mapping in
            Self.publicKeys.allSatisfy { key in Self.privateKeys.contains { signer in mapping[signer] == key } }
        }
    }
    private var ownership: TotalMap<Atom, Atom> {
        #choose(from: TotalMap<Atom, Atom>.all(from: Self.nodes, to: Self.privateKeys)) { mapping in
            Self.privateKeys.allSatisfy { key in Self.nodes.contains { node in mapping[node] == key } }
        }
    }
    private var freeHashes: Set<Atom> { hash.filter { h in hashFunction[h] == HashEntry.unused } }

    init(hash: Set<Atom>) {
        self.hash = hash
        hashFunction = TotalMap(keys: hash, repeating: HashEntry.unused)
        distributedLedger = TotalMap(keys: Self.nodes, repeating: TotalMap(keys: hash, repeating: LedgerEntry.absent))
        received = TotalMap(keys: Self.nodes, repeating: Set<SignedBlock>())
    }

    /// Whether `b` opens an account: a genesis or an open block.
    private static func isAccountBlock(_ b: Block) -> Bool {
        switch b {
        case .genesis, .open: true
        case .send, .receive, .change: false
        }
    }

    /// The block before `b` in its account's chain. An account block has none.
    @TLAName("ParentHash")
    private static func parentHash(_ b: Block) -> Atom {
        switch b {
        case .send(let previous, _, _): previous
        case .receive(let previous, _): previous
        case .change(let previous, _): previous
        case .genesis, .open: Atom.noHash
        }
    }

    /// The account an account block opens. Other blocks open none.
    @TLAName("AccountOf")
    private static func accountOf(_ b: Block) -> Atom {
        switch b {
        case .genesis(let account, _): account
        case .open(let account, _, _): account
        case .send, .receive, .change: Atom.noHash
        }
    }

    /// The account that owns the chain through `blockHash`. An absent block has no owner.
    @TLAName("PublicKeyOf")
    private static func publicKeyOf(_ ledger: Ledger, _ blockHash: Atom) -> Atom {
        func owner(_ h: Atom) -> Atom {
            switch ledger[h] {
            case .absent: Atom.noBlock
            case .signed(let signed): isAccountBlock(signed.block) ? accountOf(signed.block) : owner(parentHash(signed.block))
            }
        }
        return owner(blockHash)
    }

    /// Whether `b` names a source send block: an open or a receive block.
    private static func hasSource(_ b: Block) -> Bool {
        switch b {
        case .open, .receive: true
        case .genesis, .send, .change: false
        }
    }

    @TLAName("SourceHash")
    private static func sourceHash(_ b: Block) -> Atom {
        switch b {
        case .open(_, let source, _): source
        case .receive(_, let source): source
        case .genesis, .send, .change: Atom.noHash
        }
    }

    /// The block a send block at `h` follows. Anything else at `h` follows nothing.
    private static func sendPrevious(_ ledger: Ledger, _ h: Atom) -> Atom {
        switch ledger[h] {
        case .absent: Atom.noHash
        case .signed(let signed): parentHash(signed.block)
        }
    }

    /// The balance a send block at `h` leaves. Anything else at `h` sends nothing.
    private static func sendBalance(_ ledger: Ledger, _ h: Atom) -> Int {
        switch ledger[h] {
        case .absent: 0
        case .signed(let signed): sentBalance(signed.block)
        }
    }

    private static func sentBalance(_ b: Block) -> Int {
        switch b {
        case .send(_, let balance, _): balance
        default: 0
        }
    }

    @TLAName("BalanceAt")
    private static func balanceAt(_ ledger: Ledger, _ start: Atom) -> Int {
        func balance(_ h: Atom) -> Int {
            switch ledger[h] {
            case .absent: 0
            case .signed(let signed):
                switch signed.block {
                case .genesis(_, let amount): amount
                case .open: 0
                case .send(_, let amount, _): amount
                case .receive(let previous, let source):
                    balance(previous) + balance(sendPrevious(ledger, source)) - sendBalance(ledger, source)
                case .change(let previous, _): balance(previous)
                }
            }
        }
        return balance(start)
    }

    /// Whether `b` is a send block addressed to `account`.
    private static func isSend(_ b: Block, to account: Atom) -> Bool {
        if case .send(_, _, account) = b { true } else { false }
    }

    /// Whether the ledger holds a send block addressed to `account` at `h`.
    private static func isSendAt(_ ledger: Ledger, _ h: Atom, to account: Atom) -> Bool {
        switch ledger[h] {
        case .absent: false
        case .signed(let signed): isSend(signed.block, to: account)
        }
    }

    /// Whether `entry` holds a block that opens `account`.
    private static func entryOpens(_ entry: LedgerEntry, _ account: Atom) -> Bool {
        switch entry {
        case .absent: false
        case .signed(let signed): isAccountBlock(signed.block) && accountOf(signed.block) == account
        }
    }

    /// Whether `entry` holds a block whose source is `source`.
    private static func entryHasSource(_ entry: LedgerEntry, _ source: Atom) -> Bool {
        switch entry {
        case .absent: false
        case .signed(let signed): hasSource(signed.block) && sourceHash(signed.block) == source
        }
    }

    @TLAName("HashOf")
    private func hashOf(_ b: Block) -> Atom {
        let entry = HashEntry.block(b)
        return hash.contains(where: { h in hashFunction[h] == entry })
            ? #choose(from: hash) { h in hashFunction[h] == entry }
            : #choose(from: freeHashes) { _ in true }
    }

    private mutating func broadcast(_ b: Block, _ signer: Atom) {
        let h = hashOf(b)
        let message = SignedBlock(block: b, signature: Signature(data: h, signedWith: signer))
        received = TotalMap(keys: Self.nodes) { node in received[node].union([message]) }
        lastHash = h
        hashFunction[h] = HashEntry.block(b)
    }

    private mutating func createGenesisBlock() throws {
        let key = try #oneOf(Self.privateKeys)
        let b = Block.genesis(account: keyPair[key], balance: Self.genesisBalance)
        let h = hashOf(b)
        let signed = SignedBlock(block: b, signature: Signature(data: h, signedWith: key))
        distributedLedger = TotalMap(keys: Self.nodes) { node in
            TotalMap(keys: hash) { slot in slot == h ? LedgerEntry.signed(signed) : distributedLedger[node][slot] }
        }
        lastHash = h
        hashFunction[h] = HashEntry.block(b)
    }

    private mutating func createBlock() throws {
        let node = try #oneOf(Self.nodes)
        let ledger = distributedLedger[node]
        let signer = ownership[node]
        let account = keyPair[signer]
        let opensAccount = try #oneOf([true, false])
        if opensAccount {
            let rep = try #oneOf(Self.publicKeys)
            let src = try #oneOf(hash)
            try #when(ledger[src] != LedgerEntry.absent)
            try #when(Self.isSendAt(ledger, src, to: account))
            broadcast(Block.open(account: account, source: src, rep: rep), signer)
        } else {
            let prev = try #oneOf(hash)
            try #when(ledger[prev] != LedgerEntry.absent && Self.publicKeyOf(ledger, prev) == account)
            let successor = try #oneOf(Successor.allCases)
            switch successor {
            case .sendBlock:
                let recipient = try #oneOf(Self.publicKeys)
                let amount = try #oneOf(balances)
                try #when(amount <= Self.balanceAt(ledger, prev))
                broadcast(Block.send(previous: prev, balance: amount, destination: recipient), signer)
            case .receiveBlock:
                let src = try #oneOf(hash)
                try #when(ledger[src] != LedgerEntry.absent)
                try #when(Self.isSendAt(ledger, src, to: account))
                broadcast(Block.receive(previous: prev, source: src), signer)
            case .changeBlock:
                let rep = try #oneOf(Self.publicKeys)
                broadcast(Block.change(previous: prev, rep: rep), signer)
            }
        }
    }

    private mutating func processReceivedBlock() throws {
        let node = try #oneOf(Self.nodes)
        let message = try #oneOf(received[node])
        let b = message.block
        let ledger = distributedLedger[node]
        let h = hashOf(b)
        let signer = keyPair[message.signature.signedWith]
        try #when(message.signature.data == h)
        switch b {
        case .genesis:
            // A received genesis block is never processed.
            try #when(false)
        case .open(let account, let source, _):
            try #when(ledger[source] != LedgerEntry.absent)
            try #when(Self.isSendAt(ledger, source, to: account))
            try #when(signer == account)
            let accountAlreadyOpen = hash.contains(where: { x in Self.entryOpens(ledger[x], account) })
            try #when(!accountAlreadyOpen)
        case .send(let prev, let amount, _):
            try #when(ledger[prev] != LedgerEntry.absent && Self.publicKeyOf(ledger, prev) == signer)
            try #when(amount <= Self.balanceAt(ledger, prev))
        case .receive(let prev, let src):
            try #when(ledger[prev] != LedgerEntry.absent && Self.publicKeyOf(ledger, prev) == signer)
            try #when(ledger[src] != LedgerEntry.absent)
            try #when(Self.isSendAt(ledger, src, to: signer))
            let sourceAlreadyReceived = hash.contains(where: { x in Self.entryHasSource(ledger[x], src) })
            try #when(!sourceAlreadyReceived)
        case .change(let prev, _):
            try #when(ledger[prev] != LedgerEntry.absent && Self.publicKeyOf(ledger, prev) == signer)
        }
        distributedLedger[node][h] = LedgerEntry.signed(message)
        received[node].remove(message)
        lastHash = h
        hashFunction[h] = HashEntry.block(b)
    }

    @TLAName("Next") @Action
    package mutating func next() throws {
        if !freeHashes.isEmpty {
            let move = try #oneOf(Move.allCases)
            switch move {
            case .createGenesis:
                try #when(lastHash == Atom.noHash)
                try createGenesisBlock()
            case .create:
                try createBlock()
            case .processReceived:
                try processReceivedBlock()
            }
        }
    }

    /// Upstream `IsBlock`: every field of `b` lies in its range. The `type` tag is proven by the enum.
    @TLAName("IsBlock")
    private func isBlock(_ b: Block) -> Bool {
        switch b {
        case .genesis(let account, let balance):
            Self.publicKeys.contains(account) && balance == Self.genesisBalance
        case .open(let account, let source, let rep):
            Self.publicKeys.contains(account) && hash.contains(source) && Self.publicKeys.contains(rep)
        case .send(let previous, let balance, let destination):
            hash.contains(previous) && balances.contains(balance) && Self.publicKeys.contains(destination)
        case .receive(let previous, let source):
            hash.contains(previous) && hash.contains(source)
        case .change(let previous, let rep):
            hash.contains(previous) && Self.publicKeys.contains(rep)
        }
    }

    @TLAName("IsSignedBlock")
    private func isSignedBlock(_ b: SignedBlock) -> Bool {
        isBlock(b.block) && hash.contains(b.signature.data) && Self.privateKeys.contains(b.signature.signedWith)
    }

    private func validHashEntry(_ entry: HashEntry) -> Bool {
        switch entry {
        case .unused: true
        case .block(let b): isBlock(b)
        }
    }

    private func validLedgerEntry(_ entry: LedgerEntry) -> Bool {
        switch entry {
        case .absent: true
        case .signed(let signed): isSignedBlock(signed)
        }
    }

    private func validNodeContents(_ node: Atom) -> Bool {
        let ledger = distributedLedger[node]
        return Set(ledger.keys) == hash
            && hash.allSatisfy { h in validLedgerEntry(ledger[h]) }
            && received[node].allSatisfy { b in isSignedBlock(b) }
    }

    @TLAName("TypeInvariant") @Invariant
    var typeInvariant: Bool {
        Set(hashFunction.keys) == hash
            && hash.allSatisfy { h in validHashEntry(hashFunction[h]) }
            && (hash.contains(lastHash) || lastHash == Atom.noHash)
            && Set(distributedLedger.keys) == Self.nodes
            && Set(received.keys) == Self.nodes
            && Self.nodes.allSatisfy { node in validNodeContents(node) }
    }

    /// Whether the block at `h`, if any, is signed with the key of the account that owns its chain.
    private func validSignature(_ ledger: Ledger, _ h: Atom) -> Bool {
        switch ledger[h] {
        case .absent: true
        case .signed(let signed):
            signed.signature.data == h && keyPair[signed.signature.signedWith] == Self.publicKeyOf(ledger, h)
        }
    }

    @TLAName("SafetyInvariant") @Invariant
    var safetyInvariant: Bool {
        Self.nodes.allSatisfy { node in hash.allSatisfy { h in validSignature(distributedLedger[node], h) } }
    }

    /// What tells two states apart: every node's ledger and the blocks each node received.
    package struct LedgersAndMessages: Hashable, Sendable {
        package let ledgers: TotalMap<Atom, Ledger>
        package let received: TotalMap<Atom, Set<SignedBlock>>
    }

    @StateView
    var ledgerAndMessages: LedgersAndMessages {
        LedgersAndMessages(ledgers: distributedLedger, received: received)
    }
}

package enum NanoBlockchainChecks {
    package typealias Run = NanoBlockchainModel.Machine.ValidationScenario

    private static func run(_ name: String, _ configuration: NanoBlockchainModel.Machine.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeInvariant, .SafetyInvariant], view: .ledgerAndMessages)
    }
    package static var small: Run { get throws { run("Small", .init(hash: [.h1, .h2, .h3])) } }
    package static var medium: Run { get throws { run("Medium", .init(hash: [.h1, .h2, .h3, .h4])) } }
    package static var large: Run { get throws { run("Large", .init(hash: [.h1, .h2, .h3, .h4, .h5])) } }
}
