import AccessoryPolicy
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(ResetPolicy.self)
struct AccessoryModelPlugin {}
