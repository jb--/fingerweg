// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Fingerweg",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Fingerweg"),
        .testTarget(name: "FingerwegTests", dependencies: ["Fingerweg"]),
    ]
)
