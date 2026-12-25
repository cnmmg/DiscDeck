# DiscDeck

**DiscDeck** 是一款面向 macOS 的原生光驱与光盘刻录工具（SwiftUI + Swift 6），无需安装内核扩展（kext）、无需关闭 SIP，支持一次写入光盘、可擦写光盘、ISO 镜像制作与刻录、多区段追加、UDF 2.01 U 盘模式以及受损区段只读回溯与恢复。

> **English Summary:** DiscDeck is a native macOS 14+ optical disc burning and management app written in Swift 6 / SwiftUI, localized into **10 languages** (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `de`, `fr`, `es`, `pt-BR`, `ru`). It supports standard ISO 9660 / Joliet / UDF 1.50 archival burning, multi-session appending, native pure-Swift UDF 2.01 + VAT ("USB-drive mode" for write-once media) and UDF 2.01 Sparable / Fixed-Packet initialization (for rewritable DVD±RW / BD-RE / CD-RW), image burning & backup, and damaged-session readback recovery—without kexts or disabling SIP.

---

## 核心特性

- **原生单窗口体验**：自动识别光驱与盘片状态（空白盘、可追加盘、U 盘模式、可擦写已封盘、只读盘、异常/受损区段），按当前盘片类型给出明确操作引导。
- **空白盘多种写入模式**：
  - **一次写入光盘（CD-R / DVD-R / DVD+R / BD-R）**：
    - `以后继续添加`：跨平台 ISO 9660 + Joliet 多区段追加（依赖 `xorriso`）。
    - `U 盘模式（可改名和整理）`：纯 Swift 实现的 ECMA-167 / OSTA UDF 2.01 + VAT 增量同步，支持 >4 GB 单文件、新增、覆写、零拷贝重命名/移动、标记删除与卷标修改。
    - `一次刻完`：UDF 1.50 + ISO 9660 + Joliet 通用归档格式（可选兼容老设备的纯 ISO 9660 + Joliet）。
  - **可擦写光盘（DVD+RW / DVD-RW / CD-RW / BD-RE / DVD-RAM）**：
    - `U 盘模式（直接读写）`：通过原生用户态 IOKit / SCSITaskLib MMC 指令初始化 UDF 2.01（Sparable / Fixed-Packet），挂载后可直接增删文件，支持弹盘前目录一致性校验（检查并弹出）。
    - `一次刻完（归档）` & 快速/完全擦除。
- **镜像与备份**：
  - 拖入 / 粘贴 / 选择 `.iso`、`.dmg`、`.cdr` 时自动询问「刻录镜像内容」或「作为普通文件加入清单」。
  - 无光盘时也可离线制作跨平台 `.iso` 镜像，或将已有光盘备份为 `.iso` / 导出单文件与整盘目录。
- **受损区段回溯与稳定性保护**：
  - 独立子进程执行光驱扫描与盘片探测（带超时回收），避免慢光驱或 USB 瞬断拖死主界面。
  - 写入前校验盘片身份与源文件版本；光驱断连、超时或状态丢失时明确区分“已停止 / 失败 / 结果未确认”，不盲目自动重试。
  - 遇到中断刻录造成的受损末区段时，支持只读回溯较早健康区段并优先引导备份，再按策略执行原地修复。
- **内置命令行接口（CLI）**：支持 `--scan`、`--scsi-probe`、`--inspect-iso`、`--udf-inspect`、`--udf-init`、`--udf-append`。
- **完整多语言支持（10 种语言）**：原生适配 macOS 系统语言与「按应用指定语言」，内置英语、简体中文、繁体中文、日语、韩语、德语、法语、西班牙语、巴西葡萄牙语与俄语。

更多使用与排障说明见 [docs/start-here.md](docs/start-here.md)。

---

## 多语言支持 / Localization

DiscDeck 默认自动跟随 macOS 语言设置，也可以在「系统设置 → 通用 → 语言与地区 → 应用程序」中为 DiscDeck 单独指定语言。

| 语言代码 | 语言 | Native Name |
| :--- | :--- | :--- |
| `en` | 英语（基准回退） | English |
| `zh-Hans` | 简体中文 | 简体中文 |
| `zh-Hant` | 繁体中文（台湾） | 繁體中文（台灣） |
| `ja` | 日语 | 日本語 |
| `ko` | 韩语 | 한국어 |
| `de` | 德语 | Deutsch |
| `fr` | 法语 | Français |
| `es` | 西班牙语 | Español |
| `pt-BR` | 葡萄牙语（巴西） | Português (Brasil) |
| `ru` | 俄语 | Русский |

- **调试 / CLI 临时切换语言**：启动可执行文件或测试时可通过环境变量覆盖，例如：
  ```sh
  DISCDECK_LANG=ja swift run -c release DiscDeckSelfTest
  DISCDECK_LANG=de /path/to/DiscDeck.app/Contents/MacOS/DiscDeck --udf-inspect
  ```
  > 注：`DISCDECK_LANG` 仅覆盖 DiscDeck 自身文案；文件选择框、标准系统菜单等 macOS 系统组件仍遵循系统或「按应用语言」设置。
- **参与翻译贡献**：所有词条统一维护在 `Sources/DiscDeckCore/Resources/<lang>.lproj/`（`Localizable.strings` 与 `InfoPlist.strings`）。提交前运行 `swift run -c release DiscDeckSelfTest` 与 `zsh scripts/check-app-state.sh` 会自动校验全语种键值对齐、格式占位符一致性与语法合法性。

---

## 系统要求

