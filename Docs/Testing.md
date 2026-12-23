# 阶段 0 真机测试流程

本流程只用于验证 M3 MacBook Air 在无外接显示器、连接 AC 时合盖后的本地执行情况。菜单栏 App 已建立，但必须通过本流程的真机门槛后，才能标记为完整验收。

## 开始前

1. 将 Mac 放在通风的桌面上，连接 AC，并让上盖保持打开。
2. 确认 `system_profiler SPDisplaysDataType` 只列出内建屏幕。
3. 读取 `pmset -g batt`、`pmset -g` 和 `.build/debug/awake-recovery status`。不要沿用上次的电源基线。
4. 本轮采样应确认电源为 AC、上盖为 open、恢复日志与当前 `SleepDisabled` 一致。
5. 不要在本流程中自行改变 `pmset`。如候选值不是预期值，先暂停并说明当前值、拟执行的命令、恢复值、风险和手动恢复步骤，等待用户明确授权。

## Test A：合盖 5 分钟

当前 heartbeat 工具将电源和 IOPM 上盖状态一并写入 JSONL。开始记录后立即合盖，至少保持 5 分钟；5 分钟后打开上盖。然后等待 7 分钟采样进程自然结束，以便日志同时记录闭合和重新打开：

```bash
swift build
.build/debug/continuous-execution-test /tmp/chatgptawake-testA.jsonl 2 420
```

进程运行期间可通过终端中的每条 heartbeat 看见 `AC=... lid=...`。若上盖已打开而进程还在运行，应保持 AC 和屏幕条件不变，待 420 秒到期。若机器已睡眠，采样程序会中断；唤醒后不应把缺失记录补成连续执行。

检查 heartbeat：

```bash
.build/debug/heartbeat-analyze /tmp/chatgptawake-testA.jsonl
```

检查睡眠日志覆盖同一测试时间窗：

```bash
pmset -g log > /tmp/chatgptawake-testA-pmset.log
.build/debug/sleep-log-analyze /tmp/chatgptawake-testA-pmset.log START_ISO8601 END_ISO8601
```

将两个占位符替换为 heartbeat 分析器报告的实际测试开始与结束时间，使用 ISO 8601 格式，例如 `2026-09-24T15:18:11Z`。分析器会报告日志是否完整覆盖该窗口，并对唤醒请求中的进程细节做脱敏。

只把以下证据同时成立时判为 Test A PASS：至少连续 5 分钟的 heartbeat 明确记录 `lid=closed`；无异常间隔或睡眠时钟差；对应 `pmset` 时间窗没有 Sleep/DarkWake/Wake 事件；测试前后 AC、外接显示器和 `SleepDisabled` 均有记录。上盖状态未知、日志覆盖不足或用户实际合盖时间不明，一律判为 INCONCLUSIVE。

原始日志保存在 `/tmp`，包含本机时间和进程信息，不要提交到 Git。分析后按需删除。

## Test B 与 Test C

Test A PASS 后才可依次进行 30 分钟 Test B 和 2 小时 Test C。两项都使用相同采样工具与判定条件，实际闭合期间分别至少 30 分钟和 2 小时，并保存每轮的开始/结束时间、heartbeat 分析、睡眠日志分析及电源/显示器/设置快照。前一阶段失败或证据不完整时，不开始后一阶段。

推荐使用编排脚本，避免遗漏证据：

```bash
Tools/run_clamshell_test.sh testB-30m 1800
Tools/run_clamshell_test.sh testC-2h 7200
```

脚本会在 `$TMPDIR` 创建证据目录；启动记录后按提示合盖，计时结束后打开上盖。脚本只自动判定 heartbeat 和系统睡眠日志，物理合盖时间仍需由现场操作者确认。

## 系统设置恢复验证

真实 `SleepDisabled` 写入及恢复属于独立门槛。执行前先展示当前值、确切拟执行命令、预期改动、保存的恢复值、风险及手动恢复命令，并等待明确授权。写入后须独立读回；恢复后再次读回原值。若当前值与 journal 不符，工具应拒绝覆盖，先人工查明来源。普通 idle-sleep assertion 的成功不替代此验证。

## 实际 Codex 任务

只有 A、B、C 通过后，才启动带本地文件变化和明确执行日志的 Codex 任务进行合盖验证。通过条件是任务在闭合期间有连续本地进展，并与 heartbeat、sleep log、电源状态及上盖采样相互印证；云端任务完成状态不作为本地执行证据。
