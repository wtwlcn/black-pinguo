# 社区方案存档

> **0.0.4 起已合入**：`SSDT-ALIB.aml` + `ALIB→XLIB` 补丁（USB-C PD 事件卡顿，nullarc B-01），存档于 `alib/`。
> **0.0.3 起已合入 EFI**：`AMDMicrophone.kext` → `EFI/OC/Kexts/`（`Kernel→Add` 中禁用，装系统后装入
> `/Library/Extensions`）；S4 休眠 `SSDT-S3-FAKE.aml` + `PhxSleepPolicy.kext` 已写入 `EFI/OC/ACPI/`
> 与 `EFI/OC/Kexts/` 并启用（`docs/INSTALL.md` §9.6）。本目录保留原始文件作为来源存档。

## alib/

- 来源：`luuumi-dev/nullarc` → `hardware/acpi/SSDT-ALIB.aml`（94 B，`_OSI("Darwin")` 下仅 `Arg0==0x0C` 返回 `Zero`）
- 参考机：Firebat U6C（7840HS / 780M `1002:1900`），nullarc KNOWN_ISSUES B-01
- 本机依据：`acpi/SSDT_HONOR_EDK2_____00000002.aml` 长度 33814 B，`ALIB` 方法体（偏移 1487–2978）与 Firebat 的 SSDT **逐字节相同**；DSDT 中 `ALIB(0x0C, …)` 调用 9 次
- 配套：`ACPI/Patch` 的 `Method(ALIB,2) → Method(XLIB,2)`（`TableSignature=SSDT`、`Count=1`），在本机该 SSDT 命中 1 次
- 合入脚本：`tools/merge_alib_fix.py`

## mic/AMDMicrophone-Phoenix/

- 来源：`bbbbrt/mechrevo-wujie14pro-7840hs-780m-hackintosh-efi` → `EFI/OC/Kexts/AMDMicrophone.kext`
- 上游：`qhuyduong/AMDMicrophone`（MIT），这是带 **ACP 6.3 Phoenix** 支持分支的二进制
- 实机验证：机械革命无界 14 Pro（**7840HS / Phoenix**，ACP 6.3），macOS Tahoe 26.7.3 —— 内置麦"进入系统后加载正常"
- 匹配：`IOPCIMatch 0x15e21022`（本机 ACP 正是 `1022:15E2` rev `0x63`）
- 依赖：`org.voodoo.driver.VoodooHDA`（参考机同时启用 `VoodooHDA_BL.kext`）
- 部署：参考机放进 OpenCore `Kernel → Add`（其配置如此）；上游说明则要求装到 `/Library/Extensions`
  并放 `csr-active-config=01000000`

其它可选（机制更干净但未覆盖 rev 0x63）：
- `bluuesmokes/AMDACP6xMic`（内嵌 IOAudioFamily，OpenCore 直注，需 Xcode 自建，接受 0x60/0x62/0x6f）
- `vodangtue/Hackintosh-MSI-Bravo15-Radeon660M` → `src/ACPMic`（AuxKC，`-acpmic`，0x60/0x6F）

## sleep/S4/

- 来源：`yuyufeimike-commits/MECHREVO-Xingyao14-255-780M-macOS-Tahoe-Hackintosh`
  （**Radeon 780M `1002:1900` / Phoenix**，macOS Tahoe 26.6.2）
- 内容：`SSDT-S3-FAKE.aml` + `PhxSleepPolicy.kext`（`org.nullarc.PhxSleepPolicy` 1.0.0）
- 参考机配置改动：
  - `ACPI → Add` 追加 `SSDT-S3-FAKE.aml`
  - `Kernel → Add` 插入 `PhxSleepPolicy.kext`（Enabled，无 MinKernel/MaxKernel）
  - `Misc → Boot → HibernateMode`：`None` → `Auto`
  - `Booter → Quirks → DiscardHibernateMap`：`False` → `True`
  - 系统层：`sudo pmset -a hibernatemode 25 standby 0 autopoweroff 0 tcpkeepalive 0 powernap 0`
- 状态：参考机**静态验证 PASS=17，尚未完成第一次真实睡眠→唤醒实测**（原文档明确说"不要当作睡眠已修好"）
- 原理：固件无 S3，只对 Darwin 伪造 `_S3`，拦截睡眠策略只放行 `kTypeHibernate`（type 4 / mode 25），走 S4 写盘休眠

## 指纹（无解）

Goodix `27C6:5F10` 全网只有 Linux `libfprint` 方案（`Sbenazar/goodix-5f10-libfprint`、
`levantez/goodix-5f10-linux-driver`、`daailouivan/goodix-5f10-linux` 等），**没有任何 macOS kext**。
