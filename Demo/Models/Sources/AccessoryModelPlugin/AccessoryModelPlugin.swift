import AccessoryPolicy
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

// The compiler plugin behind `@PortModel` in `AccessoryReset`. It links `ResetPolicy`, so the model and the app call the
// same rule. The model's macro is named `PortModel` because the compiler finds a model only by `TLAModel` or `PortModel`.

@main @TLAModelPlugin(ResetPolicy.self)
struct AccessoryModelPlugin {}
