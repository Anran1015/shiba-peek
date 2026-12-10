# Shiba Peek · 柴犬桌宠

macOS 14+ 原生桌宠。黑柴、赤柴、胡麻柴和白柴都戴棕色画家贝雷帽，头像基准宽 44.8 pt，实际大小沿用已保存的滑杆设置。当前构建适用于 Apple Silicon Mac。

## 使用

右键柴柴或点菜单栏爪印，顶部可直接选择任务来源、毛色和大小。六个玩法按钮分两列排列，蜜黄色表示当前模式。点另一个按钮即可切换。

- 双击 Shiba Peek.app。默认贴在屏幕右侧，直接以纯桌宠模式运行，无需安装或登录 Codex。
- 右键点狗或按住 Control 点狗，在「毛色」一行选择黑柴、赤柴、胡麻柴或白柴。蜜黄色外圈标出当前毛色。拖动「大小」滑杆可以在 100% 到 200% 之间实时缩放；100% 对应上一版的 125%，默认大小为 120%。应用会记住颜色和大小。
- 鼠标移到脸上时会眨一次眼，约 190 毫秒后睁开。移开再回来可再次触发。贴边时还会多探出一点头。打开 macOS 的「减少动态效果」后会保持睁眼。
- 点一下贴边头像，柴犬会趴在桌面上，用前腿垫着下巴，卷尾偶尔轻快地摇几下。移开鼠标后仍会停在原地。
- 趴在桌面时，两只眼睛会看向鼠标，光标移到桌宠窗口外也会跟随。点到脸上眨眼时仍会记住光标方向。
- 柴犬趴在桌面时，双击脑袋或贝雷帽可以轻拍它。它会闭眼压耳、甩头，再轻抖两下尾巴。开启系统「减少动态效果」时会短暂闭眼。
- 桌面空闲三分钟后，柴犬会歪头闭眼。即使有 Codex 任务，也可以点「打个盹」让它入睡。任务气泡会照常更新。点柴犬或选「趴下休息」即可叫醒。
- 选择「自己玩球」，柴犬会用前爪拨球，绕到另一侧拨回来。它玩一到两个来回就趴下休息。趴在桌面安静约两分钟时也有机会开始。按住滚动的球可直接拖动投掷；玩球时可以在右键菜单换色、调大小。
- 要看任务，在菜单顶部的「任务来源」一行选择 Codex 或 GHCP（GitHub Copilot）。开启后，在桌面上点柴犬或点状态气泡可查看任务。点卡片外面、气泡或卡片上的减号都能收起卡片。选「一边儿去」后，鼠标悬停在贴边的柴犬上也能看任务，直接点击柴犬仍可把它带到桌面。
- 右键柴犬或点菜单栏爪印，选「找自由」开始在当前屏幕走动，右键选「趴下休息」可停下。找自由沿用右键滑杆的大小，站立、走路和爬墙以原来头像的头宽为准。任务提醒照常冒泡；单击查看任务、打开菜单或开启「减少动态效果」时会停步。走路或爬墙时可直接拖动柴犬。松手后它会从新位置保持原方向继续，选择「一边儿去」会贴到距离自己较近的屏幕边缘。
- 找自由时，柴犬会在当前高度持续朝前走。遇到能通过的普通 App 窗口，它从近侧爬上去，穿过窗顶，从另一侧回到原来的高度继续朝前；窗口关闭或最小化时也会在当下高度继续。走到屏幕尽头，它会沿内侧边框绕一圈，避开菜单栏和 Dock。露出的窗边确实无法通行时才掉头。
- 右键柴犬或点菜单栏爪印选「接球」，球会出现在桌宠爪边。按住球，把落点拖到同一屏幕的其他位置并松手，柴犬会快步过去叼球，再送回起投点。桌面的其他位置照常可点。右键可直接切换到其他模式，点任务气泡可以打开任务卡。
- 狗头和菜单栏显示同一个状态。数字表示需要回复、批准或查看异常的聊天数。成功完成的聊天显示绿勾，优先于仍在运行的聊天，点开任务卡即确认这次提醒。完成结果会保留到收起卡片；如果还有聊天在运行，头顶会恢复三个点。任务卡保留每个聊天各自的状态。
- 拖动柴犬可选择停驻位置，重新打开应用时会恢复。普通停驻时，拖到屏幕左右边缘可收回；也可右键选择「一边儿去」。菜单栏的爪印也可以切换停驻和贴边。

选择 GitHub Copilot 时，柴犬读取独立桌面 App 中 **This computer** 的本机会话。点击任务行会打开对应的 Copilot 聊天。切换来源会切换任务卡和绿勾，各自的未读记录单独保存。

