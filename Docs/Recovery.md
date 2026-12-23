# 阶段 0 恢复办法

`awake-recovery` 是独立命令行程序，不依赖菜单栏 App。恢复日志位于 `~/.local/share/ChatGPTAwake/recovery.json`，目录为 `0700`，文件为 `0600`。工具执行任何系统写入前先原子保存意图；崩溃后再次执行 `restore` 可以根据日志和当前实测值恢复。它只管理 `SleepDisabled`，不修改其他 `pmset` 项。

## 当前基线

2026-09-24 的历史检测曾读到 `SleepDisabled=1`。2026-09-27 用户明确固定空闲基线为 `0`。此后恢复日志的 `originalSleepDisabled` 必须保持为 `0`，保存或刷新操作遇到当前值 `1` 会拒绝执行，不能把运行期值覆盖成基线。Agent 活动且自动保护条件满足时，运行期可以暂时变成 `1`；保护请求结束后恢复工具必须读回验证 `0`。

## 正常使用

在项目目录运行：

```bash
swift build
.build/debug/awake-recovery status
.build/debug/awake-recovery snapshot
.build/debug/awake-recovery refresh
```

`snapshot` 和 `refresh` 只接受固定值 `0`，若当前值为 `1` 会拒绝保存；已存在未完成日志时也会拒绝覆盖。`refresh` 只在当前值为 `0` 且没有未恢复改动时归档旧日志并重建 `0` 基线。将来经授权进行需管理员权限的实验时，先执行 `sudo -v` 取得一次授权，再运行：

```bash
.build/debug/awake-recovery enable --confirmed-system-change
.build/debug/awake-recovery restore --confirmed-system-change
.build/debug/awake-recovery status
```

命令行只以固定参数调用 `/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1` 或恢复到固定基线 `0`；没有任意命令接口。Dashboard 手动操作在确认后可使用 `--interactive-auth`，由 macOS 显示管理员授权对话框；自动保护始终使用非交互模式，不会反复弹窗。授权失效时状态中会提示并保留恢复日志。自动启用失败且读回仍等于 `0` 时，日志会退回可重试状态。`restore` 会读回验证；即使日志此前标记为 `restored`，也会检查实时值，若当前为 `1` 且基线为 `0`，会重新写回并验证 `0`。基线固定为 `0`，不会把 `1` 当作基线。

持续无人值守需要有效的非交互式授权。`Tools/install_pmset_authorization.sh` 会为当前用户安装单独的 sudoers 规则，只开放 `pmset -a disablesleep 0` 和 `pmset -a disablesleep 1` 两个固定命令；安装前可审阅脚本，撤销时运行 `Tools/uninstall_pmset_authorization.sh`。当前机器已安装此规则。

若系统值偏离固定基线，可在接入外接电源后运行 `.build/debug/awake-recovery set-baseline-zero --confirmed-system-change --interactive-auth`。该操作会先检查并保留旧日志，写入并读回验证 `0`，再保存固定 `0` 基线；若存在本工具尚未恢复的改动则拒绝覆盖。

外接电源断开时，若恢复日志表明本应用修改过系统设置，Dashboard 会在配置的缓冲期后尝试恢复。手动和自动开启都适用；恢复失败会每 30 秒重试，电池供电时重启应用会立即续试。重试仍依赖有效的非交互式管理员授权；失败记录会保留，用户可在 Dashboard 手动恢复。
`enable` 在电池供电或电源状态无法确认时直接拒绝；`restore` 不受该限制。

## GUI 消失或工具损坏时的手动恢复

1. 打开终端，运行 `pmset -g | grep SleepDisabled`，查看实时值。
2. 查看 `cat ~/.local/share/ChatGPTAwake/recovery.json` 中的 `originalSleepDisabled` 和 `changedByThisTool`。归档日志可查早前基线；应以**对应本次实验**的日志为准。
3. **只有**日志表明本工具把原始 `0` 改成 `1`，且你确认没有其他程序随后接管此设置，才手动执行 `sudo /usr/bin/pmset -a disablesleep 0`。
4. 再运行 `pmset -g | grep SleepDisabled`，确认读回原值。如果读回与预期不同，不要继续盲目切换；保留日志以排查。
5. 初查值 `1` 已因外部变化变为 `0`，但本项目没有做过设置写入。仅凭当前 `0` 或旧归档日志，不应执行任何“恢复”写入。

若日志丢失或被删除，**不要猜测原值**。核对实验前记录和其他电源管理软件；无法确认时先停止后续实验。

## 异常路径

- `enableIntent`：可能在系统写入前或写入后崩溃。`restore` 读取当前状态，若仍是原值则标记完成；若是本工具目标值则写回原值并验证。
- `restoreIntent`：可能在恢复命令前或后崩溃。再次执行 `restore` 是幂等操作。
- 当前值与日志预期不符：工具拒绝覆盖外部改动，需人工核对。
- Mac 重启、App 被删除：日志独立保存；手动步骤仍可执行。不能仅假设重启自动清除该设置。
