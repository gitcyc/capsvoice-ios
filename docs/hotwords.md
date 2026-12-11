# 热词、替换规则与多设备同步

## 三个文件（与 CapsWriter-Offline 电脑客户端同格式）

| 文件 | 内容 | 怎么起作用 |
|---|---|---|
| `hot-zh.txt` | 中文热词，每行一个 | 说话时作为提示（`context` 字段）交给模型 |
| `hot-en.txt` | 英文热词（人名、品牌、术语），每行一个 | 同上 |
| `hot-rule.txt` | 替换规则，每行 `左边 = 右边`，左边可写正则 | 识别结果出来后替换 |

`#` 开头的行是注释。

实测（Qwen3-ASR-1.7B，合成语音中英混说）：

| 说的话 | 不加热词 | 加热词 |
|---|---|---|
| 让 Ian 和 Leah 把 Contoso 的样品寄给 Yvonne | 让伊安和莉把康托索的样品寄给伊文 | 让 Ian 和 Leah 把 Contoso 的样品寄给 Even |
| Kai 说 Fabrikam 的报价明天给 Niamh | 说 Fabrikam 的报价，明天给 Niam | Kai 说，Fabrikam 的报价明天给 Niam |

提示词修好大部分；还会错的（上例 Yvonne → Even）加一条规则 `Even = Yvonne`。

## WebDAV 同步

所有设备指向同一个 WebDAV 文件夹（https）。合并按行增删，不整份覆盖：

- 每台设备保存「上次同步时的内容」；本机新增 = 本机 − 上次，本机删除 = 上次 − 本机
- 结果 = 远端内容去掉本机删除的行，再追加本机新增的行
- 上传带 `If-Match`（ETag）；别的设备刚好也在传时会被拦下，重新合并再传

### iPhone

主 App → WebDAV 同步：填文件夹地址、用户名、密码（密码只存在钥匙串）→ 保存并同步。之后打开 App、改完热词都会自动同步。

### Windows（CapsWriter-Offline 客户端）

用 `scripts/hotword-sync.ps1`（系统自带 PowerShell 即可）：

```powershell
# 第一次：填 CapsWriter 文件夹、WebDAV 地址、用户名密码（密码用 Windows 加密保存）
powershell -ExecutionPolicy Bypass -File hotword-sync.ps1 -Setup
# 每 10 分钟自动同步
powershell -ExecutionPolicy Bypass -File hotword-sync.ps1 -Schedule
```

CapsWriter 会自动重新读取改过的热词文件。日志在 `%APPDATA%\CapsVoiceSync\sync.log`。

### Mac

菜单栏 CapsVoice → WebDAV 设置…；热词文件夹在 `~/Library/Application Support/CapsVoice/hotwords`，菜单里可以直接打开。每 10 分钟自动同步。
