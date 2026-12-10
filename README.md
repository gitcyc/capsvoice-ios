# CapsVoice：连接自建 CapsWriter 的 iOS 语音输入键盘

一个自用的 iOS 语音输入键盘：手机上点一下麦克风说话，音频发到你自己搭的
[CapsWriter-Offline](https://github.com/H1DDENADM1N/CapsWriter-Offline) 服务端识别，结果直接插入输入框。
识别全部在你自己的服务器上完成，不经过任何云服务。

> 状态：**早期可用（M1）**。主链路已在真机跑通，还有不少地方没做，见下方路线图。
> 本项目与 CapsWriter-Offline 没有隶属关系，只按它的 WebSocket 协议写了客户端（对照 2.6 版核对过）。

## 工作方式

iOS 的键盘扩展不能使用麦克风，所以分两部分：

- **主 App（CapsVoice）**：保持后台录音会话，负责录音、重采样到 16 kHz 单声道、通过 WebSocket 发给 CapsWriter，并在本机 `127.0.0.1:18765` 开一个小的回环 HTTP 服务。
- **键盘扩展（CapsKeyboard）**：只有一个麦克风按钮。点一下调用 `/start`，再点一下调用 `/stop`，拿到识别文字后插入输入框。需要在系统里开启“允许完全访问”。

两者共用一个 App Group。

## 需要什么

- 一台 Mac，装好 Xcode 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）
- 一部 iPhone，已开启开发者模式
- 免费的 Apple ID 即可（Personal Team）；免费签名每 7 天要重新安装一次
- 一台运行 CapsWriter-Offline 服务端的机器，手机和它在同一局域网（或能连通）

## 编译和安装

```bash
cp .env.local.example .env.local   # 填写 TeamID、Bundle 前缀、手机 UDID
# 在 App/CapsVoiceApp.swift 里把 serverURL 改成你的服务端地址
./build.sh install
```

然后在手机上：

1. 设置、通用、VPN 与设备管理里信任你的开发者证书
2. 设置、通用、键盘里添加 CapsKeyboard，并打开“允许完全访问”
3. 打开 CapsVoice，**在前台**允许“本地网络”权限，页面显示已连接服务端
4. 在任意输入框切到 CapsKeyboard，点麦克风说话，再点一次结束

## 已知限制

- 主 App 被系统杀掉后，需要手动再打开一次 CapsVoice
- 键盘底部的地球键和系统听写麦克风由系统绘制，第三方键盘无法去掉；点系统麦克风会抢走麦克风，主 App 会自动重试恢复
- 没有边说边出字，说完点结束后才出结果
- 当前只有语音键盘，没有文字键盘布局
- 耗电还没测

## 路线图

- [ ] 键盘拉起主 App，主 App 被杀后自动恢复
- [ ] 热词和替换词
- [ ] 服务端地址在 App 内设置
- [ ] 按住说话
- [ ] 每 7 天自动重签

## 许可证

MIT，见 [LICENSE](LICENSE)。
