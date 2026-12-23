# 测试

当前有两类验证：

- `swift run project-self-test`：不依赖 XCTest/Swift Testing 插件，检查关键文件与安全边界，并直接调用 `ProtectionCore` 验证前台、进程、不确定状态超时、仅手动和多来源保护决策。
- `Docs/Testing.md`：真实物理合盖门槛。自动检查不能替代 30 分钟、2 小时和实际任务测试。

本机仅安装 Command Line Tools，测试宏插件不可用，因此没有声明 XCTest/Swift Testing target。获得完整 Xcode 后，可以把 self-test 迁移为标准测试 target；当前自测命令是可重复的 CI 入口。
