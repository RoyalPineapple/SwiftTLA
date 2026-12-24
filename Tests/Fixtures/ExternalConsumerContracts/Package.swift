// swift-tools-version: 5.9

import PackageDescription

let generatedMachineDependencies: [Target.Dependency] = [
  .product(name: "SwiftTLA", package: "SwiftTLA"),
  .product(name: "SwiftTLAMacros", package: "SwiftTLA")
]

let package = Package(
  name: "ExternalConsumerContracts",
  platforms: [.macOS(.v14)],
  dependencies: [.package(name: "SwiftTLA", path: "../../..")],
  targets: [
    .executableTarget(name: "InvalidEffectRegistration", dependencies: generatedMachineDependencies),
    .executableTarget(
      name: "EffectDelegateConsumer",
      dependencies: generatedMachineDependencies,
      swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
      plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
    ),
    .executableTarget(
      name: "GeneratedTypedSurface",
      dependencies: generatedMachineDependencies,
      swiftSettings: [.enableUpcomingFeature("MemberImportVisibility"), .enableExperimentalFeature("StrictConcurrency"), .unsafeFlags(["-warnings-as-errors"])],
      plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
    ),
    .executableTarget(
      name: "InvalidEffectSessionTransfer",
      dependencies: generatedMachineDependencies,
      swiftSettings: [.enableExperimentalFeature("StrictConcurrency"), .unsafeFlags(["-warnings-as-errors"])]
    ),
    .executableTarget(
      name: "InvalidMutableProcessPopulation",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidDynamicModelName",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidModelNameArgument",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidProcessNameArgument",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidModelClassHost",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidModelActorHost",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidGeneratedStorageAccess",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidModelStoredState",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidObservedModelState",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidTypedDSL",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidTypedDSLUnknownField",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidTypedFacade",
      dependencies: [.product(name: "SwiftTLA", package: "SwiftTLA")]
    ),
    .executableTarget(
      name: "InvalidModelProperty",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidGeneratedRefinementMapping",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidStateDisplayLabel",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "InvalidParameterDisplayLabel",
      dependencies: generatedMachineDependencies
    ),
    .executableTarget(
      name: "ConfiguredPopulationConsumer",
      dependencies: generatedMachineDependencies,
      swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
      plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
    ),
    // Shadows `Int`, `Bool` and `String` in the file of a model, which the gate refuses, so it has no plugin.
    .executableTarget(name: "PrimitiveShadowingConsumer", dependencies: generatedMachineDependencies),
    .executableTarget(
      name: "ProcessConsumer",
      dependencies: generatedMachineDependencies,
      swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
      plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]
    )
  ]
)
