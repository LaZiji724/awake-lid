# 合盖研究笔记

## 已有证据

1. [Apple IOKit 文档](https://developer.apple.com/documentation/iokit/kiopmassertiontypepreventuseridlesystemsleep) 明确说明 `PreventUserIdleSystemSleep` 只能阻止 idle sleep，仍可能因合盖等原因睡眠。
2. [Apple QA1340](https://developer.apple.com/library/archive/qa/qa1340/_index.html) 将合盖列为 forced sleep，并说明一般 IOKit 方式不能阻止 forced sleep。
3. [Sleepless README](https://github.com/Aboudjem/Sleepless) 报告 `pmset disablesleep` 在 macOS 26.3 的 Apple Silicon 上可用；其 [安全说明](https://github.com/Aboudjem/Sleepless/blob/main/SECURITY.md)指出该参数不在 Apple 的 `pmset(1)` 手册中，且 GUI 产品借助 `/etc/sudoers.d` 的免密授权执行两条精确命令。这是第三方实现与观察，不等于 macOS 27、本机 M3 的验证，也不意味着本项目应照搬安装脚本或授权形式。
4. 本机初查时 `SleepDisabled 1` 已存在，且没有外接显示器。约 22:22 机器变成电池供电后，`SleepDisabled` 读回 `0`；本项目未修改，原因未确定。尚未进行物理合盖实验。

## 下一步

用户重新接通外接电源后先读回 `SleepDisabled` 并更新实验快照。若仍为 `0`，需先获得用户对受控 `sudo pmset -a disablesleep 1` 及恢复命令的明确授权；若自动变为 `1`，可在无本项目系统写入的条件下测试。之后实测合盖 5 分钟，用 heartbeat、双时钟与对应的 `pmset -g log`；测试前后均读回设置。若 5 分钟失败，停止完整 App 开发并记录证据。若成功，再依次 30 分钟、2 小时与本地 Codex，并另外验证受控的设置写入与恢复。

## 系统日志观察（非项目测试）

2026-09-24 22:10:17 `DarkWake`，22:10:19 `Sleep Service Back to Sleep`（Using BATT），22:17:37 `Wake from Deep Idle`（lid/user activity，Using BATT）。这段日志验证了解析器识别真实 sleep/wake 的能力，但不是由本项目启动的合盖测试。
