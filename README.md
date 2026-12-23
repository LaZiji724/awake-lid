# 合盖防休眠

macOS 中文菜单栏合盖防休眠工具。当前提供中文 Dashboard、程序管理、自动保护、独立恢复工具和阶段 0 真机验证工具；发布前仍需完成长期合盖验收。

## 当前阶段

应用常驻菜单栏，安装包不显示常驻 Dock 图标；可从菜单栏打开中文 Dashboard。Dashboard 提供状态卡片、控制区、恢复页面、程序与任务监控和操作反馈；只有用户在确认对话框中明确选择后，才会调用恢复工具执行系统设置操作。App bundle 内含独立恢复工具和中文恢复说明。

打开 Dashboard 后，在“程序与任务监控”区域可以逐个配置 ChatGPT、Codex 命令行、Terminal 和自定义 App。每个程序可独立选择前台、程序运行、任务状态或手动模式，并设置不确定状态的保护时长。任一程序条件或 Agent 条件满足、且接入外接电源并保存了 `SleepDisabled=0` 基线后，立即切换到 `1`；所有符合条件的请求消失后恢复到固定基线 `0`。应用切换、启动和退出事件会立即刷新程序状态，并由 5 秒轮询兜底。普通 idle sleep 保护使用原生 IOPM assertion，也可单独手动开启。完整规则见 [Docs/AgentDetection.md](Docs/AgentDetection.md) 和 [Docs/RequirementsAudit.md](Docs/RequirementsAudit.md)。

## 构建

```bash
swift build
swift run project-self-test
swift run awake-test 15
swift run awake-recovery status

# 生成未签名的开发版 .app
Tools/package_app.sh
```

安装到当前用户的 `~/Applications`：

```bash
Tools/package_app.sh
Tools/install_dev_app.sh
open "$HOME/Applications/ChatGPT Awake.app"
```

升级已有开发版时使用显式替换：

```bash
Tools/package_app.sh
Tools/install_dev_app.sh --replace
```

卸载开发版（会移动到 `/tmp`，不直接删除）：

```bash
Tools/uninstall_dev_app.sh
```

运行应用（会打开 Dashboard 主窗口，同时提供菜单栏入口）：

```bash
.build/debug/chatgpt-awake
```

也可以从菜单栏选择“打开控制面板”，或使用 `Command-0` 打开主窗口。

`Tools/package_app.sh` 生成 `dist/ChatGPT Awake.app`。这是本机 ad-hoc 签名开发包，分发前仍需要使用 Developer ID 签名和 notarization。

打包脚本会对本机开发包执行 ad-hoc 签名，便于在当前电脑启动；这不等同于可分发的 Developer ID 签名。安装 App 后，可在“设置”中通过 macOS 登录项服务开启登录启动；开关会显示系统实际状态。开发测试也可显式安装用户级 LaunchAgent：

```bash
Tools/install_launch_agent.sh
```

若使用开发脚本安装，关闭并卸载该 LaunchAgent：

```bash
Tools/uninstall_launch_agent.sh
```

`Tools/uninstall_dev_app.sh` 会在 LaunchAgent 仍存在时拒绝卸载，避免登录启动指向已删除的 App。

`awake-test` 只创建普通 idle sleep assertion，**不**代表合盖保护。`continuous-execution-test` 用于将来经过确认的真机合盖测试，不要在未经现场准备时把日志当作合盖成功证据。

项目恢复基线固定为 `SleepDisabled=0`，不从当前运行值推导或改写。保存/刷新操作只接受实际值 `0`；运行期只有 Agent 活动、外接电源和自动保护条件同时满足时才切到 `1`，保护请求结束后恢复为 `0`。持续无人值守需要有效的非交互式管理员授权；可审阅 [Tools/install_pmset_authorization.sh](Tools/install_pmset_authorization.sh) 安装仅允许当前用户执行 `pmset -a disablesleep 0/1` 的 sudoers 规则，并用对应卸载脚本撤销。当前机器已安装专用规则。

## 当前系统注意事项

2026-09-24 初次检查时，`pmset -g` 显示 `SleepDisabled 1`；晚些时候外接电源断开后读到 `0`。2026-09-27 用户明确要求将 `0` 作为空闲基线；恢复工具经管理员授权写入并读回验证 `0`，然后保存为新基线。当前运行期可能因 Agent 活动临时变为 `1`，恢复目标仍为 `0`。

独立恢复工具位于 `Tools/AwakeRecovery`，构建后可运行 `.build/debug/awake-recovery`。使用方法、紧急手动恢复步骤见 [Docs/Recovery.md](Docs/Recovery.md)。如未来实验需要写入 `pmset disablesleep`，会在取得明确授权后执行。

持续执行测试使用 `.build/debug/continuous-execution-test OUTPUT.jsonl 2 [DURATION_SECONDS]`，之后用 `.build/debug/heartbeat-analyze OUTPUT.jsonl` 分析；省略时长会一直运行，传入时长则自动结束。保存 `pmset -g log` 输出后，用 `.build/debug/sleep-log-analyze PMSET_LOG START_ISO8601 END_ISO8601` 检查对应时段的睡眠事件。日志包含本机进程与时间信息，已通过 `.gitignore` 排除。合盖实验只在明确通知你开始后进行。

Test A/B/C 的准备、步骤和证据判定见 [Docs/Testing.md](Docs/Testing.md)。上盖状态采样用于证明物理状态，不单独证明本地程序持续运行。

长测编排脚本会保存完整证据目录，并自动运行两个分析器：

```bash
# Test B：先完成 Test A，再运行
Tools/run_clamshell_test.sh testB-30m 1800

# Test C：Test B 通过后运行
Tools/run_clamshell_test.sh testC-2h 7200
```

脚本只接受 AC 电源和单一内建显示器，要求合盖前按提示启动记录；证据目录位于 `$TMPDIR`，最终仍需把物理合盖时间与结果一起记入 `Docs/FeasibilityReport.md`。
