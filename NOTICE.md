# 第三方来源与许可

本仓库的移植方案基于对以下开源项目的分析与适配：

- **lhdswl/mechrevo-wujie14-macos-tahoe** — 机械革命无界 14（7840HS / 780M）macOS Tahoe 适配工程
  <https://github.com/lhdswl/mechrevo-wujie14-macos-tahoe>
  上游声明包含 MIT / GPL-2.0 / BSD-2-Clause-Patent / PolyForm Noncommercial 1.0.0 / AMD 固件许可。
  其中源自 NullMoth 的部分遵守 **PolyForm Noncommercial 1.0.0**（仅限非商业使用）。
- **Acidanthera** — OpenCore、Lilu、VirtualSMC、AppleALC、RestrictEvents、AMFIPass 等
- **VoodooI2C / VoodooPS2Controller / USBToolBox** 等社区项目
- **chenhggu6475/Senary-SN6140-AppleALC-Hackintosh** — SN6140 定制 AppleALC（release `SN6140-Test-v1`，BSD-3-Clause）
  <https://github.com/chenhggu6475/Senary-SN6140-AppleALC-Hackintosh>
- **tianang051-art/WCN6855-macOS** — Qualcomm WCN6855 Wi‑Fi / 蓝牙驱动（release `v0.0.11`）
  <https://github.com/tianang051-art/WCN6855-macOS>
- **kaoyuyiqiba/NFA765-macOS** — 同芯片早期方案（Sequoia 15.8.1 验证，未采用）
- **bbbbrt/mechrevo-wujie14pro-7840hs-780m-hackintosh-efi** — Phoenix ACP 6.3 版 `AMDMicrophone.kext`（MIT，上游 qhuyduong/AMDMicrophone），存档于 `community/mic/`
- **yuyufeimike-commits/MECHREVO-Xingyao14-255-780M-macOS-Tahoe-Hackintosh** — S4 休眠组件 `SSDT-S3-FAKE` + `PhxSleepPolicy.kext`，存档于 `community/sleep/S4/`
- **luuumi-dev/nullarc** — `SSDT-ALIB.aml`（USB-C PD ALIB 修复，nullarc B-01），存档于 `community/alib/`；MIT / GPL-2.0-only
- **bluuesmokes/AMDACP6xMic** / **vodangtue/Hackintosh-MSI-Bravo15-Radeon660M** — 其它 ACP 麦克风 kext（仅记录，未采用）

## 本仓库包含的上游文件

| 位置 | 来源 | 版本 |
|---|---|---|
| `EFI/BOOT/`、`EFI/OC/OpenCore.efi`、`Drivers/`、`Tools/` | acidanthera/OpenCorePkg | 1.0.8 RELEASE |
| `EFI/OC/Kexts/Lilu` `VirtualSMC` `SMCBatteryManager` `RestrictEvents` `NVMeFix` `BrightnessKeys` | acidanthera 各官方仓库 | 见 `EFI/components-manifest.json` |
| `EFI/OC/Kexts/AppleALC`（SN6140 定制版） | chenhggu6475/Senary-SN6140-AppleALC-Hackintosh | `SN6140-Test-v1` |
| `EFI/OC/Kexts/AirportWCN6855` `BluetoothWCN6855` `BlueToolFixup` `IntelBTPatcher` | tianang051-art/WCN6855-macOS | `v0.0.11`（`BlueToolFixup`/`IntelBTPatcher` 为该仓库补丁构建，`BluetoothWCN6855` 另加 `0489:E0E1` personality） |
| `EFI/OC/Kexts/VoodooPS2Controller` | acidanthera/VoodooPS2 | 2.3.7 |
| `EFI/OC/Kexts/VoodooI2C` `VoodooI2CHID` + PlugIns | VoodooI2C/VoodooI2C | 2.9.1 |
| `EFI/OC/Kexts/ECEnabler` | 1Revenger1/ECEnabler | 1.0.6 |
| `EFI/OC/Kexts/USBToolBox` `UTBDefault` | USBToolBox/kext | 1.2.0 |
| `EFI/OC/Kexts/ForgedInvariant` | ChefKissInc/ForgedInvariant | 1.5.0 |
| `EFI/OC/Kexts/SimpleHDA` | laobamac/SimpleHDA | Tahoe 1.0.3 |
| `EFI/OC/Kexts/AMDMicrophone.kext`（=`community/mic/AMDMicrophone-Phoenix/`） | bbbbrt/mechrevo-wujie14pro-7840hs-780m-hackintosh-efi（上游 qhuyduong/AMDMicrophone） | MIT；已合入，EFI 内默认禁用 |
| `EFI/OC/ACPI/SSDT-S3-FAKE.aml` `EFI/OC/Kexts/PhxSleepPolicy.kext`（=`community/sleep/S4/`） | yuyufeimike-commits/MECHREVO-Xingyao14-255-780M-macOS-Tahoe-Hackintosh | 已合入并启用 |
| `EFI/OC/ACPI/SSDT-ALIB.aml`（=`community/alib/`） | luuumi-dev/nullarc | 已合入并启用（配 `ALIB→XLIB` 补丁）|
| `EFI/OC/Kexts/AMFIPass` `AppleMCEReporterDisabler` | dortania/OpenCore-Legacy-Patcher 的 `payloads/Kexts/`（这两者无独立 release 仓库） | 1.4.1 / 1.0.0 |
| `EFI/OC/Kexts/PhxBringup` `PhxCPPC` `PhxAccel` `XHCILagFix`、`EFI/ACPI/SSDT-USB-Reset.aml` | lhdswl/mechrevo-wujie14-macos-tahoe | HEAD |
| `post-install/native-metal` `phxva` `nvmtl` | 同上 `scripts/macos/build-out/` | HEAD |
| `EFI/OC/ACPI/SSDT-ALS0.aml`、`SSDT-USBX.aml` 的 USBX 子树 | OpenCorePkg `Docs/AcpiSamples/Binaries/` | 1.0.8 |
| `tools/upstream-utils/macserial.exe` `ocvalidate.exe` `macrecovery/` | acidanthera/OpenCorePkg `Utilities/` | 1.0.8 |

