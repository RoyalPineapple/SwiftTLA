import ProjectDescription
import ProjectDescriptionHelpers

let project = Project.exampleApp(
    "Camera", displayName: "Camera", identifier: "camera",
    sources: "AVPipelineExample", library: "AVPipeline",
    permissions: ["NSCameraUsageDescription": "Take photos and record videos from your camera."])
