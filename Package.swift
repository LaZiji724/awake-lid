// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChatGPTAwake",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "awake-test", targets: ["AwakeTest"]),
        .executable(name: "continuous-execution-test", targets: ["ContinuousExecutionTest"]),
        .executable(name: "heartbeat-analyze", targets: ["HeartbeatAnalyze"]),
        .executable(name: "awake-recovery", targets: ["AwakeRecovery"]),
        .executable(name: "sleep-log-analyze", targets: ["SleepLogAnalyze"])
    ],
    targets: [
        .executableTarget(name: "AwakeTest", path: "Prototype/AwakeTest"),
        .executableTarget(name: "ContinuousExecutionTest", path: "Prototype/ContinuousExecutionTest"),
        .executableTarget(name: "HeartbeatAnalyze", path: "Tools/HeartbeatAnalyze"),
        .executableTarget(name: "AwakeRecovery", path: "Tools/AwakeRecovery"),
        .executableTarget(name: "SleepLogAnalyze", path: "Tools/SleepLogAnalyze")
    ]
)