`EFI/OC/config.plist` 由上游 `config.sanitized.plist` 派生修改而来。
其余 SSDT 源码（`.dsl`）、`SSDT-KBD-CID.aml`、脚本与文档为本仓库原创，基于本机实测数据编写。

## 使用限制

仅供**非商业研究与个人学习**使用。黑苹果安装可能违反 Apple 软件许可协议，
使用者需自行承担风险与合规责任。上游 PolyForm Noncommercial 部分禁止商业使用。

## 许可分层（哪些部分适用什么许可）

| 部分 | 许可 | 说明 |
|---|---|---|
| 本仓库原创文档、自研脚本、原创 SSDT 源码 | **MIT**（见 `LICENSE`） | 不含第三方文件 |
| `PhxAccel`、`NVMTLDriver` 等源自 NullMoth 的部分 | **PolyForm Noncommercial 1.0.0** | **仅限非商业使用**；须附下述 Required Notice |
| `post-install/firmware/*.bin`（GPU/VCN 微码） | **AMD Redistributable Firmware License** | 仅二进制再分发；**禁止逆向工程**；受美国出口管制约束 |
| OpenCore / Lilu / VirtualSMC / AppleALC / VoodooI2C / VoodooPS2 等 Acidanthera 与社区组件 | BSD-3-Clause / GPL-3.0 / MIT 等，各归原仓库 | 以各上游为准 |
| `AirportWCN6855` 等 WCN6855 驱动 | 以 `tianang051-art/WCN6855-macOS` 为准 | — |
| `AMDMicrophone.kext` | MIT（上游 qhuyduong/AMDMicrophone） | — |

**Required Notice（PolyForm Noncommercial 1.0.0）**：

```text
Required Notice: Copyright (c) 2026 NullMoth Systems (https://nullmothsystems.com)
```

许可全文见 `LICENSES/`：
- `LICENSES/PolyForm-Noncommercial-1.0.0.txt`
- `LICENSES/LICENSE.amdgpu.txt`

## 不包含的 Apple 专有内容

本仓库**不包含**任何 Apple 专有二进制、macOS 安装/恢复镜像、Apple 固件、SSV 密封卷文件、
OEM VBIOS dump、ACPI `MSDM` 密钥或真实 SMBIOS 序列号。所有 macOS 系统文件均需使用者从自己
合法取得的 macOS 安装中获得；使用前请自行生成自己的 SMBIOS 标识。

## 免责声明

完整法律声明与免责声明见 **`DISCLAIMER.md`**。要点：本仓库按「现状」提供、不附带任何担保；
使用者自行承担数据丢失、设备损坏、保修失效与许可合规等全部风险；作者与贡献者不承担赔偿责任；
本仓库与 Apple、荣耀、AMD、Qualcomm、Intel、Senary/Conexant 等公司**无任何关联或背书关系**；
文中商标仅作描述性说明。**本声明不构成法律意见。**
