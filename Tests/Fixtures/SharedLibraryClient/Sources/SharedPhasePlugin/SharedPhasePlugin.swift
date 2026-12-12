import SharedPhaseLibrary
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(SharedPhase.self)
struct SharedPhasePlugin {}
