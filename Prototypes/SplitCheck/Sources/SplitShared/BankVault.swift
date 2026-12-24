import SwiftTLA
import SwiftTLADeclarations

// Systems/BankVault

@TLAShared
public enum Customer: Int, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case ann = 1, bob
}

@TLAShared
public enum Amount: Int, CaseIterable, Hashable, Sendable, FormalCollectionElement {
    case ten = 10, twenty = 20, thirty = 30
}
