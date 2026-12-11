import SwiftTLA

// The upstream TLA+ modules the ports' model plugin links (`UpstreamModelPlugin`).

extension ClientCentric: TLALinked {
    package static var tlaSwiftName: String { "ClientCentric" }
    package static var tlaLinkage: TLALinkage { .formalModule(module) }
}

extension KeyValueStoreUtil: TLALinked {
    package static var tlaSwiftName: String { "KeyValueStoreUtil" }
    package static var tlaLinkage: TLALinkage { .formalModule(module) }
}
