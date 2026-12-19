import ProjectDescription
import ProjectDescriptionHelpers

let project = Project.demoApp(
    "Camera", displayName: "Camera", identifier: "camera",
    sources: "AVPipelineDemo", library: "AVPipeline",
    permissions: ["NSCameraUsageDescription": "Take photos and record videos from your camera."])
