# Phase 0 可行性报告（进行中）

## 设备与系统

MacBook Air M3 (Mac15,12)，macOS 27.0 build 26A428，Apple Silicon arm64。检查时连接外部电源，仅内建显示器。详见 [Environment.md](Environment.md)。

## 当前结论

**5 分钟合盖继续执行已验证，完整长期 Gate 仍未通过。** 当前仓库已包含可构建的菜单栏 App，但本项目尚未修改系统电源设置。初始 `SleepDisabled` 是 `1`；约 22:22 外接电源断开后读到 `0`，原因未确定。不能把任何读回值当作合盖成功证据。

## 已执行测试

| 测试 | 结果 | 证据与限制 |
| --- | --- | --- |
| SwiftPM 编译 | PASS | 阶段 0 命令行工具构建成功；完整 Xcode 未安装 |
| 普通 idle sleep assertion | PASS（创建/释放） | `awake-test 15` 创建 ID 38396；`pmset -g assertions` 运行中列出本进程和原因；结束后该 assertion 消失。该机还有其他程序持有 assertions，不能单凭整机未睡归因 |
| 普通 assertion 异常进程退出 | PASS（无遗留） | `awake-test 60` PID 24943 被 `SIGKILL` 终止后，`pmset -g assertions` 不再列出它；仅证明进程作用域 assertion 清除，不证明系统配置恢复 |
| heartbeat 采样开盖短测 | PASS（采样链路） | 21 秒、11 次、最大间隔 3 秒、时钟差 0；无物理合盖，因此不属于合盖 Test A |
| analyzer 模拟睡眠间断 | PASS（检出能力） | 注入 600 秒 wall/continuous、2 秒 absolute 差异后，分析器报告 600 秒 heartbeat 间隔及 598 秒时钟差，退出码 1 |
| `pmset -g log` 分析器 | PASS（解析器验证） | 解析本机近期 22:10–22:18 电池供电日志，识别出 DarkWake、Sleep Service sleep 与 wake；这是系统历史活动，不是本项目的合盖测试 |
| 恢复快照与无写入路径 | PASS（有限） | 原始 `SleepDisabled 1` 保存至独立日志，`0600` 权限；无系统写入时的 restore 保留原值。外部变为 `0` 后旧日志归档，新日志保存当前 `0`；真正写入/崩溃恢复尚未验证 |
| 合盖 5 分钟 Test A（首次） | INCONCLUSIVE | 6 分钟记录窗口（2026-09-24 23:05:19–23:11:20 CST），PID 37750，181 条 heartbeat；全程记录 AC，最大间隔 3 秒，连续时钟与绝对时钟差 0 秒。该版本没有上盖传感器采样，无法证明当时物理合盖 |
| 合盖 5 分钟 Test A（重测） | PASS | 2026-09-24 23:24:54–23:31:57 CST，PID 42382，421 秒、211 条 heartbeat；211/211 记录均为 AC 且 `AppleClamshellState=closed`，最大间隔 3 秒，continuous-minus-absolute 最大差 0 秒。`pmset` 日志覆盖至 23:32:26，窗口内 Sleep、DarkWake、Wake 均为 0。测试前后均为 AC、`SleepDisabled=1`，只检测到内建显示器。原始日志在 `/tmp`，未提交 |
| 上盖状态采样冒烟测试 | PASS（传感器链路） | 2026-09-24 23:18:11–23:18:14 CST，AC；4/4 条 heartbeat 读取到 IOPM `AppleClamshellState=closed`，最大间隔 1 秒，未见连续性异常。这仅证明采样链路和当时的上盖状态，不证明 5 分钟持续执行 |
| 项目自动化自测入口 | PASS | `swift run project-self-test` 通过 13/13 项，覆盖关键文件、安全确认参数、sudo 非交互模式和 journal 权限；真实物理合盖仍按本文件单独验收 |
| 合盖 30 分钟 | NOT RUN | Test A 未通过前不得执行 |
| 合盖 2 小时 | NOT RUN | Test B 未通过前不得执行 |
| 本地 Codex 合盖任务 | NOT RUN | heartbeat 三阶段尚未通过 |

## 睡眠日志

只读查看 `pmset -g log` 得知本次启动以来 Sleep/Wake 总数后来达到 102。2026-09-24 22:10:17 `DarkWake`、22:10:19 `Sleep Service Back to Sleep`（Using BATT）、22:17:37 `Wake from Deep Idle`（lid/user activity，Using BATT）。这与本项目无关，不能作为合盖方案的成功或失败证据；它证明解析器可识别系统睡眠记录。包含原始进程/唤醒请求标识的本地临时日志已删除。合盖测试后需按具体时间窗与 heartbeat 时间戳对齐。

## 当前限制与待验证问题

Apple 明确说明 `PreventUserIdleSystemSleep` 不能阻止合盖等强制睡眠。第三方 Sleepless 报告 `pmset disablesleep` 可在某些 Apple Silicon/macOS 版本实现合盖运行，但该设置未形成公开 Apple 契约，也未在本机 macOS 27 上实测。初始值已为 `1`，仍须真机验证本机实际行为；真正从 `0` 改为 `1` 再恢复到 `0` 的路径需要另行授权测试。

## 当前系统配置与恢复状态

本项目未执行 `sudo` 或 `pmset` 写入。初查 `SleepDisabled 1`，之后在电池供电时变为 `0`。恢复工具保留前后两份快照；当前不存在本项目需要回滚的系统设置。合盖实验前必须接通外接电源、重新读取并保存当时基线。手动步骤见 [Recovery.md](Recovery.md)。

2026-09-24 22:54 CST 再次核对：Battery Power，电量 88%，`SleepDisabled 0`，只检测到内建 M3 显示器。此时仍未满足合盖测试的电源条件。

2026-09-24 23:00 CST 用户确认接入电源后复查：AC Power，电量 88% 充电中，`SleepDisabled 1`，仍只有内建 M3 显示器。恢复日志已归档先前电池基线并保存此时 AC 基线 `1`；项目未写入系统电源设置。合盖 Test A 尚未开始，等待用户确认物理测试开始。

2026-09-24 23:05–23:11 CST 执行首次 Test A 记录窗口。heartbeat 和 `pmset` 日志没有显示机器睡眠，但当时版本缺少上盖传感器采样，因此该轮只记为 INCONCLUSIVE；临时原始日志不纳入 Git。

2026-09-24 23:18 CST，电源仍为 AC，`SleepDisabled 1`，IOPM 当前报告上盖闭合。3 秒采样冒烟测试的 4 条记录均显示闭合，但不足以证明 5 分钟测试。

2026-09-24 23:24:54–23:31:57 CST 重测 Test A。211 条 heartbeat 全部采样到 AC 和上盖闭合，运行 421 秒；最大心跳间隔 3 秒，时钟差 0。睡眠日志完整覆盖测试窗口且没有 Sleep/DarkWake/Wake。测试结束时再次确认 AC、`SleepDisabled 1`、无外接显示器；IOPM 仍报告合盖。Test A 的本机合盖持续执行通过。开始 Test B 前仍需开盖，并重新核实通风桌面、AC 和内建屏幕条件。
