# dsh-qq-uia

让 DeepSeek Harness 直接读你本机的 QQ。

不用 NapCat、不用协议登录、不用扫码挂机器人——走的是 Windows 无障碍接口（UI Automation），操作你**已经登录的那个 QQNT**。装上以后，AI 能看会话列表、读消息、发消息；后台还有个投递器，把白名单里发来的话递进它的会话。

- 平台：Windows 10/11
- 依赖：QQNT（9.9.x 测过）、PowerShell 5.1（系统自带）、DeepSeek Harness
- 没有构建步骤，没有 npm 依赖

## 提供什么

**四个工具**

| 工具 | 作用 |
| --- | --- |
| `qq_list` | 列当前会话（名字 + 最后一条预览 + 未读数） |
| `qq_read` | 读某个会话最近的消息；不给会话名就读当前打开的 |
| `qq_send` | 真的发一条消息出去 |
| `qq_focus` | 把 QQ 切到某个会话（不读不发） |

**后台投递器**：每 N 秒看一次白名单会话，读到新话就按你选的「投递方式」送出去。它在进程外跑（一个隐藏的 PowerShell），Host 里有个看门狗盯着心跳，死了会自己拉起来。

**设置页**：DSH → 设置 → **QQ 投递**。白名单、主人、轮询间隔、投递方式，都在那儿改。

## 最重要的一件事

QQ 必须带 `--force-renderer-accessibility` 启动，否则无障碍树里只有窗口外壳，什么都读不到——表现为「读不到 QQ」，很容易以为插件坏了。

```powershell
.\launch-qq.ps1
```

这个脚本会找到 QQNT 并用正确的参数启动它。开着 QQ 的时候它不会硬重启，会告诉你先退出。

## 安装

```powershell
git clone https://github.com/kfgju/dsh-qq-uia.git
cd dsh-qq-uia
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

`install.ps1` 做三件事（想先看它要干什么就加 `-DryRun`）：

1. 在 profile 的 `package.json` 依赖里加一条 `"@local/dsh-qq-uia": "link:<仓库路径>"`
2. 把 `@local/dsh-qq-uia` 加进 `dsh.profile.bundles`，这样它的 `cordis.patch.yml` 才会被应用
3. 在 `node_modules\@local\dsh-qq-uia` 建 junction 指到这个仓库，顺手用 DSH 自带的 pnpm 对齐一次锁文件

然后**重启 DSH**，插件就是启用状态。

手动装就是把上面三步自己做：

```powershell
# profile 一般在 %USERPROFILE%\.dsh\profiles\<名字>
$profile = "$env:USERPROFILE\.dsh\profiles\desktop"

# 1+2：改 profile 的 package.json（dependencies 加 link:，dsh.profile.bundles 加 "@local/dsh-qq-uia"）
# 3：建 junction
New-Item -ItemType Junction `
  -Path "$profile\node_modules\@local\dsh-qq-uia" `
  -Target "<仓库路径>"
```

装到别的 profile 加 `-Profile <名字>`，装在自定义位置加 `-ProfileDir <目录>`。想撤掉就把 `package.json` 里那两行删掉、删 junction、删状态目录。

## 第一次用

1. 退出 QQ，用 `.\launch-qq.ps1` 重新启动。
2. 打开 DSH → 设置 → **QQ 投递**：
   - **白名单**：要读哪些会话，一行一个，名字要和 QQ 列表里一字不差
   - **主人**：哪几个名字算「你本人」。你的话按本人递，别人的话带说话人、按外人递
   - **轮询间隔**：5–600 秒，默认 20
3. 投递方式先选 **只写文件**，跑几分钟看看 `%LOCALAPPDATA%\dsh-qq-watch\delivered.log`——确认能读到话，再换成鱼包桥或你自己的地址。
4. 让 AI 试一句：`qq_list`。

设置页最底下有一栏 **安装包**：当前版本、`下载 zip`、`Release`、`仓库`，还有「检查新版」——它去 GitHub 查最新 tag，和你装的对一下，差着就提示。版本号和仓库地址是插件从自己的 `package.json` 读的，改了就跟着变。

## 投递方式

| 方式 | 干什么 | 什么时候用 |
| --- | --- | --- |
| `fish` | POST `{text}`（本人）或 `{text, guest, speaker}`（别人）到 `http://127.0.0.1:17888/say` | 装了[大肥鱼](https://github.com/ssamurias/dsh-fish) 之类的鱼包，想让 AI 直接看见并回话 |
| `http` | POST `{text, chat, speaker, guest, at}` 到任意地址，2xx 算送达 | 接到自己的服务、webhook、其他 agent |
| `log` | 追加一行到 `delivered.log`，谁都不打扰 | 先看看它能读到什么；或者只做归档 |

递进去的样子：

```
## 这次

他跟你说话了

11:17 大肥鱼，喵～
```

## 它记得什么

`%LOCALAPPDATA%\dsh-qq-watch\` 下面：

| 文件 | 内容 |
| --- | --- |
| `state.json` | 白名单、主人、间隔、投递方式、代看门狗用的端口 |
| `seen.json` | 已经递过的话（按指纹记，剥掉「昨天 21:13」这类时间前缀） |
| `watch.log` | 投递器日志 |
| `beat.txt` | 心跳，Host 的看门狗看它活着没 |
| `delivered.log` | `log` 模式下递出去的内容 |

`seen.json` 是为了不重复发：进程重启、过了零点、消息正文前缀变了，都不会把旧话再递一遍。

## 故障排查

**「读不到 QQ（窗口关了或缩到托盘？）」**
QQ 没带无障碍参数启动，或者缩在托盘里没窗口。退出 QQ，用 `launch-qq.ps1` 重开。

**「XX 不在白名单，跳过」**
设置页的白名单里的名字和 QQ 列表里的对不上。打开 QQ 看一眼确切写法，一个字都别差。

**投递器没在跑**
Host 每 20 秒看一次 `beat.txt`，心跳停了会在 45–65 秒内重新拉起，`watch.log` 里有一行「看门狗：心跳停了，重新拉起」。如果一直起不来，看 `watch.log` 最后几行。

**设置页打不开**
Host 的配置接口从 17899 开始，被占了就顺延到 17903。设置页会自己探。

**发消息会抢前台**
发送是「切窗口 → 剪贴板粘贴 → 点发送」。同一时间只应该有一个操作者；有人在键盘上打字的时候不要让它发。

## 隐私与安全

- 全程只在本机：插件不联网、不上报，也不碰 QQ 协议。
- 它读的是你已经看得见的东西——白名单里所有人的消息，包括别人私聊你的。白名单只该放你愿意让 AI 看见的会话。
- 后台投递器是一个隐藏的 PowerShell 进程，日志和状态都在 `%LOCALAPPDATA%\dsh-qq-watch\`。
- 发送功能真的会发出消息，发出去撤不回。

## 卸载

1. 插件管理里关掉 `include:qq-uia`（或删掉 profile 里那个 junction）
2. 删掉 `%LOCALAPPDATA%\dsh-qq-watch\`

## 许可

MIT
