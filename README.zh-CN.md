# DiscDeck

[English](README.md) | **简体中文**

[![CI](https://github.com/cnmmg/DiscDeck/actions/workflows/ci.yml/badge.svg)](https://github.com/cnmmg/DiscDeck/actions/workflows/ci.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPL--3.0--or--later-blue.svg)](LICENSE)
![Platform: macOS 14+](https://img.shields.io/badge/macOS-14%2B-black.svg)
![Swift 6](https://img.shields.io/badge/Swift-6.0-orange.svg)
![Languages: 10](https://img.shields.io/badge/Languages-10-green.svg)

**面向 macOS 的免费开源原生光盘刻录工具，专为 Mac 外接光驱与兼容 Windows 跨平台交换设计**——支持 **Windows 实时文件系统（Live File System /“类似于 USB 闪存驱动器”）UDF 2.01 U 盘模式**、跨平台 ISO/Joliet 多区段追加、ISO 镜像制作与刻录，以及受损区段只读回溯恢复。采用 Swift 6 + SwiftUI 原生编写，**无需安装内核扩展（kext）、无需关闭 SIP、无广告、无订阅、无遥测**。

<table>
  <tr>
    <td width="54%" align="center">
      <img src="docs/screenshots/discdeck-live-udf-zh.png" alt="DiscDeck 中文界面：一次写入盘 U 盘模式（UDF 2.01 + VAT）增删改名工作区" width="100%">
      <br><sub><b>一次写入盘 U 盘模式（UDF 2.01 + VAT）：</b>支持盘上改名、移动、标记删除与增量保存</sub>
    </td>
    <td width="46%" align="center">
      <img src="docs/screenshots/discdeck-burn-modes-en.png" alt="DiscDeck 空白盘刻录模式选择界面" width="100%">
      <br><sub><b>多语言原生适配（10 种语言）：</b>按盘片类型引导选择写入模式</sub>
    </td>
  </tr>
</table>

---

## 核心亮点

- **专为 macOS ↔ Windows 跨平台数据交换打磨**：
  - **一次写入盘的“U 盘模式（可改名和整理）”**（`CD-R` / `DVD-R` / `DVD+R` / `BD-R`）：纯 Swift 实现 ECMA-167 / OSTA **UDF 2.01 + VAT**，按 Windows 实时文件系统（Live File System）区段布局写入，支持 **≥4 GiB 单文件**（受盘片实际容量限制）、增量新增、覆写、零拷贝改名/移动、标记删除与修改卷标。*（注：macOS 访达通常会将一次写入的 UDF+VAT 光盘挂载为只读，所有改名、移动与删除均在 DiscDeck 内完成并保存为新区段，Windows 与 macOS 均可读取最新目录。）*
  - **可擦写盘的“U 盘模式（直接读写）”**：通过用户态 IOKit / `SCSITaskLib` MMC 指令初始化跨平台覆写型 **UDF 2.01**（不生成 Windows/macOS 互不兼容的镜像元数据分区）：
    - `DVD+RW`、`DVD-RW`：UDF 2.01 **Sparable**
    - `DVD-RAM`、`BD-RE`：UDF 2.01 **Plain**
    - 空白/已擦除的 `CD-RW`：UDF 2.01 **Fixed-Packet + Sparable**
    - 设计目标是让 **macOS 访达**与 **Windows 资源管理器**均可直接挂载读写。*（直接编辑依赖光驱硬件支持及系统以可写模式挂载，尤其是 `CD-RW`；正式使用前请在两端系统实机验证读写。）*
  - **弹盘前 Windows 文件名与目录一致性校验（`DVD+RW`）**：对处于可写 UDF 挂载态的 `DVD+RW`，点“检查并弹出”会对比访达目录与盘面真实 UDF 目录，并拦截 Windows 不兼容的文件名（如 `CON`、`PRN`、`AUX`、`NUL`、`COM1`–`9`、`LPT1`–`9`、非法字符 `<>:"/\|?*`、末尾点号/空格及大小写重名冲突）。
  - **通用归档与跨平台多区段**：
    - `一次刻完` / `一次刻完（归档）`：`UDF 1.50 + ISO 9660 + Joliet`（Windows / macOS / Linux 通用可读，UDF 1.50 在盘片容量范围内支持 ≥4 GiB 单文件；亦可选纯 `ISO 9660 + Joliet` 兼容老设备）。
    - `以后继续添加`：借助 GNU `xorriso` 实现跨平台 `ISO 9660 + Joliet` 多区段追加（受 ISO 9660 / Joliet 规范限制，单文件上限 <4 GiB）。
- **镜像制作、刻录与整盘备份**：
  - 在空白可写盘状态下（非镜像制作模式）加入单个 `.iso`、`.dmg` 或 `.cdr` 时，自动询问「刻录镜像里的内容」或「把镜像当作普通文件」。
  - 无光盘时也可离线生成跨平台 `.iso` 镜像，或将已有光盘备份为 `.iso` / 导出单文件与整盘目录。
- **针对外接 USB 光驱的稳定性与受损恢复保护**：
  - 独立子进程执行扫描与盘片探测（带超时回收），慢光驱或 USB 瞬断不会拖死主界面。
  - 写入前校验盘片身份与源文件版本；遇到断连、超时或状态丢失时明确区分“已停止 / 失败 / 结果未确认”，绝不盲目自动重试。
  - 面对中断刻录导致的受损末区段，支持只读回溯较早健康区段并优先引导备份，再按策略执行安全修复。
- **10 种原生界面语言**：英语、简体中文、繁体中文（台湾）、日语、韩语、德语、法语、西班牙语、巴西葡萄牙语、俄语。

详细使用流程与排障指南见 [docs/start-here.md](docs/start-here.md)（[English Guide](docs/start-here.en.md)）。

---

## 怎么选写入模式？

| 使用目的 | 支持光盘类型 | DiscDeck 中的模式 | Windows / macOS / Linux 兼容性 | ≥4 GiB 单文件* | 在哪里整理文件 |
| :--- | :--- | :--- | :--- | :---: | :--- |
| 归档备份或交给任意电脑读取 | CD-R/RW、DVD±R/RW、BD-R/RE | **一次刻完** / **一次刻完（归档）**（`UDF 1.50 + ISO 9660 + Joliet`） | Windows / macOS / Linux 通用只读 | 支持（UDF 1.50） | 写完封盘，不可再改 |
| 以后还要分批追加，追求最广系统兼容 | CD-R、DVD±R、BD-R | **以后继续添加**（`ISO 9660 + Joliet` 多区段） | Windows / macOS / Linux 通用只读 | 不支持（<4 GiB） | 在 DiscDeck 内追加新区段 |
| 一次写入盘也想改名、移动、删除（对应 Windows“类似于 USB 闪存驱动器”） | CD-R、DVD±R、BD-R | **U 盘模式（可改名和整理）**（`UDF 2.01 + VAT`） | 按 Windows Live File System 布局设计，Windows 与 macOS 可读 | 支持 | 在 DiscDeck 内整理并保存（删除仅隐藏条目，不会腾出一次写入盘空间） |
| 像真 U 盘一样直接拖拽增删文件 | DVD+RW、DVD-RW、DVD-RAM、BD-RE、空白 CD-RW | **U 盘模式（直接读写）**（`UDF 2.01` Sparable / Plain / Fixed-Packet + Sparable） | 设计支持 macOS 访达与 Windows 资源管理器直接读写*（需光驱与系统支持可写挂载，特别是 CD-RW）* | 支持 | 可直接在访达/资源管理器或 DiscDeck 内增删（`DVD+RW` 支持弹盘前 Windows 校验） |

*\*受所插入光盘的实际物理容量限制（如 DVD / 蓝光）。*

> **实测透明说明**：核心 UDF、ISO 9660、SCSI MMC 与 Windows Live File System 区段布局均配有自动化离线测试套件（`DiscDeckSelfTest`、`DiscDeckRWLab` 及 ASan/UBSan C 桥接校验）。重要归档资料仍请始终保留本地备份，并在交付前于目标 Windows/macOS 设备实机试读。

---

## 当前不支持的范围

DiscDeck 专注于**数据光盘与镜像管理**：
- **不支持**制作音频 CD（`CD-DA`）
- **不支持**制作视频 DVD（`VIDEO_TS`）或蓝光视频盘（`BDMV`）
- **不支持**绕过任何 DRM 或光盘版权保护

---

## 常见问题（FAQ）

**用 Mac 上的 DiscDeck 刻录的光盘，Windows 能正常读取吗？**
可以。归档交付推荐「一次刻完（`UDF 1.50 + ISO 9660 + Joliet`）」；多次追加推荐「以后继续添加（`ISO 9660 + Joliet`）」；若需要类 U 盘增量或直接读写，可选「U 盘模式（`UDF 2.01`）」。使用可写 `DVD+RW` 时，「检查并弹出」还会在取盘前自动检查 Windows 非法文件名与重名冲突。

**为什么一次写入盘的“U 盘模式”不能直接在 macOS 访达里拖文件进去？**
macOS 访达会将一次写入的 `UDF 2.01 + VAT` 光盘挂载为只读。这类光盘的新增、覆写、改名、移动与标记删除都在 DiscDeck 窗口内完成并作为新区段写入；如果希望直接在访达和 Windows 资源管理器里拖拽增删，请使用可擦写光盘（`DVD+RW`、`DVD-RW`、`DVD-RAM`、`BD-RE` 或空白 `CD-RW`）。

**需要关闭 SIP 或安装第三方内核驱动（kext）吗？**
不需要。DiscDeck 完全运行在用户态，仅调用 macOS 原生 `DiscRecording`、`DiskArbitration` 与 `IOKit` / `SCSITaskLib` 框架。

**首次打开提示“无法验证开发者”（Gatekeeper）怎么办？**
本地打包与 CI 产物默认使用临时签名（ad-hoc `codesign --sign -`），未购买付费公证证书。首次打开时可在「系统设置 → 隐私与安全性」点击「仍要打开」，或直接从源码自行构建。

---

## 系统要求与获取方式

- **操作系统**：macOS 14.0（Sonoma）或更高版本（Apple Silicon 与 Intel Mac 均可源码编译）
- **编译环境**：Xcode 16+ / Swift 6.0
- **可选组件**：GNU `xorriso`（仅用于 `ISO 9660 + Joliet` 多区段追加；`./scripts/build-app.sh` 支持自动下载、校验 SHA-256 并编译兼容 macOS 14 的独立 `xorriso` 内嵌进应用包，或运行时自动调用 Homebrew 中的 `xorriso`）

### 下载

- 正式编译包将在 [Releases](https://github.com/cnmmg/DiscDeck/releases) 发布（附 SHA-256 校验值与 GPLv3 对应的 GNU `xorriso` 源码包）。
- 推送到 `main`、面向 `main` 的 PR 或手动触发时，也会通过 [GitHub Actions CI](https://github.com/cnmmg/DiscDeck/actions/workflows/ci.yml) 编译并上传运行器原生架构的签名 `DiscDeck.app` 产物（下载 CI 产物需登录 GitHub）。

### 从源码编译与打包

```sh
# 1. 直接构建可执行文件
swift build -c release --product DiscDeck

# 2. 打包独立签名的 DiscDeck.app（推荐：自动下载并校验 GNU xorriso 1.5.8.pl02 源码后内嵌）
DISCDECK_FETCH_XORRISO=1 ./scripts/build-app.sh

# 备选：使用本地已下载的官方 xorriso-1.5.8.pl02.tar.gz
DISCDECK_XORRISO_SOURCE=/path/to/xorriso-1.5.8.pl02.tar.gz ./scripts/build-app.sh

# 备选：不内嵌 xorriso（运行时自动调用系统/Homebrew 中的 xorriso）
DISCDECK_ALLOW_WITHOUT_XORRISO=1 ./scripts/build-app.sh
```

打包产物默认输出至 `artifacts/<version>/DiscDeck.app`（可通过 `DISCDECK_OUTPUT_DIR` 自定义目录）。

### 内置命令行（CLI）

支持 `--scan`、`--scsi-probe`、`--inspect-iso`、`--udf-inspect`、`--udf-init`、`--udf-append`：

```sh
/path/to/DiscDeck.app/Contents/MacOS/DiscDeck --scan
/path/to/DiscDeck.app/Contents/MacOS/DiscDeck --udf-inspect /path/to/disc.img
```

---

## 多语言支持（10 种语言）

DiscDeck 默认自动跟随 macOS 语言设置，并支持在「系统设置 → 通用 → 语言与地区 → 应用程序」中单独指定语言。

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

测试或命令行场景可通过环境变量 `DISCDECK_LANG` 临时切换（系统文件框仍遵循 macOS 系统或按应用语言设置）：

```sh
DISCDECK_LANG=ja swift run -c release DiscDeckSelfTest
DISCDECK_LANG=de /path/to/DiscDeck.app/Contents/MacOS/DiscDeck --scan
```

所有词条维护在 `Sources/DiscDeckCore/Resources/<lang>.lproj/`，运行 `DiscDeckSelfTest` 与 `scripts/check-app-state.sh` 会自动校验 10 语言键值对齐、格式占位符与语法合法性。

---

## 运行测试

本项目采用独立的自检程序与脚本（未使用 XCTest target，请使用以下命令而非 `swift test`）：

```sh
# 1. 核心引擎、UDF / ISO / SCSI MMC 与 10 语言离线自检（不访问实体光驱）
swift run -c release DiscDeckSelfTest

# 2. SwiftUI AppState 状态与交互守卫回归检查
zsh scripts/check-app-state.sh

# 3. C SCSI Task Bridge 内存与未定义行为检查（ASan + UBSan）
zsh scripts/check-bridge.sh

# 4. 可擦写光盘离线虚拟介质坏块循环实验（在本地生成临时镜像/日志，不访问实体光驱）
swift run -c release DiscDeckRWLab --profile dvd+rw --cycles 5 --seed 1
```

---

## 硬件与数据安全提示

- 写入、格式化或擦除光盘时请保持外接光驱供电稳定，优先直连 Mac 原生 USB 接口，避免经过供电不足的无源级联 Hub。
- 重要资料在刻录或擦除前请始终保留本地备份，写入完成后请重新读盘核对关键文件。

---

## 开源许可

本项目基于 **GNU General Public License v3.0 or later（GPL-3.0-or-later）** 开源，完整条款见 [LICENSE](LICENSE)。

内嵌或调用的 GNU `xorriso` 同样遵循 GPLv3+，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## 支持开发

光盘归档与跨平台光驱读写等小众桌面需求至今依然真实存在，但主流商业软件只追逐大众市场，导致许多在 macOS 等现代平台上依然实用的细分工具长期缺位。**DiscDeck** 遵循 **GPLv3** 协议完全免费开源，无广告、无订阅、无遥测。

你的自愿资助将直接用于购置实机测试光驱与空白耗材（`CD-RW`、`DVD±R/RW`、`DVD-RAM`、`BD-R/RE`）、持续推进 Windows ↔ macOS 跨平台实机兼容验证，并长期打磨更多实用、克制的开源小工具，逐步覆盖那些容易被主流生态忽略的小众需求。即使不打赏，点个 Star、反馈问题或分享给有需要的人，同样是非常宝贵的支持。

<table>
  <tr>
    <td>
      <b>加密货币打赏（EVM 兼容链 · EIP-55 校验地址）</b><br><br>
      <code>0x3dEDdeC1a2b8C07c4D4f89Ac45a28De82beF4d2A</code><br><br>
      <b>推荐低手续费网络：</b>BNB Smart Chain（<code>BEP-20</code>）、<code>Arbitrum One</code>、<code>Polygon</code>、<code>Base</code>、<code>Optimism</code>（亦支持 <code>Ethereum ERC-20</code>）<br>
      <b>支持常见资产：</b><code>USDT</code> · <code>USDC</code> · <code>ETH</code> · <code>BNB</code><br><br>
      <sub>⚠️ <b>仅支持 EVM 兼容网络</b>——切勿通过 TRON（TRC-20）、Solana 或 Bitcoin 网络转账。链上转账不可逆，请确认地址首尾 <code>0x3dED...4d2A</code> 与所选网络；打赏完全自愿无偿。</sub>
    </td>
    <td width="200" align="center" valign="middle">
      <img src="docs/donate-evm-qr.svg" alt="EVM 加密货币打赏二维码 (0x3dEDdeC1a2b8C07c4D4f89Ac45a28De82beF4d2A)" width="180">
    </td>
  </tr>
</table>

<sub>查看全部 10 种语言说明（English · 繁體中文 · 日本語 · 한국어 · Deutsch · Français · Español · Português · Русский）：<a href="DONATE.md">DONATE.md</a></sub>
