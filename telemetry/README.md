# 查看 Shiba Peek 使用统计

这个看板供维护者在本机查看。普通启动时，Mac 和 Windows 都会关闭统计并清除待发送的旧计数。要让自己的测试运行计入看板，启动时显式设置 SHIBA_USAGE_STATS=1。

## 在本机接收并查看数据

在仓库根目录运行以下命令，需要 Python 3.9 或以上。接收端默认只监听本机，数据库由服务创建。

```shell
python3 telemetry/usage.py serve --db usage.sqlite
```

先退出桌宠，再在另一个终端指定本次运行的接收地址和统计开关。用常规方式重新打开桌宠即可停止采集。Mac 示例使用默认构建位置。

```shell
python3 mac/tools/build.py
SHIBA_USAGE_STATS=1 SHIBA_TELEMETRY_URL=http://127.0.0.1:8765/v1/daily './Shiba Peek.app/Contents/MacOS/ShibaPeek'
```

Windows 在解压后的桌宠目录运行以下命令。若服务位于另一台机器，请使用其 HTTPS 地址。

```powershell
$env:SHIBA_USAGE_STATS = '1'
$env:SHIBA_TELEMETRY_URL = 'http://127.0.0.1:8765/v1/daily'
.\ShibaPeek.exe
```

### 打开交互看板

在数据库所在的机器运行以下命令，在浏览器打开终端打印的本机地址。默认端口为 8766。选择日期和平台，可查看两项活跃指标、近七天趋势、平台分布、每种毛色和大小的安装数，以及手动和自动行为次数。点击「刷新」读取最新汇总。

```shell
python3 telemetry/usage.py dashboard --db usage.sqlite
```

生成可离线打开的单文件看板时加上 `--output dashboard.html`。查看合成测试库时可加 `--synthetic` 显示「合成验证数据」。导出文件只包含日期和平台级汇总，无每日安装标识。

开启时和每分钟检查是否有新汇总。数据库所在机器上的终端可以打印 CSV，也可以把输出重定向到文件。将示例日期换成要查询的 UTC 日期。

```shell
python3 telemetry/usage.py report --db usage.sqlite
python3 telemetry/usage.py report --db usage.sqlite --day 2026-12-09 --platform windows --action throw
python3 telemetry/usage.py report --db usage.sqlite > usage.csv
```

## 报表口径

每行代表一个 UTC 日期和一个平台。仅包含开启统计并成功送达的安装。每个系统用户的桌宠数据目录算一个安装，清除目录会重置当日身份。

| 字段 | 计数时机 |
| --- | --- |
| running | 当天运行并启用了统计的安装数。启动、开启统计、成功动作或独立的一分钟定时器都可建立当日记录。持续运行跨过午夜会建立新的一天。电脑整天休眠时不回填。 |
| interacting | 当天至少完成下表中一个手动动作的安装数。一个安装每天最多计一次。筛选某个行为时，这两个安装数仍反映当天该平台的总体情况。 |
| wander | 用户成功进入「找自由」。恢复上次保存的模式不计。 |
| fetch | 用户进入「接球」，游戏已就绪。 |
| throw | 一次实际投球开始。拖回取消或球已经在飞时不计。 |
| solo | 用户开始一场「自己玩球」且游戏就绪。每场游戏里的多次拨球只计一场。 |
| nap | 用户让桌宠进入打盹状态。 |
| card | 用户主动打开任务卡。 |
| solo_auto / nap_auto | 桌宠因空闲自动开始的一场玩球或一次打盹。 |
| dock / rest | 通过用户操作贴边或停驻桌面。拖动贴边计入拖动。 |
| head_pat / pet / tilt / wake / drag | 成功开始拍头（含无障碍入口）、单击抚摸眨眼、识别到歪头手势、点醒或完成拖动。 |
| take_ball / keep_solo | 接管自己玩球的球、手动选择继续自动发起的玩球。 |
| card_close / open_codex / open_remote / open_copilot | 主动收卡、系统接受打开本地 Codex、远程 Codex 或 GitHub Copilot 任务的请求。远程任务仅记录固定的动作名称。 |
| source_off / source_codex / source_copilot | 切换到指定任务来源。 |
| preview_idle / preview_working / preview_attention / preview_complete / preview_live | 选择状态预览或返回实时。预览使用模拟状态。 |
| language_system / language_en / language_zh | 用户切换语言选项。 |
| coat_black / coat_golden / coat_sesame / coat_white | 成功改为黑柴、赤柴、胡麻柴或白柴。 |
| size_100 … size_200 | 用户提交最终大小的整数百分比。同一拖动的中间值、拖回原值均不计。 |
| hide / show / quit | 用户通过桌宠菜单隐藏、显示或退出。 |
| update_check / update_check_auto / update_handoff | 成功完成手动或自动版本查询，或成功把更新交给安装器。失败重试和安装过程内部的重新确认不计。 |
| card_hover | 停驻屏幕边缘时，悬停达到阈值并实际打开一次任务卡。 |

