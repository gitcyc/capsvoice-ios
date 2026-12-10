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
- 我只在一台 iPhone 上测过，没有长期使用的数据，耗电也没测。
- 代码是我在 Claude 的帮助下写的，我一边用一边改，质量参差，请别当成成熟的产品。

## 它怎么工作

iOS 的键盘扩展不能使用麦克风，所以分成两部分：

- **主 App（CapsVoice）**：在后台保持一个录音会话，负责录音、重采样到 16 kHz 单声道，通过 WebSocket 发给你的 CapsWriter 服务端，同时在本机 `127.0.0.1:18765` 开一个很小的回环 HTTP 服务。
- **键盘扩展（CapsKeyboard）**：点一下麦克风调用 `/start`，再点一下调用 `/stop`，拿到识别文字后插入输入框。需要在系统里开启“允许完全访问”。

两者共用一个 App Group。协议细节我对照 CapsWriter-Offline 2.6 的源码核对过。本项目和 CapsWriter-Offline 没有隶属关系，只是按它的协议写了一个 iOS 客户端。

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
3. 打开 CapsVoice，**在前台**允许“本地网络”权限，页面显示已连接服务端。第一次一定要在前台连一次，否则系统不会弹授权，会报“网络离线”
4. 在任意输入框切到 CapsKeyboard，点麦克风说话，再点一次结束

## 已知限制

- 主 App 被系统杀掉后，点键盘上的麦克风会自动拉起 CapsVoice（用 `capsvoice://` 链接，在 iOS 27.2 上实测可用）。但 iOS 没有“自动返回上一个 App”的接口，拉起后要点左上角的返回提示回到原来的 App，再点一次麦克风
- 键盘底部的地球键和系统听写麦克风由系统绘制，第三方键盘去不掉。点了系统麦克风会抢走麦克风，主 App 会自动重试恢复
- 没有边说边出字，说完点结束后才出结果
- 没有文字键盘布局，也没有热词功能（计划中）
- 隐私方面：音频只发往你自己配置的服务端地址；项目本身没有任何统计、上报或第三方网络请求

## 路线图

- [x] 键盘拉起主 App，主 App 被杀后自动恢复（返回原 App 仍需手动）
- [ ] 热词和替换词
- [ ] 服务端地址在 App 内设置
- [ ] 按住说话
- [ ] 每 7 天自动重签

## 反馈

用的时候遇到问题，或者你有更好的做法，欢迎开 issue。我是自己用，更新不一定很快。

## 许可证

MIT，见 [LICENSE](LICENSE)。
