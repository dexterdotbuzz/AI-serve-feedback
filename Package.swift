// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ServeAnalysisCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "ServeAnalysisCore", targets: ["ServeAnalysisCore"])],
    targets: [
        .target(name: "ServeAnalysisCore", path: "Sources/ServeAnalysisCore"),
        .testTarget(name: "ServeAnalysisCoreTests", dependencies: ["ServeAnalysisCore"], path: "Tests/CoreTests"),
        .target(name: "RallyEngine", path: "Sources/RallyEngine"),
        .testTarget(name: "RallyEngineTests", dependencies: ["RallyEngine", "ServeAnalysisCore"], path: "Tests/RallyEngineTests", resources: [.copy("Fixtures")])
    ]
)
