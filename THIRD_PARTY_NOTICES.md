# 第三方组件和许可

本仓库自己的代码使用 MIT 许可（见 LICENSE）。下面这些第三方组件**不在仓库里**，由 `scripts/setup-rime.sh` 在你的电脑上从官方来源下载、编译，打包进你自己装的 App。分发编译好的 App 时，请遵守它们各自的许可证。

| 组件 | 用途 | 许可证 | 来源 |
|---|---|---|---|
| librime 1.18.0 | 拼音输入引擎 | BSD-3-Clause | https://github.com/rime/librime |
| librime-predict | 联想插件 | BSD-3-Clause | https://github.com/rime/librime-predict |
| librime-predict 联想数据 data-1.0 | 联想词数据（essay + octagram 生成，本项目用 OpenCC 转成简体） | 随上游 | 同上 Releases |
| 雾凇拼音 rime-ice | 词库和输入方案 | **GPL-3.0** | https://github.com/iDvel/rime-ice |
| LevelDB | 用户词典存储 | BSD-3-Clause | https://github.com/google/leveldb |
| marisa-trie | 词典索引 | BSD-2-Clause 或 LGPL-2.1（二选一） | https://github.com/s-yata/marisa-trie |
| yaml-cpp | 配置解析 | MIT | https://github.com/jbeder/yaml-cpp |
| OpenCC | 简繁转换（库、联想数据转换） | Apache-2.0 | https://github.com/BYVoid/OpenCC |
| Boost（只用头文件） | librime 依赖 | Boost Software License 1.0 | https://www.boost.org |

不打包进 App、只是对接或用来构建的：

- **CapsWriter-Offline**：语音识别服务端，本项目只按它的协议写了客户端，不包含它的代码。https://github.com/HaujetZhao/CapsWriter-Offline
- **XcodeGen**：从 `project.yml` 生成 Xcode 工程。https://github.com/yonaskolb/XcodeGen

`rime/rime_ice.custom.yaml` 和 `rime/default.custom.yaml` 是本项目写的补丁配置（去掉需要 Lua 的组件、加联想），按 MIT 提供。

## 历史记录说明

2026-12-11 之前的一次提交（021158b）误把编译好的引擎库（`Vendor/rime/lib/*.a`，BSD 许可）和 Rime 官方的几个旧配置、词库文件（`Keyboard/RimeShared/`，来自 rime-prelude〔LGPL-3.0〕和 rime-pinyin-simp）一起提交了。之后的版本已从仓库中删除并加入忽略列表，它们只留在那次的历史记录里；其中不包含雾凇拼音。上游来源：https://github.com/rime/rime-prelude 、https://github.com/rime/rime-pinyin-simp 。
