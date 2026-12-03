# The Swift builder and its compile receiver

A freestanding `#spec` uses normal Swift closure evaluation. The macro expands
to a `TLASpec` initializer with a result-builder closure. The selected scoped
initializer creates a scope, calls `builder(scope)`, assembles the declarations
and body, and returns the spec. The receiver expression in
`try #spec(...).compile()` must finish before the selected instance method
starts. A standalone `let spec = #spec(...)` followed by
`try spec.compile()` reaches that compiler through the value bound by the
earlier statement. This argument uses Swift's documented closure, call and
result-builder semantics as an external language interpretation.
[Swift closures](https://docs.swift.org/latest/documentation/the-swift-programming-language/closures/) ·
[Swift call expressions](https://docs.swift.org/latest/documentation/the-swift-programming-language/expressions/#Function-Call-Expression) ·
[Swift result builders](https://docs.swift.org/latest/documentation/the-swift-programming-language/attributes/#resultBuilder) ·
[Macro expansion](../../../Sources/SwiftTLAPlugin/SpecExpressionMacro.swift#L91) ·
[Eager initializer](../../../Sources/SwiftTLA/TLASpec+Building.swift#L37) ·
[Compile method](../../../Sources/SwiftTLA/SpecCompilation.swift#L1405)

Fix one dynamic invocation and its source, requested configuration and
capture environment. In `FilteredBuilder`, the same source occurrence can
evaluate a different `matches` closure each time through the outer loop.
The tests observe the resulting catalog and compiled successors. The
compile receiver is the concrete, assembled `TLASpec` of that invocation.
The closure itself can finish before assembly (for example, assembly may
still encounter a trap). Record a successful receiver only after assembly.
[Captured filter fixture](../../../Tests/SwiftTLATests/AlgorithmBuilderParsingTests.swift#L878)

The proof uses `StrictCall` twice at this occurrence. Interpret the builder's
normal payload as its returned components together with the post-call scope
used by the initializer. This carries the declarations, parameters, and
checking registers the builder added to that scope. The remaining initializer
work takes that payload and returns the assembled `TLASpec`. The compile
continuation receives that assembled receiver. The proof record carries its
source and capture provenance and the requested configuration for the later
exports. The Swift `compile()` method receives the spec as `self`.
The first call propagates an abrupt exit or divergence before assembly. The
second propagates an abrupt exit or divergence before recording a compile
entry. The environment identity represents this occurrence's capture frame,
including any captured references.

[The builder consumer](SwiftBuilderPreservation.tla) calls the existing
arbitrary-input parent on that assembled receiver and its dynamic invocation
identity, source, configuration, and capture environment. The capstone
defines `CompilerReturns` from the outcome of that exact continuation.
A return is the normal tag and its packet. The parent's totality contract
therefore establishes that the selected continuation returned. Its all-return
contract binds the exact packet in that outcome to the actual compiler
products. Other invocations have their own inputs and outcomes. This
interpretation allows distinct outcomes across invocations of the same
source, including differences induced by captured state and scheduling.
The independent frontend acceptance judgment and all existing compiler
contracts remain premises. When the program uses separate statements, the
source interpretation identifies the same continuation and its receiver
before applying the rule.

A divergent outcome is valid only for a genuinely unbounded evaluation of
the selected invocation. A finite trap or throw has a distinct abrupt
outcome. Current result-builder closure signatures are nonthrowing. The
throw case covers a throwing receiver expression or a throwing operation
surrounding the builder if it exits before compile. A finite prefix, tool
timeout, or cancelled observation establishes neither case. Divergence
propagates through both strict calls and yields no compile entry or packet
of this invocation. Other invocations can enter their own compilers and
return their own packets.

The application of the external Swift language interpretation to
`builder(scope)`, the remainder of the eager initializer, and the selected
compile receiver was reviewed against the implementation above. It remains
an interpretation of Swift source, without a verified interpreter or a
checked projection of real executions to these observations. The compiler
continuation denotes the computation on that exact assembled input. The
existing parent supplies its conditional compiler conclusion for that
continuation, with its usual acceptance, totality, and product-binding
obligations. The integrated `InitialFailureEvidence.prepare` passes an
evaluated and typed scalar specification to the shared paired operation,
`SwiftNativeCompiler.artifacts(for:)`. That caller compares the initializer
projections of the returned Swift against the independent macro capture.
The evaluated numeric enum fixture also retains a full source declaration
table, including unused cases, and the same resolved operand in both
products. Its artifacts are in `evaluated-source-metadata.P4zQ0aiZ`.
The general compiler continuation still needs to bind the host type
context, the actual paired artifacts, and the observed behavior for an
arbitrary returned receiver.
[Paired operation](../../../Sources/SwiftTLANativeCompiler/MacroCompilation.swift#L34) ·
[Scalar production caller](../../../Sources/UpstreamParity/Conformance/InitialFailureEvidence.swift#L119) ·
[Evaluated enum regression](../../../Tests/SwiftTLATests/NativeCodeGenerationTests.swift#L234)
