# Shiba Peek · 柴犬桌宠

macOS 14+ 原生桌宠。黑柴、黄柴和白柴都戴棕色画家贝雷帽，默认头像宽 44.8 pt。当前构建适用于 Apple Silicon Mac。

## 使用

- 双击 Shiba Peek.app。默认贴在屏幕右侧。
- 右键点狗或按住 Control 点狗，选择「黑柴」「黄柴」或「白柴」。拖动「大小」滑杆可以在 125% 到 250% 之间实时缩放。应用会记住颜色和大小。
- 鼠标移到脸上时会眨一次眼，约 190 毫秒后睁开。移开再回来可再次触发。贴边时还会多探出一点头。打开 macOS 的「减少动态效果」后会保持睁眼。
- 点一下贴边头像，柴犬会趴在桌面上，用前腿垫着下巴，卷尾轻快地摇动。移开鼠标后仍会停在原地。
- 趴在桌面时，两只眼睛会看向鼠标，光标移到桌宠窗口外也会跟随。点到脸上眨眼时仍会记住光标方向。
- 在桌面上点柴犬或点状态气泡可查看任务。再次点柴犬或点卡片上的减号可收起卡片。
- 数字气泡：需要回复、批准或查看异常的任务数。
- ✅：成功完成且在 Codex 中尚未查看的任务。
- 拖动柴犬可选择停驻位置，重新打开应用时会恢复。拖到屏幕左右边缘或右键选择「回到屏幕边缘」可收回。菜单栏的爪印也可以切换停驻和贴边。

运行、完成和已读状态直接只读查询本机 Codex 数据。当前 Mac 上已验证能读到运行中的任务。不会修改 Codex 会话、自动批准操作、上传数据或启用开机启动；不需要辅助功能、屏幕录制权限或图片生成账户。

## 输入 / 批准提醒

桌宠从本机 Codex 的问题记录、回复编号和当前轮次的工具状态识别待回答的问题。每个等你回复的聊天算一个数字；同一组问题答完后清除。实时连接可用时，也识别 Codex 的 waitingOnUserInput 和 waitingOnApproval 标记。

桌面版通过本机数据读取状态时，命令和文件操作的审批提醒使用 Codex 的 PermissionRequest 钩子。安装器 tools/install_hooks.py 支持 --apply 和 --script；脚本路径指向 App 内的 Contents/Resources/shiba_status_hook.py。

**在 Codex CLI 输入 /hooks**，审阅并信任命令指向 Shiba Peek.app/Contents/Resources/shiba_status_hook.py 的条目。然后在桌面版新开一个聊天，触发一次需要你批准的操作。[官方 Hooks 说明](https://learn.chatgpt.com/docs/hooks)

钩子只保存会话 ID、调用 ID、事件类型和时间；不保存提示词、命令、工具参数或回复，也不输出允许/拒绝决定。并行工具调用按 ID 区分，避免无关工具完成就清除另一个待批准提醒。

## 构建和检查

使用 Python 3 运行 tools/build.py 构建并临时签名应用；运行 tools/test_hooks.py 测试钩子。Swift 测试使用 swift test。

Swift 6.4 的 Command Line Tools 若未自动找到 Testing 宏，可给 swift test 添加 -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing。沙箱环境下可通过 --scratch-path 设置可写构建目录。没有第三方包依赖。

## 复用与兼容性

- [CodexSoftMicro](https://github.com/raylax/CodexSoftMicro)，MIT，版本 81d71670b4eb70a8972dd1db63bcbfeb45a9a506：IPC 传输、状态解析、排序及原测试。
- [DIY AI Desktop Pet](https://github.com/CalebLiu/diy-ai-desktop-pet)，MIT，版本 2197d64ba8409dd9d226fe8b397d5b6c34141820：贴边交互和透明像素命中方案。
- 柴犬图形、贝雷帽、当前界面、本机元数据兼容层和钩子为本次实现。原许可保存在 Notices，也包含于 App 内。

旧 IPC 在当前 Codex 桌面构建上没有运行，因此使用本地状态库和官方 Hooks。内部 SQLite 表结构可能随 Codex 更新而变化；本应用尚不能声称与官方 Mini 完全等价。只监听这台 Mac 的本地 Codex 会话。当前种子查询最多检查最近的 500 个顶层聊天。

本机临时签名，未经过 Apple 公证；尚未在其他 Mac 验证。
