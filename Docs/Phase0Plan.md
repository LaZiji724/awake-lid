# 阶段 0 验证计划

## 0A 环境检查

只读采集 `sw_vers`、硬件型号、工具链、显示器、电源和已安装 ChatGPT 的基本信息。避免把硬件 UUID 或用户资料写入仓库。

## 0B 普通防休眠

构建 `awake-test`。运行期间通过 `pmset -g assertions` 核对本进程的 `PreventUserIdleSystemSleep`，结束后确认 assertion 已释放。该测试只证明普通 idle sleep 能被抑制，不证明合盖。

## 0C 合盖机制研究

结合 Apple 文档、系统本地 man page 和开源实现核对 assertion 与 `SleepDisabled` 的作用范围。重点核对 macOS 27 真机行为。初次检查发现 `SleepDisabled 1` 已存在，后来电池供电时读回 `0`；测试前要重新保存当时真实值，并核对是否有其他程序负责该设置。

## 0D 恢复先行

实现独立 `awake-recovery`：快照、状态、只恢复本工具实际改过的配置、读回验证、清晰日志。另写无需主 App 的手动恢复步骤。模拟异常中断和重启后恢复路径。任何写入系统配置前均需用户明确授权。

## 0E–0H 真机测试

依次进行合盖 5 分钟、30 分钟、2 小时和本地 Codex 任务测试。每次均需用户亲自确认外接电源、无外接显示器、通风桌面并物理合盖。用 1–5 秒 heartbeat、wall clock、`mach_absolute_time`、`mach_continuous_time`、PID、`pmset -g log` 共同判断持续执行。任一测试发生真实 sleep 即失败，停止完整 App 开发并写可行性报告。

## Gate

普通 assertion、5 分钟、30 分钟、2 小时、本地 Codex、正常恢复、异常恢复全部有真机证据，才可把正式 App 标记为经过完整验收。当前菜单栏 App 已建立，但不跳过这些真机门槛。
