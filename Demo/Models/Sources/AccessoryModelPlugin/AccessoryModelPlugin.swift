import AccessoryPolicy
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

// Link the same ResetPolicy used by the app.
@main @TLAModelPlugin(ResetPolicy.self)
struct AccessoryModelPlugin {}
