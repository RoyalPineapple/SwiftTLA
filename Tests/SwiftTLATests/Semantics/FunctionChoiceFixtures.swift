import SwiftTLA
import SwiftTLAMacros

// The same model as Tests/GateTests/Models/FunctionChoice.swift, whose export TLC checks.
// Two maps pair each signer with its own key, as MCNano's KeyPair does. `#choose` takes the one that comes first in
// the order of formal values, in Swift and in TLA+. The dictionaries also differ in their keys, which the order decides.
@TLAModel struct FunctionChoice {
    enum Party: CaseIterable { case signerB, signerA, keyB, keyA }
    private static let signers = Set<Party>([.signerA, .signerB])
    private static let keys = Set<Party>([.keyA, .keyB])
    private(set) var picked = false
    private(set) var pairing: TotalMap<Party, Party> = TotalMap(repeating: .keyB)
    private(set) var shortest: [Party: Int] = [:]
    private(set) var lowest: [Party: Int] = [:]

    private var keyPair: TotalMap<Party, Party> {
        #choose(from: TotalMap<Party, Party>.all(from: Self.signers, to: Self.keys)) { mapping in
            Self.keys.allSatisfy { key in Self.signers.contains { signer in mapping[signer] == key } }
        }
    }

    @Action mutating func pick() throws {
        try #when(!picked)
        picked = true
        pairing = keyPair
        shortest = #choose(from: Set<[Party: Int]>([[.keyA: 1, .keyB: 5], [.keyA: 1], [.keyB: 0]])) { _ in true }
        lowest = #choose(from: Set<[Party: Int]>([[.keyA: 2], [.keyA: 1, .keyB: 5], [.keyB: 0]])) { _ in true }
    }

    @Invariant var picksTheFirstInFormalOrder: Bool {
        !picked || (pairing[.signerA] == .keyA && pairing[.signerB] == .keyB
            && shortest == [.keyA: 1] && lowest == [.keyA: 1, .keyB: 5])
    }
}
