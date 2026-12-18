// swift-tools-version: 6.3
import PackageDescription

// The sensor simulator's logic and its checks. The app in `App/` builds on top of it.
//
// BluetoothEngine is pinned to the same revision as Nadir's `App/project.yml`, so the simulator is
// checked against the decoders the Nadir app actually ships. `PinTests` fails when the two drift apart.
let package = Package(
    name: "SensorSimulator",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "SensorSimulatorKit", targets: ["SensorSimulatorKit"]),
        .library(name: "SensorSimulatorCheck", targets: ["SensorSimulatorCheck"]),
    ],
    dependencies: [
        .package(url: "https://github.com/thomast8/BluetoothEngine", revision: "0cbbcddb29586f68957a250857cf71a77f0cc08a"),
    ],
    targets: [
        // Profiles, frame encoders, the per-connection protocol and the synthetic vitals.
        // Foundation only: no radio, no decoder.
        .target(name: "SensorSimulatorKit"),
        // Runs the simulator's own bytes and GATT through BluetoothEngine, the way Nadir would.
        .target(
            name: "SensorSimulatorCheck",
            dependencies: [
                "SensorSimulatorKit",
                .product(name: "BluetoothEngine", package: "BluetoothEngine"),
            ]
        ),
        .testTarget(
            name: "SensorSimulatorTests",
            dependencies: [
                "SensorSimulatorCheck",
                "SensorSimulatorKit",
                .product(name: "BluetoothEngine", package: "BluetoothEngine"),
            ]
        ),
    ]
)