运行、完成和已读状态直接只读查询本机 Codex 数据。当前 Mac 上已验证能读到运行中的任务。不会修改 Codex 会话、自动批准操作、上传任务数据或启用开机启动；不需要辅助功能、屏幕录制权限或图片生成账户。

## 输入 / 批准提醒

可选的 Dev Box 审批沿用本机已保存的 SSH 别名。要配置，在退出桌宠后运行 `defaults write local.anran.shibapeek codexApprovalSshAlias -string "my-devbox"`，将 my-devbox 换成 Codex 实际使用的别名，再启动桌宠并选择 Codex。仅在 Codex 已连接该主机时，柴犬才会使用这个 SSH 配置，读取当前账户的待审批任务。首次使用时别名为空，运行 `defaults delete local.anran.shibapeek codexApprovalSshAlias` 并重启桌宠即可关闭。远端需要 Python 3 和 Codex 的 app-server 控制套接字。每个等审批的聊天算一条，点任务行会回到对应主机的聊天。处理审批、断开 Dev Box 或切换任务来源后，提醒会收起。

桌宠从本机 Codex 的问题记录、回复编号和当前轮次的工具状态识别待回答的问题。每个等你回复的聊天算一个数字；同一组问题答完后清除。实时连接可用时，也识别 Codex 的 waitingOnUserInput 和 waitingOnApproval 标记。

桌面版通过本机数据读取状态时，命令和文件操作的审批提醒使用 Codex 的 PermissionRequest 钩子。安装器 tools/install_hooks.py 支持 --apply 和 --script；脚本路径指向 App 内的 Contents/Resources/shiba_status_hook.py。

**在 Codex CLI 输入 /hooks**，审阅并信任命令指向 Shiba Peek.app/Contents/Resources/shiba_status_hook.py 的条目。然后在桌面版新开一个聊天，触发一次需要你批准的操作。[官方 Hooks 说明](https://learn.chatgpt.com/docs/hooks)

钩子只保存会话 ID、调用 ID、事件类型和时间；不保存提示词、命令、工具参数或回复，也不输出允许/拒绝决定。并行工具调用按 ID 区分，避免无关工具完成就清除另一个待批准提醒。

## 构建和检查

使用 Python 3 运行 tools/build.py 构建并临时签名应用；运行 tools/test_hooks.py 测试钩子。Swift 测试使用 swift test。

Swift 6.4 的 Command Line Tools 若未自动找到 Testing 宏，可给 swift test 添加 -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing。沙箱环境下可通过 --scratch-path 设置可写构建目录。没有第三方包依赖。

## 给其他 Mac 用户发布

GitHub 下载的 Mac 包采用 ZIP 格式。当前无公证的版本在首次打开时可能要求系统授权。确认来自本仓库并核对发布页的 SHA256SUMS.txt 后，可按 [Apple 的首次打开指引](https://support.apple.com/zh-cn/102445) 操作。

维护者公开分发公证版需要有效的 Apple Developer Program 团队、带私钥的 **Developer ID Application** 证书和已保存在钥匙串的 notarytool 凭据配置。构建后运行以下命令，把证书名称和配置名称换成本机实际值。

```sh
python3 tools/notarize.py ".build/app/Shiba Peek.app" --identity "Developer ID Application: NAME (TEAMID)" --profile "shiba-notary" --output "dist/Shiba-Peek-Mac.zip"
```

脚本给 App 副本添加带时间戳的 Hardened Runtime 签名。收到 Apple 的 Accepted 结果后，它附加票据，并在重新解压的副本上验证票据、签名和 Gatekeeper。成功后再将输出的 ZIP 及其 SHA-256 上传至发布页。[Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## 复用与兼容性

- [CodexSoftMicro](https://github.com/raylax/CodexSoftMicro)，MIT，版本 81d71670b4eb70a8972dd1db63bcbfeb45a9a506：IPC 传输、状态解析、排序及原测试。
- [DIY AI Desktop Pet](https://github.com/CalebLiu/diy-ai-desktop-pet)，MIT，版本 2197d64ba8409dd9d226fe8b397d5b6c34141820：贴边交互和透明像素命中方案。
- 柴犬图形、贝雷帽、当前界面、本机元数据兼容层和钩子为本次实现。原许可保存在 Notices，也包含于 App 内。

旧 IPC 在当前 Codex 桌面构建上没有运行，因此使用本地状态库和官方 Hooks。内部 SQLite 表结构可能随 Codex 更新而变化；本应用尚不能声称与官方 Mini 完全等价。当前种子查询最多检查最近的 500 个顶层聊天。

本机临时签名，未经过 Apple 公证；尚未在其他 Mac 验证。
