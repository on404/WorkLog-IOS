// swift-tools-version:5.10
// The shared logic (no UI) as a package, so it builds and tests on Linux too.
// The iPhone and Apple Watch apps are made with XcodeGen from project.yml.
import PackageDescription

let package = Package(
    name: "WorkLogCore",
    products: [.library(name: "WorkLogCore", targets: ["WorkLogCore"])],
    targets: [
        .target(name: "WorkLogCore", path: "Shared/Core"),
        .testTarget(name: "CoreTests", dependencies: ["WorkLogCore"], path: "Tests/CoreTests")
    ]
)
