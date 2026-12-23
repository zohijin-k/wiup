// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "wiup", platforms: [.macOS(.v14)],
  products: [.executable(name: "wiup", targets: ["wiup"])],
  targets: [
    .target(name: "WiupCore"),
    .executableTarget(name: "wiup", dependencies: ["WiupCore"]),
    .testTarget(name: "WiupCoreTests", dependencies: ["WiupCore"]),
  ]
)
