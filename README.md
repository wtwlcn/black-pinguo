# HONOR BRI-XX 黑苹果专属移植包

![OpenCore](https://img.shields.io/badge/OpenCore-1.0.8-2b6cb0?style=flat-square)
![macOS](https://img.shields.io/badge/macOS-Tahoe_26-111111?style=flat-square)
![CPU](https://img.shields.io/badge/Ryzen_7-8845HS-ed1c24?style=flat-square)
![GPU](https://img.shields.io/badge/Radeon_780M-1002:1900-ed1c24?style=flat-square)
![ocvalidate](https://img.shields.io/badge/ocvalidate-No_issues_found-brightgreen?style=flat-square)
![Verified](https://img.shields.io/badge/real--machine_verified-pending-orange?style=flat-square)
![Release](https://img.shields.io/badge/release-0.0.4-blue?style=flat-square)

**荣耀 BRI-XX（Ryzen 7 8845HS / Radeon 780M `1002:1900`）专属 macOS Tahoe 移植方案**。
从 `lhdswl/mechrevo-wujie14-macos-tahoe`（机械革命无界 14）移植而来，**全部配置由本机实测数据生成**，
原始数据、解析结果与生成脚本全部保留，可复现。

[![安装文档](https://img.shields.io/badge/安装文档-docs/INSTALL.md-2b6cb0?style=for-the-badge&logo=readthedocs&logoColor=white)](docs/INSTALL.md)
[![首次引导](https://img.shields.io/badge/首次引导-BOOT--GUIDE.md-2f855a?style=for-the-badge)](BOOT-GUIDE.md)
[![逐项方案](https://img.shields.io/badge/逐项方案-PORT--PLAN.md-805ad5?style=for-the-badge)](PORT-PLAN.md)
[![缺陷台账](https://img.shields.io/badge/缺陷台账-BUGS.md-b7791f?style=for-the-badge)](BUGS.md)
[![EFI](https://img.shields.io/badge/EFI-直接复制到_ESP-d69e2e?style=for-the-badge&logo=apple&logoColor=white)](EFI/)
[![Release](https://img.shields.io/badge/Release-0.0.4-c53030?style=for-the-badge&logo=github&logoColor=white)](https://github.com/wtwlcn/black-pinguo/releases/tag/0.0.4)

---

## 当前状态

| 项目 | 状态 |
|---|---|
| EFI | ✅ 完整可引导：OpenCore 1.0.8 + 4 驱动 + 27 个 kext bundle（28 条启用）+ 6 张 AML（5 启用，含 S4 用的 `SSDT-S3-FAKE`、USB-C 修复 `SSDT-ALIB`）|
| 配置校验 | ✅ 官方 `ocvalidate`：**No issues found** |
| 三码 | ⚠️ 已清空为占位值（`REDACTED-*` / 全零 UUID），**必须自行用 GenSMBIOS 生成**（`BOOT-GUIDE.md` §6）|
| GPU 加速栈 | ✅ `post-install/` 已备齐：15 个微码 SHA256 校验通过、NVMTLDriver Metal 3、VCN 4.0.2、显示运行时 |
| Wi‑Fi / 蓝牙 | ✅ 已合入 `WCN6855-macOS` v0.0.11（Tahoe 原生，本机 `17cb:1103` 匹配）|
| 声卡 SN6140 | ✅ 已合入社区定制 AppleALC（layout 15）+ `SimpleHDA` |
| 内置麦克风 | ✅ 已合入 `AMDMicrophone.kext`（ACP 6.3 Phoenix，EFI 默认禁用，进系统后装 `/Library/Extensions`）|
| S4 休眠 | ✅ 已合入 `SSDT-S3-FAKE.aml` + `PhxSleepPolicy.kext` + `hibernatemode 25` 配置 |
| macOS 安装镜像 | ⚠️ **唯一还缺的大件**，下载见 [INSTALL.md](docs/INSTALL.md) §5 |
| 实机验证 | ⚠️ **所有产物均未在 macOS 上实机验证**，请按 [BOOT-GUIDE.md](BOOT-GUIDE.md) P1→P7 逐阶段测试 |

> 安装从 [docs/INSTALL.md](docs/INSTALL.md) 开始（含 DiskGenius 无 U 盘双系统方案）；排错与分阶段验证看 [BOOT-GUIDE.md](BOOT-GUIDE.md)；逐项依据看 [PORT-PLAN.md](PORT-PLAN.md)。

---

## 硬件支持总览

| 部件 | 本机 | 状态 | 说明 |
|---|---|---|---|
| 核显 Radeon 780M `1002:1900` | Hawk Point / gfx1103 | ✅ 可用 | `PhxBringup`/`PhxAccel` `IOPCIMatch` 含 `0x1900`，nullarc 明示支持 `1002:15bf, 1900`；面板 120Hz 待实测 |
| 内屏 BOE 2560×1600@120Hz | EDID 已导出 | ✅ 已生成 | 真实 EDID + 4 档 HiDPI 覆盖 |
| 键盘 / 触控板 | `LPC0.KBC0` / I2C `TPD0` 0x2C | ✅ 已生成 | 补 `_CID`；VoodooI2C/HID |
| USB | 5 控制器，内建三口已确证 | ✅ 可用 | `SSDT-USB-Reset` 原样复用，外部口需 USBToolBox 实测 |
| 声卡 SN6140 `14F1:1F87` | 同无界 14 codec | ✅ 定制 AppleALC | layout 15；引脚通路待实测，`-shdavd` 通用后端兜底 |
| Wi‑Fi + 蓝牙 WCN6855 | `17cb:1103` / BT `0489:E0E1` | ✅ 已合入 | Tahoe 原生驱动；蓝牙 ID 为未测试 ID，需实机确认 |
| 内置麦克风 | AMD ACP PDM `1022:15E2` rev 0x63 | ✅ 有解（未测） | Phoenix 版 `AMDMicrophone.kext`，7840HS 实机验证可用 |
| 睡眠 / 唤醒 | 固件无 S3，仅 S0 + 休眠 | ✅ 有解（未测） | S4 休眠路线（`hibernatemode 25`），同 `1002:1900` 参考机已部署 |
| 内置摄像头 `3277:0045` | 标准 UVC | ✅ 大概率免驱 | 待实测 |
| 指纹 `27C6:5F10` | Goodix | ❌ 无解 | 全网仅 Linux `libfprint`，无 macOS kext |
| 0.34W S0i3 / Nahimic / WMI / NFC / NPU | — | ❌ 不可用 | DSDT 无 LPS0/GPE 基础设施，直接接受 |

---

## 已合入的核心方案（0.0.2 – 0.0.4）

- **核显**：nullarc PhxBringup + PhxAccel + NVMTLDriver v79；`post-install/` 内含 VCN 4.0.2 硬编解与原厂 RADV 回退。
- **Wi‑Fi + 蓝牙**：`BlueToolFixup` → `IntelBTPatcher` → `BluetoothWCN6855`（补 `0489:E0E1` personality）→ `AirportWCN6855`
  （`MinKernel 25.0.0`）；Wi‑Fi DeviceProperties 含 `built-in`、`pci-aspm-default=<00000000>`；
  boot-args `itlwm_cc=CN itlwm_he=1 -itlwmwpa3 -btlfxboardid -btlfxlemask`。
- **声卡**：`chenhggu6475/Senary-SN6140-AppleALC-Hackintosh` `SN6140-Test-v1`（CodecID `0x14F11F87`，layout 15，仅此一版）
  + `SimpleHDA`（Tahoe 恢复 AppleHDA）；`layout-id=15` 写在 `PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x6)`。
- **麦克风**：`AMDMicrophone.kext`（`0x15e21022`，ACP 6.3 Phoenix）；依赖已改为 `IOAudioFamily`，
  因 Tahoe 上 `IOAudioFamily` 加载晚，**EFI 内默认禁用**，进系统后装 `/Library/Extensions`。
- **USB-C 热插拔卡顿**：`SSDT-ALIB.aml` + `ACPI/Patch` 的 `ALIB(2)→XLIB(2)`（nullarc B-01；本机 OEM SSDT 的 ALIB 方法体与 Firebat 逐字节相同）。
- **S4 休眠**：`SSDT-S3-FAKE.aml`（仅 Darwin 伪造 `_S3`）+ `PhxSleepPolicy.kext`（仅放行 `kTypeHibernate`）
  + `HibernateMode=Auto` + `DiscardHibernateMap=True`；系统层执行：
  ```bash
  sudo pmset -a hibernatemode 25 standby 0 autopoweroff 0 tcpkeepalive 0 powernap 0
  ```

详细对照表、备选方案与被否决的路线见 [PORT-PLAN.md](PORT-PLAN.md) 附录。

---

## 快速开始

**① 直接引导**：把 `EFI/` 整个复制到 FAT32 ESP（先 U 盘试，不碰内置硬盘）。
**② 准备镜像**：按 [INSTALL.md](docs/INSTALL.md) §5 用 `macrecovery` 拉在线恢复镜像（不需 Mac、不需 U 盘）。
**③ 装完后配置**：显示覆盖（`display/`）→ 加速产物（`post-install/`）→ 麦克风与休眠（[INSTALL.md](docs/INSTALL.md) §9.6）。

完整复现（Windows 侧）：
```bash
python tools/dump_hardware.py && python tools/aml_parse.py
python tools/build_port_package.py && python tools/build_ssdt_aml.py
python tools/fetch_components.py && python tools/finalise_config.py
tools/upstream-utils/ocvalidate.exe EFI/OC/config.plist   # 应为 No issues found
```

---

## 仓库结构

```
EFI/                  ← 直接复制到 ESP：OpenCore.efi / config.plist / ACPI(5) / Kexts(27) / Drivers(4)
docs/INSTALL.md       ← 完整安装文档（镜像下载 · DiskGenius 双系统 · 安装后配置 · 排错）
BOOT-GUIDE.md         ← 首次引导 P1→P7 分阶段手册
BUGS.md               ← 缺陷台账（B-xx 编号 + S1–S4 分级 + 状态）
DISCLAIMER.md         ← 法律声明与免责声明（使用即视为同意）
LICENSE               ← 本仓库原创部分的 MIT 许可（第三方组件另有许可）
LICENSES/             ← PolyForm Noncommercial 1.0.0、AMD 固件许可全文
NOTICE.md             ← 第三方来源与许可分层
PORT-PLAN.md          ← 逐项方案 + 实测依据 + 附录详表
post-install/         ← 进系统后的 GPU 固件 / 运行时 / Metal / VCN / WujieBar（约 27 MiB）
display/ usb/ audio/ acpi/  ← 本机实测产物与原始固件证据
community/            ← 社区方案原始存档（麦克风、S4 休眠）
tools/                ← 采集、解析、构建、合入脚本；upstream-utils 含 ocvalidate / macserial / macrecovery
```

---

## 同平台已验证实例

| 实例 | 机型 / 芯片 | 状态 |
|---|---|---|
| `beiqi7/METAPHYUNI-MetawiseBook-7840H-Hackintosh` | 玄派玄智星墨影 · 7840H / 780M `1002:15bf` | Metal 3 / VCN / AirDrop / 电池 / 浅层睡眠实测通过 |
| `luuumi-dev/nullarc` | Firebat U6C · 780M **`1002:1900`**（README 明示支持 `15bf, 1900`） | Metal 3 / 120Hz / 硬件零拷贝 |
| `lhdswl/mechrevo-wujie14-macos-tahoe` | 无界 14 · 7840HS / 780M `1002:15bf` | 本包加速栈与脚本的上游 |

本机 `1002:1900` 同属 RDNA3 `gfx1103` 硅片，**核显点亮不是未知数**；需实测的是本机面板时序/刷新率与 EC/电池。

---

## 风险与红线

- 含**实验性内核态 GPU 驱动**、`amfi=0x80`、firmlink 写入系统目录：**先完整备份，用独立盘试**。
- 严禁修改 macOS 密封系统卷（SSV）；`amfi=0x80` 下不要碰 FileVault；FairPlay 视频（Apple TV+、Safari 里的 Netflix）会失效，部分校验代码签名的 App 可能拒绝运行。
- 保持 `revpatch=sbvmm`、`revcpu=0`；**禁止** `revpatch=cpuname`；`SSDT-CPUR.aml` 保持禁用。
- macOS OTA 前移除所有 `-btleadv*`（本机 config 已移除）。
- 开机 90 秒保护期内不要重启（`phxboot.sh` 自带自动回退：拉起未完成→下次跳过；90 秒内 WindowServer 崩 3 次→回固件帧缓冲）。
- 首次 S4 休眠测试请插电并备好救砖 U 盘；验证前保持 `docs/INSTALL.md` §9.0 的 `pmset disablesleep 1`。nullarc B-08 警告：Firebat 上强制开 S3 唤醒会死机；本包 `SSDT-S3-FAKE` 正是这一路线，先做回滚再试。
- 版本口径以 HEAD 实际脚本与产物为准（上游 README 存在 v71/Build85 vs v69/Build84 不一致）。

脱敏说明见 [PRIVACY.md](PRIVACY.md)，第三方来源与许可见 [NOTICE.md](NOTICE.md)，法律声明与免责声明见 [DISCLAIMER.md](DISCLAIMER.md)。

---

## 法律声明（摘要）

- **非官方、非商业项目**，与 Apple、荣耀、AMD、Qualcomm、Intel、Senary/Conexant 等公司**无任何隶属或关联**；文中商标仅作描述性兼容说明。
- **不含 Apple 专有内容**：不提供 macOS 安装镜像/恢复镜像、Apple 驱动/固件、VBIOS dump、MSDM 密钥或真实序列号；macOS 需你自行合法取得。
- **第三方许可**：多数上游组件为 BSD/MIT/GPL，但 `PhxAccel`、`NVMTLDriver` 等源自 NullMoth 的部分适用 **PolyForm Noncommercial 1.0.0（仅限非商业）**；AMD GPU/VCN 微码仅可二进制再分发、禁止逆向工程。详情见 [NOTICE.md](NOTICE.md) 与 `LICENSES/`。
- **无担保、风险自担**：本仓库按「AS IS」提供，不保证能启动/稳定；安装可能导致数据丢失、设备变砖、保修失效或违反 Apple 许可；作者与贡献者不承担任何责任。
- 完整条款以 [DISCLAIMER.md](DISCLAIMER.md) 为准；**本声明不构成法律意见**，使用即视为同意。