自动动作和悬停开卡各自有单独列，均不增加 interacting。重复选择当前设置、失败的启动、鼠标移动、菜单开合及动画帧均不增加动作次数。授权开关本身、被动注视、渲染、任务状态轮询和自动眨眼均不计为用户使用功能。

## 发送与存储

客户端按 UTC 日先在本地累加。网络负载包括日期、平台、当天随机 UUID、同日授权段序号、有限枚举动作的累计次数，以及当前毛色、最终大小和外观修订号。外观分布包含保留默认值的安装，按同日最新授权段和修订号取最后已送达的外观。外观观测不增加互动安装数。旧客户端仍计入活跃数，其外观未知。每天使用独立随机数，服务没有跨日安装标识。计数与任务数据分开存储，负载不含聊天、任务内容、标题、目录、账号、坐标或时间戳。Mac 本地文件位于 `~/Library/Application Support/Shiba Peek/usage.json`，Windows 位于 `%LOCALAPPDATA%\Shiba Peek\usage.json`。

同一日、安装和授权段的累计快照按各动作的最大值原子合并。发送中新增的动作留到下次发送。网络中断、进程重启、丢失确认或旧快照晚到均可重试。客户端保留最近 30 个 UTC 日的队列。关闭统计会取消在途请求，清除所有待发计数并立即停止新采集。已送达的汇总保留。同日重新开启沿用当天的随机标识并开始新的计数段，以免恢复已丢弃的动作或重复计算安装。

接收服务仅提供 `POST /v1/daily`。报表通过本机的只读 SQLite 查询生成。独立的看板端口只监听本机回环地址。应用不写 HTTP 访问日志。数据库保留每日汇总供历史查询。

## 重跑合成验证

在 Mac 上安装 Xcode 和 .NET 9 SDK 后，可从仓库根目录运行下列命令。需要已登录的图形桌面来运行 AppKit 和 WebKit。任选一个新数据库路径，避免混入实际数据。也可以传入 `--platform mac` 或 `--platform windows` 单独运行。

```shell
python3 telemetry/e2e.py --db synthetic.sqlite
python3 telemetry/usage.py report --db synthetic.sqlite
```

测试启动随机端口的临时接收端。Mac 通过菜单、任务卡和 WebKit 投球触发动作。Windows 用实际发货的 C# 统计类注入同一组动作，在 .NET 上执行。测试还会模拟离线重启、服务已写入但确认丢失、重复及乱序发送、同日重新授权，以及两次心跳间跨过 UTC 午夜。Windows 原生 WPF 和 WebView2 菜单、投球计数断言位于 `windows/GameTests/GameSmoke.cs`，在 Windows 图形桌面上运行 `windows/package.ps1` 时执行。

## 为发布版配置地址

仓库没有预设在线接收地址。维护者选定服务后，在构建前将完整 HTTPS URL 单独一行写入 `telemetry/telemetry-endpoint.txt`，Mac 和 Windows 打包脚本会带入该文件。环境变量 `SHIBA_TELEMETRY_URL` 可覆盖打包地址。地址为空时，已开启统计的客户端仅在本地累计。只有回环地址支持 HTTP，客户端拒绝重定向。

面向公网使用时，需指定服务和持久磁盘的所有者、HTTPS 域名及预算。在 HTTPS 反向代理后运行接收端，限制请求大小和速率，并关闭代理的 IP 与请求日志。报表读取权限由数据库文件访问权限控制。接收端允许匿名提交，公开地址收到的计数不能作为经过身份验证的用户数。
