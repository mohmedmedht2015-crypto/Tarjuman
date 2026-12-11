// swift-tools-version:6.0
import PackageDescription
let package = Package(
  name: "Tarjuman",
  platforms: [.macOS("26.4")],
  targets: [.executableTarget(name: "Tarjuman", path: "Sources/Tarjuman",
    swiftSettings: [.swiftLanguageMode(.v5)])]
)
