# 编译和安装（免费 Apple ID）

## 准备

- Mac：Xcode（App Store 安装后打开一次，同意协议）、Homebrew、`brew install xcodegen`
- Xcode → 设置 → Accounts：登录你的 Apple ID，会出现一个 Personal Team（免费）
- iPhone：用数据线接 Mac，点“信任此电脑”；设置 → 隐私与安全性 → 开发者模式，打开并重启

## 编译 Rime 引擎和词库

```bash
./scripts/setup-rime.sh
```

它会从官方源码交叉编译 librime 1.18.0（合并 librime-predict 联想插件）和依赖库，再下载雾凇拼音、把官方联想数据转成简体、在 Mac 上预先编译好词库，放到 `Vendor/rime/` 和 `Keyboard/RimeShared/`。这两个目录不进 Git。键盘资源约 80 MB。

只想更新词库时：`./scripts/setup-rime.sh data`。

> 为什么不用别人编好的 iOS 版 librime？这个键盘开了“完全访问”，能看到你打的每一个字，所以引擎全部从官方源码自己编译，不用来路不明的二进制。

## 配置

```bash
cp .env.local.example .env.local
```

填三项：

- `DEVELOPMENT_TEAM`：Xcode → 设置 → Accounts 里 Personal Team 的 ID
- `BUNDLE_PREFIX`：例如 `com.yourname`
- `DEVICE_ID`：`xcrun devicectl list devices` 查到的 UDID

服务端地址在 `Shared/Config.swift`。

## 编译安装

```bash
./build.sh install            # 装到 .env.local 里的手机
./build.sh install <UDID>     # 装到另一台手机
```

## 手机上

1. 设置 → 通用 → VPN 与设备管理：信任你的开发者证书。
2. 设置 → 通用 → 键盘 → 键盘 → 添加新键盘：选 CapsKeyboard，再点进去打开“允许完全访问”。
3. 打开一次 CapsVoice，允许“本地网络”。
4. 在任意输入框按住地球键切到 CapsKeyboard。第一次按住说话会请求麦克风权限。

## 免费签名的限制

- **每 7 天过期**，到期后 App 打不开，重新 `./build.sh install` 即可，键盘设置和学习数据都保留。
- 每台手机都要接到 Mac 上装一次；同一个账号可以装多台手机。
- 每台手机最多同时装 3 个自签名的 App；每 7 天最多新建 10 个 App ID（同一个 Bundle ID 重装不占新名额）。
- 免费账号能用 App Group（主 App 和键盘共享数据），这一点我在真机上验证过；不能用 iCloud、推送、TestFlight。

## 不建议的做法

网上有共享开发者证书、“企业签”“超级签”之类的服务。不建议用：违反苹果的开发者协议，证书常被吊销；更重要的是要把 App 交给陌生人签名，而这个键盘能看到你输入的所有内容。如果身边有朋友有付费开发者账号，让他把你加进他的团队才是正规做法。
