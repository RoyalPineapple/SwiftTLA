import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion
import UpstreamFormalModules

@main @TLAModelPlugin(ClientCentric.self, KeyValueStoreUtil.self)
struct UpstreamModelPlugin {}
