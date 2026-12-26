# 开发和验证

工程使用 macOS 14 及以上版本的 AppKit，命令行通过 `xcrun swiftc` 编译。请在有图形桌面会话的 Mac 上从工程根目录执行以下命令。完整构建会生成本地资源，随后才能单独运行图形测试。

```sh
./build.sh --universal
Tools/test-classic.sh
Tools/test-loaded.sh
Tools/test-manual.sh
Tools/test-panel.sh
```

| 入口 | 验证范围 |
| --- | --- |
| `./build.sh` | 终端、转发、INI、作业、帮助窗体和接线位置。独立协议场景包含 693 次输入与 140 项检查。 |
| `Tools/test-classic.sh` | 经典菜单、拖选、20 个工具按钮、22 台设备、注释、28 节接线、断线和备份恢复。传入目录可另存界面预览。 |
| `Tools/test-loaded.sh` | 在真实菜单加载的 14 个补充拓扑中输入 515 条命令，核对 51 项关键结果。传入 `--examples 目录` 可导出本轮操作指南。 |
| `Tools/test-manual.sh` | 调用画板鼠标和终端键盘事件处理方法，连接并断开 991 条线，输入 1,864 条操作命令，运行 894 项检查。 |
| `Tools/test-panel.sh` | 从空配置独立进入 128 个阶段，重放先前输入，然后运行本步的 894 项检查并逐一保存、重载。 |

后两组重复检验同一套 894 项判据。图形测试在单独的应用进程内运行，不向桌面发送按键。报告写入 `Verification/`，备份使用临时目录。自动化检查不能代替对实际 Mac 窗口、辅助功能、打印和系统文件对话框的手动检查。

## 修改代码

- `Sources/Board.swift` 与 `Sources/Diagram.swift` 管理接线和 INI。设备编号依赖控件顺序。更改顺序前请检查已有的 INI 能否正常重载。
- `Sources/ClassicCLI.swift` 负责各终端的状态，`Sources/Forwarding.swift` 根据接线和实际配置计算转发。为新功能同时添加成功和失败用例。不要把题号、参考答案或预期输出写入设备判定逻辑。
- `Resources/Course/course.json` 保存分阶段操作和验证条件。`Tools/TestLoaded.swift` 使用菜单拓扑生成 `Resources/Walkthroughs/`。如有改动，请先导出到临时目录并核对差异。
- `Tools/OpenForms.py` 和 `Tools/DrawSymbols.swift` 在构建时生成公开版界面资源。新增图片、文字和测试数据需注明来源并确认可分发。不要提交 Windows 程序、逆向数据库、个人配置或成绩单。

反馈问题时请提供 macOS 版本、架构、软件或课程编号、最少复现步骤、实际与预期现象。附图和存档需移除个人信息和真实网络数据。
