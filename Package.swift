// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChatGPTAwake",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ProtectionCore", targets: ["ProtectionCore"]),
        .executable(name: "chatgpt-awake", targets: ["ChatGPTAwake"]),
        .executable(name: "awake-test", targets: ["AwakeTest"]),
        .executable(name: "continuous-execution-test", targets: ["ContinuousExecutionTest"]),
        .executable(name: "heartbeat-analyze", targets: ["HeartbeatAnalyze"]),
        .executable(name: "awake-recovery", targets: ["AwakeRecovery"]),
        .executable(name: "sleep-log-analyze", targets: ["SleepLogAnalyze"]),
        .executable(name: "project-self-test", targets: ["ProjectSelfTest"])
    ],
    targets: [
        .target(name: "ProtectionCore", path: "Sources/ProtectionCore"),
        .executableTarget(name: "ChatGPTAwake", dependencies: ["ProtectionCore"], path: "App"),
        .executableTarget(name: "AwakeTest", path: "Prototype/AwakeTest"),
        .executableTarget(name: "ContinuousExecutionTest", path: "Prototype/ContinuousExecutionTest"),
        .executableTarget(name: "HeartbeatAnalyze", path: "Tools/HeartbeatAnalyze"),
        .executableTarget(name: "AwakeRecovery", dependencies: ["ProtectionCore"], path: "Tools/AwakeRecovery"),
        .executableTarget(name: "SleepLogAnalyze", path: "Tools/SleepLogAnalyze"),
        .executableTarget(name: "ProjectSelfTest", dependencies: ["ProtectionCore"], path: "Tools/ProjectSelfTest")
    ]
)
