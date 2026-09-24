# 阶段 0 恢复办法

`awake-recovery` 是独立命令行程序，不依赖未来的 GUI App。恢复日志位于 `~/.local/share/ChatGPTAwake/recovery.json`，目录为 `0700`，文件为 `0600`。工具执行任何系统写入前先原子保存意图；崩溃后再次执行 `restore` 可以根据日志和当前实测值恢复。它只管理 `SleepDisabled`，不修改其他 `pmset` 项。

## 当前基线

2026-09-24 初次检查显示 `SleepDisabled 1`。约 22:22，机器改为电池供电后读到 `0`；本项目没有执行任何 `pmset` 写入，不能断定切换原因。工具已将原始 `1` 日志归档，并用 `refresh` 将当前 `0` 保存为新的待实验基线。重新连接电源时还需再次读回与刷新，不能沿用旧值。

## 正常使用

在项目目录运行：

```bash
swift build
.build/debug/awake-recovery status
.build/debug/awake-recovery snapshot
.build/debug/awake-recovery refresh
```

`snapshot` 只读取并保存当前值，已存在未完成日志时会拒绝覆盖。`refresh` 用于外部状态发生变化且本工具没有未恢复的改动时：它先归档旧日志，再保存新基线。将来经授权进行需管理员权限的实验时，先执行 `sudo -v` 取得一次授权，再运行：

```bash
.build/debug/awake-recovery enable --confirmed-system-change
.build/debug/awake-recovery restore --confirmed-system-change
.build/debug/awake-recovery status
```

工具内部只以固定参数调用 `/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1` 或保存的原值；没有任意 shell 命令接口。若 sudo 授权过期，会失败并保留恢复日志，不会假装成功。`restore` 会读回验证，只有确认回到原值才标记完成。原值已是 `1` 时，`enable` 不执行系统写入，`restore` 也不会擅自更改该值。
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
