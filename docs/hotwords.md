# 热词、替换规则与多设备同步

## 两个文件（与 CapsWriter-Offline 2.6 电脑客户端同格式）

| 文件 | 内容 | 手机 / Mac 怎么用 |
|---|---|---|
| `hot.txt` | 每行一个热词；`|` 后写别名（常被认错的说法）；`~~~` 后写黑名单词 | 每行第一个词作为提示（`context`）交给模型；识别后把别名换成热词，附近有黑名单词就不换 |
| `hot-rule.txt` | 每行 `查找 = 替换`（等号两边有空格），左边是正则，右边可用 `\2`、`\s` | 识别后替换 |

例：

```
Yvonne | Even | 伊文
Claude | cloud | 克劳德 ~~~ weather | 天气
```

CapsWriter 电脑端用音素模糊匹配别名；手机和 Mac 只做别名的精确替换（英文整词、不分大小写），所以常错的说法要写进别名。`hot-server.txt` 是服务端用的，不同步。

## WebDAV 同步

所有设备指向同一个 WebDAV 文件夹（https）。合并按行增删，不整份覆盖：

- 每台设备保存「上次同步时的内容」；本机新增 = 本机 − 上次，本机删除 = 上次 − 本机
- 结果 = 远端内容去掉本机删除的行，再追加本机新增的行
- 上传带 `If-Match`（ETag）；别的设备刚好也在传时会被拦下，重新合并再传
- 改了一行（比如加别名）算作删旧行、加新行；两台设备同时改同一行，两个版本都会保留，需要手动删一个

### iPhone

主 App → WebDAV 同步：填文件夹地址、用户名、密码（密码只存在钥匙串）→ 保存并同步。之后打开 App、改完热词都会自动同步。

### Windows（CapsWriter-Offline 客户端）

用 `scripts/hotword-sync.ps1`（系统自带 PowerShell 即可）：

```powershell
# 第一次：填 CapsWriter 文件夹、WebDAV 地址、用户名密码（密码用 Windows 加密保存）
powershell -ExecutionPolicy Bypass -File hotword-sync.ps1 -Setup
# 每周一上午 9 点自动同步热词、上传语音日记（错过就在开机后补上）
powershell -ExecutionPolicy Bypass -File hotword-sync.ps1 -Schedule
```

CapsWriter 会自动重新读取改过的热词文件。

脚本还会把 CapsWriter 的语音日记（`2026\05\21.md`）上传到 `journal/<设备名>/2026/05/2026-05-21.md`，只传 `.md`，不传 `assets` 录音，只传新增或改过的。日志在 `%APPDATA%\CapsVoiceSync\sync.log`。

### Mac

菜单栏 CapsVoice → WebDAV 设置…；热词文件夹在 `~/Library/Application Support/CapsVoice/hotwords`，菜单里可以直接打开。每 10 分钟自动同步。
