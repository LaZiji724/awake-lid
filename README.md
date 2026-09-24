# ChatGPT Awake

macOS 菜单栏智能防休眠工具的阶段 0 验证工程。当前**没有**发布可用的合盖保护 App；只有独立的验证程序。

## 当前阶段

先验证 M3 MacBook Air + macOS 27 + 外接电源 + 无外接显示器合盖时本地进程持续执行，以及系统配置能可靠恢复。阶段 0 验收前不开发正式菜单栏 App。

## 构建

```bash
swift build
swift run awake-test 15
swift run awake-recovery status
```

`awake-test` 只创建普通 idle sleep assertion，**不**代表合盖保护。`continuous-execution-test` 用于将来经过确认的真机合盖测试，不要在未经现场准备时把日志当作合盖成功证据。

## 当前系统注意事项

2026-09-24 初次检查时，`pmset -g` 显示 `SleepDisabled 1`；晚些时候外接电源断开后读到 `0`。本项目没有修改它。每次实验都必须重新读取真实基线，不可将任一值当成固定默认值。

独立恢复工具位于 `Tools/AwakeRecovery`，构建后可运行 `.build/debug/awake-recovery`。使用方法、紧急手动恢复步骤见 [Docs/Recovery.md](Docs/Recovery.md)。如未来实验需要写入 `pmset disablesleep`，会在取得明确授权后执行。

持续执行测试使用 `.build/debug/continuous-execution-test OUTPUT.jsonl 2 [DURATION_SECONDS]`，之后用 `.build/debug/heartbeat-analyze OUTPUT.jsonl` 分析；省略时长会一直运行，传入时长则自动结束。保存 `pmset -g log` 输出后，用 `.build/debug/sleep-log-analyze PMSET_LOG START_ISO8601 END_ISO8601` 检查对应时段的睡眠事件。日志包含本机进程与时间信息，已通过 `.gitignore` 排除。合盖实验只在明确通知你开始后进行。

Test A/B/C 的准备、步骤和证据判定见 [Docs/Testing.md](Docs/Testing.md)。上盖状态采样用于证明物理状态，不单独证明本地程序持续运行。
