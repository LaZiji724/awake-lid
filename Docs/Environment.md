# Phase 0A — 环境检查（2026-09-24）

仅执行只读检查。硬件 UUID、用户名、代码签名身份等私人信息未写入本文档。

| 项目 | 实测值 |
| --- | --- |
| 设备 | MacBook Air, Mac15,12, Apple M3, 8 GB RAM |
| 系统 | macOS 27.0, build 26A428, Darwin 27.0.0, arm64 |
| 显示器 | 仅检测到内建 Liquid Retina 显示器；没有外接显示器 |
| 当前电源 | AC Power，电池 94% 充电中（检查时） |
| Swift | Apple Swift 6.4，arm64-apple-macosx27.0.0 |
| 开发工具 | Command Line Tools 位于 `/Library/Developer/CommandLineTools`；`swift`、`xcrun`、Swift Package Manager 可用 |
| Xcode | 未安装完整 Xcode；`xcodebuild -version` 报错 |
| 代码签名 | 本机有一份 Apple Development 身份；阶段 0 不依赖签名 |
| `/Applications/ChatGPT.app` | 存在；Bundle ID 为 `com.openai.codex`，版本 `26.917.62051`，build `10789` |
| 项目目录 | `/Users/laziji/Documents/Codex项目/合盖防休眠`，初次检查为空，现已独立初始化 Git |

## 初始电源状态

`pmset -g` 初次检查即显示系统级 `SleepDisabled 1`。这不是本项目设置的，来源尚未确认。`pmset -g custom` 中 AC 和电池 `sleep` 都是 `1`；AC `displaysleep 20`，电池 `displaysleep 0`。不能以 `0` 作为恢复默认值。检查时已有 `UURemote`、`sharingd` 和 `powerd` 的 idle sleep assertions，后续普通防休眠实验不能用整机是否睡眠来单独归因。

`pmset -g log` 在该次启动以来记录 89 次 Sleep/Wake；这只是历史计数，不代表本项目测试结果。真机合盖测试要截取具体时间段的日志并与 heartbeat 对照。

当前交付包为本机 ad-hoc 签名开发版；正式分发仍需 Developer ID 签名和 notarization。登录启动通过用户级 LaunchAgent 显式安装，不需要 sudo。

## 后续环境变化

约 22:22 复测时，机器处于 Battery Power（97% 放电），`pmset -g` 显示 `SleepDisabled 0`。本项目未执行系统设置写入，变化原因尚未确认。初始 `1` 的快照已归档，当前 `0` 保存为新的基线；接通电源准备合盖测试时还要再次读取。

## 构建状态

SwiftPM 已能构建阶段 0 可执行程序。命令行工具路径缺少部分可选 Frameworks 搜索目录，链接器给出警告，但构建成功；不构成完整 Xcode 已安装的证据。
