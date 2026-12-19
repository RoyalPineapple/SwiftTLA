import GermanProtocolTypes
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(Node.self, CacheState.self, Command.self)
struct UpstreamModelPlugin {}
