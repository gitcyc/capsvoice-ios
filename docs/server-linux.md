# 在 Linux 上搭 CapsWriter-Offline 服务端

这是我自己的搭法：家里一台 Linux 虚拟机，直通一张 NVIDIA 显卡，用 Docker 跑 CapsWriter-Offline 2.6 的服务端。你的环境不一样也没关系，只要最后在局域网里有一个能连的 `ws://<服务器IP>:6016` 就行。

## 我的环境（供参考）

| 项目 | 我的配置 |
|---|---|
| 系统 | Ubuntu 24.04（ESXi 上的虚拟机，显卡直通） |
| 显卡 | NVIDIA RTX 3070（服务端只用这一张卡，显存占用约 3 GB） |
| 服务端 | CapsWriter-Offline 2.6 官方发布包 |
| 模型 | Qwen3-ASR-1.7B（q5_k 量化，官方推荐独显使用）；另装 Qwen3-ForcedAligner-0.6B（只有转录文件、要时间戳时才用） |
| 运行方式 | Docker + NVIDIA Container Toolkit |

实测：16.5 秒的中文录音，服务端推理约 0.12 秒；手机发完最后一包到收到结果不到 1 秒。

没有显卡也能跑，CapsWriter 支持 CPU，只是会慢一些，模型也可以换成更小的。

## 步骤

### 1. 装 Docker 和 NVIDIA 支持

- 按 Docker 官方文档装 Docker CE 和 Compose 插件。
- 装 NVIDIA 驱动，再按 NVIDIA 官方文档装 NVIDIA Container Toolkit，然后：

  ```bash
  sudo nvidia-ctk runtime configure --runtime=docker
  sudo systemctl restart docker
  docker run --rm --gpus all nvidia/cuda:13.0.2-base-ubuntu24.04 nvidia-smi   # 能看到显卡就对了
  ```

### 2. 下载服务端和模型

从 [CapsWriter-Offline 的 Releases](https://github.com/HaujetZhao/CapsWriter-Offline/releases) 下载 2.6 版发布包和 Qwen3-ASR 模型，**核对 SHA256 和 GitHub 页面上公布的一致**再用。模型解压到 `models/` 目录。

### 3. 做一个镜像

要点（我踩过的坑）：

- **基础镜像用 CUDA 13**：`nvidia/cuda:13.0.2-cudnn-runtime-ubuntu24.04`。我一开始用 CUDA 12.9，onnxruntime-gpu 1.32 要求 CUDA 13，GPU 加载失败。
- Python 依赖按发布包里的说明装；我用的版本是 Python 3.12、onnxruntime-gpu 1.32、sherpa-onnx 2.0、websockets 17。
- Qwen3-ASR 的解码部分用 llama.cpp（GGUF）。Windows 发布包里自带的 llama 库在 Linux 上不能用，要**用 CUDA 后端自己编译 llama.cpp，版本和发布包里用的那个一致**（看发布说明或库文件里的版本号）。
- 镜像里不需要桌面托盘。

### 4. 改服务端配置

在 `config_server.py` 里（先备份原文件）：

- `enable_tray`：`True` 改成 `False`（服务器上没有桌面）
- Qwen3-ASR 参数里的 `onnx_provider`：`CPU` 改成 `CUDA`
- `log_level`：按需从 `DEBUG` 改成 `INFO`

### 5. compose 示例

```yaml
services:
  capswriter:
    image: capswriter-server:2.6        # 第 3 步做的镜像
    container_name: capswriter-server
    restart: unless-stopped
    ports:
      - "6016:6016"
    volumes:
      - ./models:/app/models:ro         # 模型只读挂载
    logging:
      driver: json-file
      options: { max-size: 10m, max-file: "3" }
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              device_ids: ["0"]         # 只用指定的那张卡；有多张卡时按需改
              capabilities: [gpu]
```

```bash
docker compose up -d
docker logs -f capswriter-server     # 看到模型加载完成、开始监听 6016
```

### 6. 测试

- 在同一局域网的电脑上：`nc -vz <服务器IP> 6016` 能连通。
- 用 CapsWriter 的电脑客户端，把 `config_client.py` 里的 `addr` 改成服务器 IP，说一句话试试。
- 再把本项目 `Shared/Config.swift` 里的 `serverURL` 改成 `ws://<服务器IP>:6016`，编译装到手机。

## 安全建议

- 服务端没有登录验证，**只在局域网里开放 6016 端口**，不要映射到公网。
- 出门在外用 WireGuard 等 VPN 回家，而不是开放端口。
- 给服务器的 IP 在路由器里做固定分配，否则 IP 变了手机就连不上。

## 关于热词

CapsWriter 的热词文件是 `hot-zh.txt`、`hot-en.txt`、`hot-rule.txt`，由**客户端**读取并做替换，服务端本身不替换。所以手机端要自己做（在路线图里）。协议里的 `context` 字段可以把提示词交给模型，打算用来放热词，效果待实测。
