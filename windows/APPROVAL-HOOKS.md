# Windows 桌宠的命令审批提醒

开启任务状态后，柴犬会读取本机 Codex 的聊天索引、问题回复和当前轮次的工具记录。明确发出的权限请求可以直接显示「等待批准」。普通命令进入审批流程时，Codex 可能只通过 `PermissionRequest` 钩子提供请求 ID。这类提醒可以按以下步骤启用。

1. 将带有 `tools` 文件夹的 Windows 包完整解压到固定位置，在此目录打开 PowerShell。以下命令使用本机 Python 3。
2. 运行 `py -3 .\tools\install_hooks.py` 预览配置。确认后运行 `py -3 .\tools\install_hooks.py --apply`。安装器会合并桌宠钩子，并备份原有的用户级 `hooks.json`。
3. 在 Codex CLI 输入 `/hooks`，审阅并信任指向该目录 `tools\shiba_status_hook.py` 的条目。然后在 Codex 桌面版新开聊天。

同一聊天并行等待多个批准时，气泡只算一个聊天。钩子记录聊天、轮次、请求 ID 和时间，不保存命令或回复内容，也不作审批决定。缺少可关联请求 ID 的事件会被忽略。若移动安装目录，请从新位置重新运行安装器并审阅路径。

源码检出中的两个脚本位于 `mac/tools/`。在仓库根目录运行 `py -3 .\mac\tools\install_hooks.py --apply` 会注册该源码位置。用户级配置见 [Codex Hooks](https://learn.chatgpt.com/docs/hooks)。
