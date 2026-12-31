# 法律声明与免责声明

> 使用、克隆、下载、编译或安装本仓库任何内容，即视为你已阅读、理解并同意本声明全部条款。
> 若你不同意，请立即停止使用并删除本仓库副本。

## 1. 项目性质

- 本仓库是**个人技术研究与学习笔记**性质的 Hackintosh（在非 Apple 硬件上运行 macOS）移植方案，**非商业、非官方**。
- 与 Apple Inc.、Honor（荣耀）、AMD、Qualcomm、Intel、Senary/Conexant、Microsoft 等公司**无任何隶属、合作、赞助、授权或背书关系**。
- 不提供任何官方支持、售后服务或可用性保证。

## 2. 商标与名称使用

- Apple、macOS、MacBook、MacBook Pro、Metal、AppleHDA、FileVault、iMessage、AirDrop 等是 Apple Inc. 在美国及其他国家和地区的商标或注册商标。
- HONOR、荣耀、AMD、Radeon、Qualcomm、Snapdragon、Intel、Windows、NVIDIA、Mesa、Voodoo 等是各自权利人的商标或注册商标。
- 上述名称在本仓库仅用于**指称兼容的硬件/软件**及说明来源，属于描述性使用，不构成商标许可，也不暗示任何关联或背书。
- `SMBIOS` 中的 `MacBookPro16,1` 等仅是为兼容性设置的伪装标识，不代表任何真实 Apple 设备。

## 3. 不包含 Apple 专有内容

- 本仓库**不包含、也不分发**：macOS 安装镜像/恢复镜像、Apple 专有二进制（如 AppleHDA、IO80211 等系统驱动）、Apple 固件、SSV 密封系统卷文件、OEM VBIOS dump、ACPI `MSDM` 密钥、任何真实设备序列号或用户个人信息。
- 所有 macOS 系统文件、框架与运行时依赖均需使用者**从自己合法取得的 macOS 安装**中获得。
- 安装 macOS 须遵守 Apple 的软件许可协议（Apple 通常仅授权 macOS 在 Apple 硬件上运行）。是否使用本方案、是否安装 macOS，由你自行判断并承担全部合规责任。

## 4. 第三方组件与许可

- 本仓库包含第三方开源/非商业组件（kext、EFI 驱动、固件微码、脚本等），各自保留原有许可。完整清单与许可类型见 `NOTICE.md`，许可全文见 `LICENSES/`。
- **特别提示（PolyForm Noncommercial 1.0.0）**：其中源自 NullMoth 的部分（`PhxAccel`、`NVMTLDriver` 等）适用 **PolyForm Noncommercial 1.0.0**，**仅限非商业用途**，禁止商业使用；接收者必须同时获得该许可条款与下述 Required Notice：

  ```text
  Required Notice: Copyright (c) 2026 NullMoth Systems (https://nullmothsystems.com)
  ```

- **AMD 固件微码**：`post-install/firmware/` 中的 GPU/VCN 微码按 AMD Redistributable Firmware License 分发（`LICENSES/LICENSE.amdgpu.txt`）：仅允许以二进制形式再分发；**禁止逆向工程、反编译或反汇编**；并受美国出口管制法律约束。
- **本仓库原创部分**（文档、自研脚本、原创 SSDT 源码等，不含第三方文件）以 MIT 许可发布，见 `LICENSE`；但**整体分发仍受所含第三方组件许可（尤其非商业限制）约束**。
- 若你二次分发本仓库或其修改版，必须保留 `NOTICE.md`、`LICENSES/` 以及各组件原有的版权与许可声明。

## 5. 无担保

- 本仓库内容按 **"AS IS"（现状）** 提供，不附带任何明示或默示担保，包括但不限于适销性、特定用途适用性、不侵权、无病毒、准确性、完整性。
- 不保证任何配置能在你的硬件上启动、运行或稳定工作；不保证使用过程不会损坏设备、不会丢失数据、不会违反任何法律或协议。

## 6. 风险自担与责任限制

- 安装黑苹果与实验性内核态驱动可能导致：**数据丢失、系统损坏、设备变砖、无法启动 Windows、保修失效、账号/服务受限（如 iMessage/FaceTime）、违反软件许可协议**等后果。
- 你应自行**完整备份**数据并记录恢复手段，先使用独立磁盘或 U 盘试验。
- 在法律允许的最大范围内，作者与贡献者**不对任何直接、间接、附带、特殊或后果性损害**（包括数据丢失、利润损失、业务中断、设备损坏、许可纠纷）承担责任，即使已被告知此类损害的可能性。

## 7. 使用者义务

- 仅用于**个人学习、技术研究与非商业目的**（本仓库含非商业许可组件，不得商用）。
- 自行合法获取 macOS；不得利用本仓库获取或分发 Apple 专有软件。
- 遵守所在地法律法规（包括但不限于著作权法、软件许可、出口管制、制裁规定）。
- 不得将本仓库用于任何违法用途。
- 使用前自行生成自己的 SMBIOS 标识，不要使用默认占位值或他人标识。

## 8. 法律合规提示

- 不同司法管辖区对「在非 Apple 硬件上运行 macOS」、技术保护措施、软件许可等有不同规定。本声明**不构成法律意见**，也不保证本仓库在任何地区都合法可用；如你所在地法律不允许，请勿使用。
- 如你是权利人并认为本仓库内容侵犯你的合法权益，请通过 GitHub Issue 联系，核实后会及时处理（删除、修改或补充署名）。

## 9. 变更

- 本声明可能随时更新，以仓库最新版本为准。

---

## English Summary (for convenience)

This repository is a **non-commercial, unofficial** hackintosh research project for the HONOR BRI-XX laptop. It is **not affiliated with, endorsed by, or sponsored by** Apple, Honor, AMD, Qualcomm or any other vendor. Apple, macOS and related marks are trademarks of Apple Inc.; other names are trademarks of their respective owners and are used only for descriptive compatibility reference.

This repository **does not include** any Apple proprietary software, macOS installers, Apple firmware, OEM VBIOS dumps, ACPI MSDM keys, or personal identifiers. You must obtain macOS legally yourself, and you are responsible for complying with Apple's license terms and all applicable laws.

Third-party components remain under their own licenses (see `NOTICE.md` and `LICENSES/`). In particular, parts derived from NullMoth (`PhxAccel`, `NVMTLDriver`) are licensed under **PolyForm Noncommercial 1.0.0** — **non-commercial use only** — and require the notice: `Required Notice: Copyright (c) 2026 NullMoth Systems (https://nullmothsystems.com)`. AMD GPU/VCN microcode is redistributable in binary form only, with no reverse engineering, and is subject to U.S. export control laws.

Original work in this repository is MIT-licensed (`LICENSE`), but distribution of the repository as a whole remains subject to the third-party licenses. Everything is provided **"AS IS" without warranty of any kind**. You assume all risks (data loss, hardware damage, license violations). To the maximum extent permitted by law, the authors are not liable for any direct or indirect damages. If you do not agree, do not use this repository.
