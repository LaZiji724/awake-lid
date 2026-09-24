# 阶段 0 电源机制记录

| 机制 | 能做什么 | 合盖限制 | 权限与生命周期 |
| --- | --- | --- | --- |
| `PreventUserIdleSystemSleep` | 阻止用户空闲引起的系统睡眠，允许显示器变暗/休眠 | Apple 明确指出仍可能因合盖、菜单、低电量等原因睡眠 | 普通进程可创建；由创建进程释放，退出后须核对是否残留 |
| `PreventUserIdleDisplaySleep` | 阻止空闲显示器休眠，也间接阻止 idle system sleep | 不等于合盖能力 | 普通 assertion 生命周期 |
| `PreventSystemSleep` / `caffeinate -s` | 在外接电源上阻止部分系统睡眠；系统可选择 Dark Wake | 不作为合盖成功证据，必须实测 | 不要求 GUI 管理员权限；实际作用受电源、系统和热状态限制 |
| `caffeinate -i` | 通过 assertion 阻止 idle sleep | 无法据此认定合盖继续执行 | `caffeinate` 进程或所包装命令退出时结束 |
| `ProcessInfo.beginActivity(.idleSystemSleepDisabled)` | Foundation 层阻止 idle sleep | 无合盖保证 | activity 需结束，进程生命周期内有效 |
| `pmset disablesleep` | 非公开文档中的系统级 SleepDisabled 标志；开源 Sleepless 报告可阻止合盖睡眠 | macOS 27 + 此 M3 机型尚未实测，不能据此宣称成功 | 改动系统设置需要管理员权限；必须先有真实基线和独立恢复手段 |

Apple 文档说明，普通 idle sleep assertion 不会阻止合盖触发的 sleep；电源 assertion 是系统请求，不会覆盖低电量和热保护。`pmset disablesleep` 缺乏 Apple 公开契约，参考项目的结果也不能代替本机实测。

## 参考资料

- [Apple: PreventUserIdleSystemSleep](https://developer.apple.com/documentation/iokit/kiopmassertiontypepreventuseridlesystemsleep)
- [Apple: IOPMAssertionTypes](https://developer.apple.com/documentation/iokit/iopmlib_h/iopmassertiontypes)
- [Apple: forced sleep 与 lid close](https://developer.apple.com/library/archive/qa/qa1340/_index.html)
- [Apple: ProcessInfo activity options](https://developer.apple.com/documentation/foundation/processinfo/activityoptions)
- [Apple: mach_continuous_time](https://developer.apple.com/documentation/kernel/1646199-mach_continuous_time)
- [Sleepless 源码与机制说明](https://github.com/Aboudjem/Sleepless)
