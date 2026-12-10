# CapsVoice：把语音识别留在自己家里的 iOS 语音输入键盘

*An iOS voice-input keyboard that sends your speech to a speech-recognition server you host yourself ([CapsWriter-Offline](https://github.com/H1DDENADM1N/CapsWriter-Offline)). No cloud, no account. Early, rough, personal project; MIT licensed. English readers: the code is the documentation for now, issues are welcome.*

## 为什么做这个

我平时中文为主，中英文夹着说，每天要在手机上输入很多内容。我不想把自己说的每一句话都上传到别人的云服务器，所以早就在家里搭了一套本地语音识别：用 [CapsWriter-Offline](https://github.com/H1DDENADM1N/CapsWriter-Offline)，在家里一台带显卡的机器上跑 Qwen3-ASR，电脑上用起来很顺手。

问题出在手机上。我试过几款现成的 iOS 语音输入法，要么识别走云端，要么键盘的键位和苹果自带的不一样，我对键位很敏感，打字老按错，用不习惯。能接自己服务端、又能用在 iPhone 上的现成东西，我没找到。

所以我决定自己做一个：手机只负责录音，识别全部交给我家里那台机器，音频不会离开我自己的网络，也不需要给任何服务商注册账号。

如果你和我有一样的需求：在意隐私、已经有或者愿意搭一台本地语音识别服务、想在 iPhone 上用，那这个项目可能对你有用。欢迎拿去用、改、提问题，也欢迎告诉我你踩到了什么坑。

## 现在是什么状态

诚实地说：**这是自用的早期版本，能用，但很粗糙。**

- 主链路已经在我自己的真机上跑通：在任意输入框点键盘上的麦克风，说一句话，点结束，几乎立刻出字。
- 只有一个语音键盘（一个大麦克风按钮加几个小按键），没有完整的文字键盘。打字我继续用苹果自带的键盘，需要说话时用地球键切过来。
- 在 iOS 27.2.1 上，键盘内听写已经能做到不跳 App、说完即关麦。
- 我只在一台 iPhone 上测过，没有长期使用的数据，耗电也没测。
- 代码是我在 Claude 的帮助下写的，我一边用一边改，质量参差，请别当成成熟的产品。

## 它怎么工作

iOS 不允许第三方键盘直接使用麦克风，所以有两条路，键盘会自动选：

- **主路径：键盘内听写（不跳 App）。** 键盘里藏了一个几乎看不见的网页视图（WKWebView），用网页的录音接口 `getUserMedia` 录音。录音由系统的 WebKit 在独立进程完成，所以绕开了键盘扩展的限制。网页把音频降到 16 kHz 单声道 float32，键盘直接通过 WebSocket 发给你的 CapsWriter 服务端，拿到结果后插入输入框。说完就关麦，不会在后台一直录音。
  - 这个思路来自网上对其他 iOS 语音键盘做法的公开分析。**它不是苹果的官方接口**，以后的 iOS 版本可能会被封掉；开启“锁定模式”时大概率不能用。
- **后备路径：主 App 录音。** 如果键盘内听写失败，键盘会改用主 App（CapsVoice）：主 App 保持一个后台录音会话，在本机 `127.0.0.1:18765` 开一个小的回环服务，键盘通过它控制开始和结束。主 App 没在运行时，键盘会用 `capsvoice://` 链接把它拉起来（iOS 不能自动返回，要点左上角回到原 App）。后备录音空闲 5 分钟自动关闭。

两条路都需要在系统里给键盘打开“允许完全访问”。协议细节我对照 CapsWriter-Offline 2.6 的源码核对过。本项目和 CapsWriter-Offline 没有隶属关系，只是按它的协议写了一个 iOS 客户端。

## 需要什么

- 一台 Mac，装好 Xcode 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）
- 一部 iPhone，已开启开发者模式
- 免费的 Apple ID 就够（Personal Team）。免费签名每 7 天要重新安装一次，这是苹果的限制，我还在想办法自动化
- 一台运行 CapsWriter-Offline 服务端的机器，手机和它在同一局域网。出门在外需要自己的 VPN 回家，这点我还没测过

## 编译和安装

```bash
cp .env.local.example .env.local   # 填写 TeamID、Bundle 前缀、手机 UDID
# 在 App/CapsVoiceApp.swift 里把 serverURL 改成你的服务端地址
./build.sh install
```

然后在手机上：

1. 设置、通用、VPN 与设备管理里信任你的开发者证书
2. 设置、通用、键盘里添加 CapsKeyboard，并打开“允许完全访问”
3. 打开一次 CapsVoice，允许“本地网络”权限（后备路径要用）
4. 在任意输入框切到 CapsKeyboard，点麦克风说话，松开结束（按住说话）。第一次会弹麦克风和本地网络授权，都允许

## 已知限制

- 键盘内听写依赖非官方做法，随时可能失效；失效时会退回主 App 录音，那时需要跳一次 App
- 键盘底部的地球键和系统听写麦克风由系统绘制，第三方键盘去不掉。点了系统麦克风会抢走麦克风，主 App 会自动重试恢复
- 没有边说边出字，说完点结束后才出结果
- 没有文字键盘布局，也没有热词功能（计划中）
- 隐私方面：音频只发往你自己配置的服务端地址；项目本身没有任何统计、上报或第三方网络请求

## 路线图

- [x] 键盘拉起主 App，主 App 被杀后自动恢复（返回原 App 仍需手动）
- [x] 键盘内听写，不跳 App
- [ ] 热词和替换词
- [ ] 集成 Rime 拼音（评估中）
- [ ] 服务端地址在 App 内设置
- [x] 按住说话（对讲机模式）
- [ ] 每 7 天自动重签

## 反馈

用的时候遇到问题，或者你有更好的做法，欢迎开 issue。我是自己用，更新不一定很快。

## 许可证

MIT，见 [LICENSE](LICENSE)。
