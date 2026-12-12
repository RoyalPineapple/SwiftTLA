import SwiftTLA

// The upstream TLA+ modules the ports' model plugin links (`UpstreamModelPlugin`).

extension KeyValueStoreUtil: TLALinked {
    package static var tlaSwiftName: String { "KeyValueStoreUtil" }
    package static var tlaLinkage: TLALinkage { .formalModule(module) }
}
