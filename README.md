# CapsVoice：把语音识别留在自己家里的 iOS 输入法

*An iOS keyboard for Chinese: a 26-key pinyin keyboard laid out like Apple's own, plus hold-to-talk dictation that goes to a speech-recognition server you host yourself ([CapsWriter-Offline](https://github.com/HaujetZhao/CapsWriter-Offline)). No cloud, no account. A personal project, shared as is; MIT licensed. Docs are in Chinese; issues in English are welcome.*

## 为什么做这个

我平时以中文为主，中英文夹着说，每天在手机上要输入很多内容。我不想把自己说的每一句话都传到别人的云服务器上，所以在家里一台带显卡的 Linux 机器上搭了 [CapsWriter-Offline](https://github.com/HaujetZhao/CapsWriter-Offline)，用 Qwen3-ASR 模型做语音识别，电脑上用得很顺手。

到了手机上就没有合适的了：现成的 iOS 语音输入法要么识别走云端，要么键盘按键的位置和苹果自带的差一点，我对键位很敏感，一换键盘就老打错。能接自己的服务端、键位又和系统一样的，我没找到，于是自己做了一个：

- **语音**：按住说话，音频直接发到我家里的服务器识别，不经过任何第三方。
- **打字**：26 键拼音，每个按键的位置都按苹果系统键盘实测的尺寸摆放，换过来不用重新适应。

如果你也在意隐私、已经有或愿意搭一台本地语音识别服务，又想在 iPhone 上用，这个项目可能对你有用。欢迎拿去用、改、提问题。

> 这是自用的早期版本，在我自己的两台 iPhone 上每天在用，但很多地方还粗糙，请别当成成熟产品。代码是我在 Claude 的帮助下写的。

## 功能

**语音输入（按住说话）**

- **长按空格（0.2 秒）开始说话，松开结束**，像对讲机。
- 按住时键盘变暗，弹出一张卡片：计时、跟着说话音量实时跳动的声波。手指**上滑出键盘再松开就取消**，不会插入文字。
- **不跳 App**：键盘里直接录音、直接连你的服务端（原理见下文）。说完立即关麦，不会在后台一直录音。
- 识别结果来自你自己的 CapsWriter 服务端：标点、中英文之间的空格、数字转阿拉伯数字都由服务端处理；手机端只去掉句末标点。
- 键盘内录音万一不能用，会自动退回由主 App 录音的后备方式。

**拼音输入**

- 26 键全拼，**按键位置、大小、间距、字母在键里的位置、键盘高度都按苹果系统拼音键盘逐像素实测**，见 [键位适配](docs/keyboard-layout.md)。
- 网址栏、邮箱等输入框会像系统一样换底排（多出 “.”、“@”，换行键变成箭头或“发送”“搜索”）。
- 按键之间没有死角：手指落在两个键的缝里，也会算到最近的那个键，和系统一样；快速连打不丢字。
- 按键气泡、退格长按连删、⇧ 大写、123 数字页、#+= 符号页（中文标点）。
- 拼音像系统一样以带下划线的文字显示在输入框里，候选栏只显示候选字。
- 引擎是 [Rime（librime）](https://github.com/rime/librime)，词库是 [雾凇拼音 rime-ice](https://github.com/iDvel/rime-ice)：
  - **四档词库可选**（主 App 里选，按「应用」生效）：雾凇·完整（58 MB）、精简（28 MB，去掉腾讯词库）、基础（17 MB，默认）、Rime 官方小词库（1.4 MB）。词库越小越快。
  - **联想**：上屏一个词后，候选栏推荐下一个词（[librime-predict](https://github.com/rime/librime-predict)）。
  - **学习**：你选过的词会往前排，学习数据只存在手机上。
  - 中/英切换：**长按 123 键**（系统键盘底排没有这个键，为了键位一致不另占按键）。英文模式下数字、符号页用英文标点。

**隐私**

- 语音只发往你自己设置的服务端地址；打字和学习数据只在手机上。
- 项目本身没有任何统计、上报或第三方网络请求。
- 键盘需要“允许完全访问”，这是 iOS 对能联网、能录音的第三方键盘的要求。代码全部公开，你可以自己检查。

## 适配的手机

| 手机 | 屏宽 | 系统 | 状态 |
|---|---|---|---|
| iPhone 15 Pro Max | 430 pt | iOS 27.2.1 | 键位按截图逐键实测对齐，日常在用 |
| iPhone 17 Pro Max | 440 pt | iOS 27.2.1 | 键位、键盘顶边、字母位置都按截图逐像素核对过，日常在用 |
| 其他 iPhone | — | iOS 17 以上 | 按屏宽自动计算，**没实测过**，可能有一两个点的偏差 |

键位尺寸怎么量出来的、怎么为你的手机核对和微调，见 [docs/keyboard-layout.md](docs/keyboard-layout.md)。

## 它怎么工作

```
 ┌──────────── iPhone ─────────────┐                 ┌──── 家里的 Linux 机器 ────┐
 │ CapsKeyboard（键盘扩展）          │   WebSocket     │ CapsWriter-Offline 服务端   │
 │  ├ 拼音：librime + 雾凇词库       │  （局域网）      │  Qwen3-ASR（GPU）           │
 │  └ 语音：隐藏网页视图录音 ────────┼────────────────▶│  端口 6016                  │
 │        16kHz float32 音频         │◀────────────────┤  返回识别文字                │
 │ CapsVoice（主 App，后备录音）     │                 └────────────────────────────┘
 └─────────────────────────────────┘
```

- iOS 不允许第三方键盘直接用麦克风。本项目的主要做法是：键盘里放一个几乎看不见的网页视图（WKWebView），用网页的录音接口 `getUserMedia` 录音，录音由系统的 WebKit 在它自己的进程里完成，所以不受键盘扩展的限制。音频降到 16 kHz 单声道后，键盘直接用 WebSocket 发给服务端。
  - **这不是苹果的官方接口**，以后的 iOS 版本可能会封掉；开了“锁定模式”大概率不能用。
- 后备方式：主 App（CapsVoice）在后台保持录音，在本机 `127.0.0.1:18765` 开一个回环服务，键盘通过它控制开始和结束。主 App 没在运行时，键盘会用 `capsvoice://` 把它拉起来（iOS 不能自动返回原 App，要点左上角回去）。后备录音空闲 5 分钟自动关闭。
- 和服务端之间的通信协议见 [docs/protocol.md](docs/protocol.md)。本项目和 CapsWriter-Offline 没有隶属关系，只是按它 2.6 版的协议写了一个 iOS 客户端。

## 你需要什么

- 一台 Mac：Xcode、[Homebrew](https://brew.sh)、XcodeGen（`brew install xcodegen`）
- 一部 iPhone（iOS 17 以上），打开开发者模式
- **免费 Apple ID 就够**（Personal Team）。免费签名每 7 天要重装一次，见 [编译和安装](docs/building.md)
- 一台跑 CapsWriter-Offline 服务端的机器，手机和它在同一个局域网。搭建方法见 [在 Linux 上搭服务端](docs/server-linux.md)

## 快速开始

```bash
git clone https://github.com/gitcyc/capsvoice-ios.git && cd capsvoice-ios
./scripts/setup-rime.sh              # 从官方源码编译 Rime 引擎、生成词库（约 2–10 分钟）
cp .env.local.example .env.local     # 填 TeamID、Bundle 前缀、手机 UDID
# 改 Shared/Config.swift 里的 serverURL，换成你的服务端地址
./build.sh install
```

手机上：信任开发者证书 → 设置里添加 CapsKeyboard 并打开“允许完全访问” → 打开一次 CapsVoice，允许“本地网络” → 在任意输入框用地球键切过来。详细步骤见 [docs/building.md](docs/building.md)。

## 已知限制

- “键盘内听写”依赖非官方做法，随时可能失效；失效时会退回主 App 录音，那时要跳一次 App。
- 没有边说边出字，松开后才出结果（CapsWriter 当前的分段设置如此）。
- 出门在外要用自己的 VPN 回家才能用语音；拼音打字不受影响。
- 雾凇拼音里依赖 Lua 脚本的功能暂时没有：日期时间（rq）、计算器、农历、金额大写、以词定字、简繁切换。
- 热词与替换规则（与 CapsWriter 同格式），经 WebDAV 在 iPhone、Windows、Mac 之间增量同步，见 [docs/hotwords.md](docs/hotwords.md)
- Mac 菜单栏语音输入：按住右 Option 说话，见 [docs/mac.md](docs/mac.md)
- 打字日记（默认开启，主 App 里可以关）：把通过本键盘打出的字（语音 🎤 和打字 ⌨️）按天记成 Markdown，上传到你自己填的 WebDAV 的 `journal/<设备名>/`，用来回顾和整理热词。**会记下你打的所有内容**，只传到你自己设置的服务器；不想要就在主 App 里关掉。
- 还没有：快捷短语、九宫格、双拼、表情面板、剪贴板。
- 免费签名每 7 天过期。
- 只在两台 iPhone 上测过，耗电没测。

## 路线图

- [x] 键盘内听写，不跳 App
- [x] 按住说话（浮层卡片、上滑取消）
- [x] 26 键拼音，键位按系统键盘实测
- [x] 雾凇拼音、联想、学习
- [x] 热词总表：CapsWriter 格式，经 WebDAV 在各设备间同步；热词作为提示词交给模型，规则在本机替换
- [ ] 打字记忆和快捷短语在多台设备间同步（经家里的服务器，免费账号用不了 iCloud）
- [ ] 把 Lua 插件编进引擎，恢复雾凇的日期、计算器等功能
- [ ] 服务端地址在 App 里设置
- [ ] Mac 上每周自动重签

## 排查问题

键盘把运行日志写在 App Group 里。手机用数据线接 Mac，在 Mac 上运行（把前缀换成你的 `BUNDLE_PREFIX`）：

```bash
xcrun devicectl device copy from --device <UDID> --domain-type appGroupDataContainer \
  --domain-identifier group.<BUNDLE_PREFIX>.capsvoice \
  --source Library/Preferences/group.<BUNDLE_PREFIX>.capsvoice.plist --destination g.plist
plutil -extract kblog json -o - g.plist      # 键盘日志
plutil -extract audiolog json -o - g.plist   # 主 App 日志
```

常见问题：

- **语音报“网络离线”**：第一次要在前台打开 CapsVoice，允许“本地网络”。
- **候选栏模糊**：iOS 26 起滚动视图默认有边缘模糊，代码里已关掉；如果你改了候选栏，记得保留。
- **键位感觉偏**：用 `scripts/measure-keys.py` 量你手机的系统键盘截图，对照 [键位适配](docs/keyboard-layout.md) 调整。

## 致谢和许可

- 本项目代码：MIT，见 [LICENSE](LICENSE)。
- 引擎、词库、联想数据等第三方组件各有许可证，见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。**雾凇拼音是 GPL-3.0，本仓库不包含它**，由 `setup-rime.sh` 下载到你自己的电脑上，装进你自己的手机。
- 感谢 CapsWriter-Offline、Rime、雾凇拼音、librime-predict、OpenCC 等项目的作者。
- 本项目与苹果、CapsWriter-Offline、Rime、雾凇拼音都没有隶属关系。

更新记录见 [CHANGELOG.md](CHANGELOG.md)。
