import GermanProtocolTypes
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion
import UpstreamFormalModules

@main @TLAModelPlugin(ClientCentric.self, KeyValueStoreUtil.self, Node.self, CacheState.self, Command.self)
struct UpstreamModelPlugin {}