- **操作系统**：macOS 14.0（Sonoma）或更高版本（主要面向 Apple Silicon；源码亦可在 Intel Mac 上编译）
- **开发环境**：Xcode 16+ / Swift 6.0 工具链（用于从源码编译）
- **可选依赖**：GNU `xorriso`（仅用于 ISO 9660 / Joliet 多区段追加；打包脚本可自动从官方源码编译并内嵌到 App 中，或运行时自动调用 Homebrew 安装的 `xorriso`）

---

## 从源码编译与运行

### 1. 直接构建可执行文件

```sh
swift build -c release --product DiscDeck
```

### 2. 打包为 `DiscDeck.app`

推荐从官方 GNU 源码构建兼容 macOS 14 的独立 `xorriso` 并一并打入应用包：

```sh
# 方式 A：自动下载并校验 GNU xorriso 1.5.8.pl02 源码后打包
DISCDECK_FETCH_XORRISO=1 ./scripts/build-app.sh

# 方式 B：使用本地已下载的官方 xorriso-1.5.8.pl02.tar.gz
DISCDECK_XORRISO_SOURCE=/path/to/xorriso-1.5.8.pl02.tar.gz ./scripts/build-app.sh

# 方式 C：不内嵌 xorriso（运行时自动使用系统/Homebrew 中的 xorriso）
DISCDECK_ALLOW_WITHOUT_XORRISO=1 ./scripts/build-app.sh
```

打包产物默认输出到 `artifacts/<version>/DiscDeck.app`（可通过 `DISCDECK_OUTPUT_DIR` 指定自定义输出目录）。

> **关于签名与 Gatekeeper**：本地打包脚本默认使用临时签名（ad-hoc `codesign --sign -`）。下载或首次打开未公证的 `.app` 时，macOS Gatekeeper 可能会拦截；可在「系统设置 → 隐私与安全性」中确认允许，或自行从源码本地构建。

---

## 运行测试

本项目采用独立的自检可执行程序与脚本（未使用 XCTest target，因此请使用以下命令而非 `swift test`）：

```sh
# 1. 核心引擎与 UDF / ISO / SCSI MMC 离线自检（不访问实体光驱）
swift run -c release DiscDeckSelfTest

# 2. SwiftUI AppState 界面状态与生命周期回归检查
zsh scripts/check-app-state.sh

# 3. C SCSI Task Bridge 内存与未定义行为检查（ASan + UBSan）
zsh scripts/check-bridge.sh

# 4. 可擦写光盘坏块与模拟循环实验（纯内存虚拟盘，不访问实体光驱）
swift run -c release DiscDeckRWLab --profile dvd+rw --cycles 5 --seed 1
```

---

## 项目结构

```text
.
├── Package.swift                  # SwiftPM 工程定义（Swift 6 / macOS 14+）
├── Info.plist                     # 应用元数据
├── Sources/
│   ├── CSCSITaskBridge/           # IOKit / SCSITaskLib C 桥接层
│   ├── DiscDeckCore/              # 光驱探测、DiscRecording、SCSI MMC、ISO/UDF 2.01 读写、恢复引擎与多语言资源（Resources/*.lproj）
│   └── DiscDeckApp/               # SwiftUI 界面、AppState 状态机与 CLI 入口
├── Tests/
│   ├── DiscDeckCoreTests/         # 核心离线自检（DiscDeckSelfTest）
│   ├── DiscDeckAppTests/          # AppState 状态与交互守卫测试
│   ├── CSCSITaskBridgeTests/      # C 桥接层模拟与消毒剂检查
│   └── DiscDeckRWLab/             # 可擦写虚拟光盘压力实验工具
├── scripts/                       # 打包、测试与图标生成脚本
├── docs/start-here.md             # 用户入门与故障排查指南
├── THIRD_PARTY_NOTICES.md         # 第三方组件（GNU xorriso）许可与源码说明
└── LICENSE                        # GNU General Public License v3.0
```

---

## 硬件与数据安全提示

- 写入、格式化或擦除光盘时请保持外接光驱供电稳定，优先直连 Mac 原生 USB 接口，避免经过供电不足的级联无源 Hub。
- 重要资料在刻录或擦除前请始终保留本地备份，写入完成后请重新读盘核对关键文件。

---

## 支持开发 / Support Development

DiscDeck 遵循 GPLv3 完全免费开源，无广告、无订阅、无遥测。如果你愿意支持这类实用开源小工具的长期维护，并帮助我们逐步覆盖更多冷门平台上的小众实用需求，欢迎查阅多语言说明与二维码页面：[DONATE.md](DONATE.md)（或点击仓库顶部的 **Sponsor** 按钮）。

> DiscDeck is free and open source under GPLv3 with no ads, subscriptions, or telemetry. If you would like to support the development of practical open-source utilities that gradually fill overlooked niche needs on under-served platforms, see [DONATE.md](DONATE.md) (or the repository **Sponsor** button).

<details>
<summary>Quick Crypto Address (EVM: BEP-20 / Arbitrum / Polygon / Base / ERC-20)</summary>

- **Address (`USDT` / `USDC` / `ETH` / `BNB`)**: `0x3dEDdeC1a2b8C07c4D4f89Ac45a28De82beF4d2A`
- **Recommended low-fee networks**: BNB Smart Chain (`BEP-20`), `Arbitrum One`, `Polygon` *(EVM networks only — do not send via TRC-20 / Solana / BTC; full details & QR code in [DONATE.md](DONATE.md))*

</details>

---

## 开源许可

本项目基于 **GNU General Public License v3.0 or later（GPL-3.0-or-later）** 开源，完整条款见 [LICENSE](LICENSE)。

内嵌或调用的第三方组件 GNU `xorriso` 同样遵循 GPLv3+，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
