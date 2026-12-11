# 与 CapsWriter-Offline 2.6 服务端的通信协议

对照 CapsWriter-Offline 2.6 的源码核对过，并在真实服务端上测试。

## 连接

- WebSocket：`ws://<服务器IP>:6016`
- **握手必须带子协议 `binary`**（请求头 `Sec-WebSocket-Protocol: binary`），不带的话服务端直接返回 HTTP 400。
- 所有消息都是 JSON 文本帧。
- 一个连接可以连续做多次识别，每次用新的 `task_id`；同一连接上不要同时进行两次识别。本项目每次识别新建一个连接，用完关闭。

## 客户端发送

没有单独的“开始”消息，第一包音频就算开始。

| 字段 | 类型 | 说明 |
|---|---|---|
| `task_id` | string | 本次识别的 ID，用 UUID |
| `source` | string | 固定 `"mic"` |
| `data` | string | base64 编码的音频：**float32 小端、16 kHz、单声道**。结束包为 `""` |
| `is_final` | bool | `true` 表示音频结束 |
| `time_start` | float | 开始录音的 Unix 时间戳（秒） |
| `seg_duration` | float | 分段长度（秒），桌面客户端用 60 |
| `seg_overlap` | float | 分段重叠（秒），桌面客户端用 4 |
| `context` | string | 给模型的提示词上下文，默认 `""` |
| `language` | string | `auto` / `chinese` / `english` 等 |

结束时发一包 `data: ""`、`is_final: true`。

本项目每 0.2 秒（3200 个采样）发一包。iPhone 和服务器都是小端，float32 数组直接按内存字节编码即可。

## 服务端返回

只在收到 `is_final: true` 之后返回最终结果（按目前的分段设置，没有边说边出字）。

| 字段 | 说明 |
|---|---|
| `task_id` | 对应的任务 ID，**要校验**，不匹配的丢弃 |
| `is_final` | 只处理 `true` 的消息 |
| `text` | 识别文字，已经加好标点、中英文空格、阿拉伯数字 |

发送空的结束包（没有音频）时，服务端也会返回一条 `text: ""` 的结果，客户端要处理空文本。

## 本项目的客户端处理

- 去掉句末标点（`。.，,！!？?、；;`），方便接着输入。
- 热词替换还没做（见路线图）。
