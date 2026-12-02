// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ServeAnalysisCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "ServeAnalysisCore", targets: ["ServeAnalysisCore"])],
    targets: [
        .target(name: "ServeAnalysisCore", path: "Sources/ServeAnalysisCore"),
        .testTarget(name: "ServeAnalysisCoreTests", dependencies: ["ServeAnalysisCore"], path: "Tests/CoreTests")
    ]
)
