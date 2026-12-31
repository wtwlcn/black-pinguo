# 首次引导手册（HONOR BRI-XX）

本手册对应仓库内已组装完成并通过官方 `ocvalidate` 校验的 `EFI/`。

> **动手前必读**：先完整备份 Windows，记录 BitLocker 恢复密钥。本方案含实验性内核态 GPU 驱动，
> 有无法开机的风险。强烈建议先在**独立硬盘或 U 盘**上试引导，确认可用后再动主盘。
> **使用即视为同意 `DISCLAIMER.md` 的法律声明与免责条款。**

> **同平台已跑通的实例（可作参照）**：
> - `beiqi7/METAPHYUNI-MetawiseBook-7840H-Hackintosh` —— 玄派玄智星墨影（7840H / 780M `1002:15bf`，Tahoe 26.7.5），
>   实测 Metal 3 / VCN 4.0.2 / AirDrop / 电池 / 浅层睡眠全通，与上游 `wujie14` 同一套加速栈。
> - `luuumi-dev/nullarc` —— README 明确支持 `1002:15bf` 与 **`1002:1900`**（参考机 Firebat U6C 即 780M `0x1900`）。
> 本机 GPU 就是 `1002:1900`（与参考机同芯片家族），所以**核显加速这条路是被验证过的**，
> 我们只是把同一套栈移植到 BRI-XX 的面板/EC 拓扑上。

---

## 0. 现在的完成度

| 项目 | 状态 |
|---|---|
| OpenCore 1.0.8 本体 + BOOTx64.efi | ✅ 已就位 |
| 4 个 UEFI 驱动 | ✅ 已就位 |
| 28 条启用 kext（27 个 bundle，含全部依赖） | ✅ 已就位，配置引用逐个核对存在 |
| 27 条 AMD Vanilla 内核补丁 | ✅ 已就位，核心数补丁为 8 核（与 8845HS 一致） |
| 6 张 SSDT（5 启用 + 1 可选） | ✅ 已编译为 AML；`SSDT-S3-FAKE.aml` 为 Darwin 伪造 `_S3`，`SSDT-ALIB.aml` 修 USB-C ALIB 事件 |
| SMBIOS 三码 | ⚠️ 占位值（开源前已清空），**用前必须自行生成**，见第 6 节 |
| `ocvalidate` 官方校验 | ✅ **No issues found** |
| 内置麦克风（ACP 6.3 PDM） | ✅ `AMDMicrophone.kext` 已入 EFI，**禁用**；进系统后装 `/Library/Extensions` |
| 显卡加速 / VCN 硬解产物 | ✅ 已下载至 `post-install/`，需进系统后安装 |
| **macOS 安装镜像** | ❌ **需你自行准备**（见第 2 节） |
| **Wi-Fi / 蓝牙** | ✅ 已合入 `WCN6855-macOS` v0.0.11（含 `0489:E0E1` 蓝牙 personality），未实机验证 |
| **音频** | ✅ 已合入 SN6140 定制 AppleALC（layout 15）+ SimpleHDA，未实机验证 |
| **内置麦克风** | ✅ 已合入 `EFI/OC/Kexts/AMDMicrophone.kext`（**默认禁用**，进系统后装 `/Library/Extensions`） |
| **睡眠** | ✅ 已合入 S4 组件（`SSDT-S3-FAKE` + `PhxSleepPolicy` + `HibernateMode=Auto` + `DiscardHibernateMap=True`），**未实测** |

---

> **无 U 盘 / DiskGenius 双系统方案见 `docs/INSTALL.md`** —— 那份文档含镜像下载详细教程、
> 独立 ESP 创建与写入步骤、UEFI 启动项添加、安装器联网硬前提与双系统时间修正。
> 本文侧重分阶段排错。

## 1. ESP 分区：怎么放 EFI

OpenCore 需要一个 FAT32 的 ESP。**本仓库不记录任何一台机器具体的分区表**；
先在 Windows 的磁盘管理（`diskmgmt.msc`）或 DiskGenius 里看清自己的磁盘布局，再按风险从低到高选一种做法：

**方案 A0（推荐）：在非系统盘上建独立 ESP**
在一块**不是 Windows 系统盘**的磁盘（或该盘的剩余空间）上新建 300MB FAT32 并设为 EFI 系统分区，
写入本仓库 `EFI/` 内容，完全不碰 Windows 引导。详细步骤见 `docs/INSTALL.md` §3–§4。

**方案 A：U 盘试引导**
把 U 盘格式化为 GPT + 一个 FAT32 分区（≥300MB），将本仓库 `EFI/` 整个复制进去。
从 U 盘启动，完全不碰内置硬盘。验证通过后再考虑落地。

**方案 B：在另一块磁盘上新建专用 ESP**
若另一块磁盘已有数据分区但没有 ESP，从该分区腾出 ~500MB 新建 FAT32 并标记为 ESP，
把 `EFI/` 放进去。这也符合上游"OpenCore 独立驻留专用 ESP"的建议。
**分区操作请你自己用磁盘管理或 DiskPart 执行，我不会代做。**

**方案 C：共用 Windows 系统盘上现有的 ESP**
容量通常够（本 EFI 约 19MB），但与 Windows 引导共用一个分区，改动风险更高。
若选此项，务必先备份该 ESP 的全部内容，且只复制 `OC` 目录、不要覆盖 `BOOT`。

---

## 2. 准备 macOS 安装镜像

我不能提供 macOS 镜像。两条正规路径：

**在线恢复安装（推荐，体积小）**
OpenCore 官方工具已随本仓库下载在 `tools/upstream-utils/macrecovery/`：
```bash
python macrecovery.py -b Mac-27AD2F918AE68F61 -m 00000000000000000 download
```
把生成的 `BaseSystem.dmg` / `BaseSystem.chunklist` 放到 U 盘的 `com.apple.recovery.boot` 目录。
注意：`boards.json` 里是否含 Tahoe 26 对应机型需自行确认；恢复安装的版本由 Apple 服务器决定。

**完整安装器**
在一台真实 Mac 上从 App Store 下载 macOS Tahoe，用 `createinstallmedia` 制作 U 盘。

---

## 3. BIOS 设置

- **Secure Boot：关闭**（必须）
- Fast Boot：关闭
- SATA/NVMe 模式：AHCI / 原生 NVMe（不要 RAID）
- VT-d / IOMMU：可保持开启（config 未启用 DisableIoMapper；若卡 PCI 再试关闭）
- UMA 显存：**保持原厂 512 MiB**（实测本机就是 512 MiB，与上游一致，不要改）
- CSM：关闭（纯 UEFI）

---

## 4. 首次引导：按阶段来，别一次全开

### P1 最小引导
先只留这些 kext 启用，其余在 config 里改 `Enabled=false`：
`Lilu` / `VirtualSMC` / `RestrictEvents` / `AMFIPass` / `NVMeFix` / `ForgedInvariant` / `AppleMCEReporterDisabler` / `PhxBringup`

boot-args 保留 `-v keepsyms=1`。`phxfb2=1 phxfb3=1` 是 PhxAccel 打开第 2/3 显示头（USB-C DP#1 / #2 外接）的参数，**不是面板时序参数、与 2880×1800 无关**；首次引导可先留着，如遇黑屏再单独去掉排查。

通过标准：能看到 OpenCore 引导菜单 → 选择安装器 → 出现 verbose 日志或安装界面。

**若卡在内存映射 / "no suitable memory"**：本机 FCH 在 `0xFED80000`（上游是 `0xFD000000`），
可尝试重新开启 `DevirtualiseMmio` 并填入 `EFI/mmio-candidates.json` 里的本机地址。

**若卡在 PCI 枚举**：试 `DisableIoMapper=true`，或 BIOS 关 VT-d。

### P2 核显
加回 `PhxAccel`（需先按第 5 节装到系统）与 GPU 相关 boot-args。
通过标准：内屏 2560×1600 正常出图、无花屏。
**这是整个方案的成败关键**：你的 GPU 是 `1002:1900` rev `0x06`（Hawk Point 780M），与上游 `1002:15bf`
同属 RDNA3 `gfx1103` 硅片；本包 `PhxBringup`/`PhxAccel` 的 `IOPCIMatch` 明确包含 `0x1900`，
nullarc 官方 README 也写明支持 `1002:15bf, 1900`（其参考机 Firebat U6C 就是 `0x1900`）。
所以**核显点亮不是未知数**；真正需要实测的是你这块 2560×1600@120 面板的刷新率/时序——
nullarc issue #55 报告过另一台 `0x1900` 机型（ThinkBook 14 G8+）内屏只跑 60Hz/1-3fps，
属面板级差异，与 GPU ID 无关。先按 P1 引导、再按 `docs/POST_INSTALL` 顺序部署加速栈。

失败可退：`sudo touch /Users/Shared/gpu/phxboot-off && sudo nvram -d phxfb-boot && sudo reboot` 回 GOP。

> **自动回退**（`post-install/runtime/phxboot.sh` 内置）：某次启动 GPU 拉起没走完（挂起/断电），下一次启动会自动跳过加速栈并建 `phxboot-off`；WindowServer 在 90 秒内崩 3 次会自动退回固件帧缓冲；1 小时内 3 次 GPU 挂起同样回退。手动关闭/恢复：`touch` / `rm` `/Users/Shared/gpu/phxboot-off`。

### P3 输入
加 `VoodooPS2Controller` + `VoodooPS2Keyboard`（`SSDT-KBD-CID` 已补 PNP0303）、
`VoodooI2C` + `VoodooI2CHID` + 三个 PlugIns。
触控板参数：I2C 地址 `0x2C`、400kHz、`\_SB.GPIO` 引脚 8。
若无响应或丢单击，改走轮询模式（AMD GPIO 中断支持有限）。

### P4 USB / 电池 / 亮度
加 `USBToolBox` + `UTBDefault`（宽松映射，安全）、`SMCBatteryManager` + `ECEnabler`、`BrightnessKeys`。
之后用 USBToolBox 在 macOS 上逐口插拔，生成精确映射替换 `UTBDefault`。
内建三口必须 `UsbConnector=255`：XHC0 PRT3 摄像头、PRT4 指纹、PRT5 蓝牙。

### P5 音频
已合入 SN6140 定制 AppleALC（`14F1:1F87`，`alcid=15`）+ `SimpleHDA`（Tahoe 恢复 AppleHDA）。
先确认扬声器；不行换 `alcid=16`/`17`，或加 `-shdavd` 走 SimpleHDA 通用后端。
仍不对再按 `PORT-PLAN.md` C 节用 Linux live USB dump 精调。

### P6 网络
已合入 `WCN6855-macOS` v0.0.11 四件套。首启 boot-args 只含
`itlwm_cc=CN itlwm_he=1 -itlwmwpa3 -btlfxboardid -btlfxlemask`（纯 Wi‑Fi + 蓝牙）。
确认可用后再加 AirDrop 参数：`-qcaadv -qwzawdlnative -itlawdlnativeup -itlawdlcoexdata
-itlawdlmitx -itlawdlelicit qwzawdlsamechan=2 -itlawdlhideinfra`。
**macOS 更新前去掉 `-qcaadv` 启动一次。**
过渡期：USB 有线网卡（若恢复环境自带驱动）或 iPhone USB 个人热点（原生支持）。
安卓 USB 共享需 HoRNDIS —— 上游以 **系统 .pkg** 形式发布，请在 macOS 里装官方 pkg，
不要指望 EFI 注入（本 config 已将其禁用）。

### P7 电源
最后再碰 `PhxCPPC`。**`PhxS0ix` 已从 config 移除**：本机 DSDT 无 `_SB.LPS0` / `_GPE.LXEN`，
0.34W S0i3 不可复现。目标定为常规睡眠唤醒稳定。

⚠️ **注意本机睡眠是高风险项**：Windows `powercfg /a` 仅报告「S0 低电量待机 + 休眠」，
S1/S2/S3 明确报「系统固件不支持」；DSDT 仍声明 `_S3/[3,3]`、`_S4/[4,4]`、`_S5/[5,5]`。
macOS 传统睡眠走 S3，**固件是否真支持必须实机验证**；在 P7 验证通过前，
建议在「系统设置 → 电池/节能」里**关闭自动睡眠**，先只当台式机用（关盖/休眠当作关机）。

---

## 5. 进系统后安装显卡加速与硬解产物

`post-install/` 内是上游已签名产物，**不属于 EFI**，需装到系统可写路径：

| 目录 | 内容 | 安装目标 |
|---|---|---|
| `native-metal/` | `NVMTLDriver.bundle`（自研 Metal 3） | `/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/PhxGPU/Native/` |
| `phxva/` | VCN 4.0.2 四件套（AV1/HEVC/VP9/H.264 硬编解） | `.../Library/PhxGPU/` |
| `nvmtl/` | 原厂 RADV 回退路径产物 | `/Library/GPUBundles/nvmtl/` |

`PhxAccel.kext` 已放在 `EFI/OC/Kexts/`，但上游要求它装到 `/Library/Extensions` 并重建 AuxKC。

**红线**：
- 严禁修改 macOS 密封系统卷（SSV）；上述路径是 Data 卷 firmlink，可写
- 禁止裸 `--native` 重启；用 `switch_metal_driver.sh --upgrade-ws`
- 开机 90 秒保护期内不要重启（等 `/var/db/phxboot.pending` 消失）
- `amfi=0x80` 下不要在系统设置里碰 FileVault；同时 FairPlay 视频（Apple TV+、Safari 里的 Netflix）会失效，部分校验代码签名的 App 可能拒绝运行
- OTA 升级前移除所有 `-btleadv*`（本 config 已移除）
- 保持 `revpatch=sbvmm`、`revcpu=0`；**禁止** `revpatch=cpuname`

上游安装脚本请从原仓库获取，本仓库不复制其脚本以免版本错配。

---

## 6. 三码与隐私

`EFI/OC/config.plist` 内的 SMBIOS 三码**开源前已清空为占位值**：
`SystemSerialNumber`/`MLB` 为 `REDACTED-*`，`SystemUUID` 全零，`ROM` 全零。
**用前必须自己生成**（`MacBookPro16,1`），否则无法正常引导激活 iMessage。

在 Windows 用仓库自带的官方 `macserial` 生成：
```bash
tools/upstream-utils/macserial.exe -m MacBookPro16,1 -n 1
```
把输出的 `SystemSerialNumber` 与 `MLB` 填入 `PlatformInfo → Generic`，
`SystemUUID` 用 `uuidgen` 生成，`ROM` 填一个**随机本地管理 MAC**（首字节 `02`，不是你本机网卡地址）。
也可用 [GenSMBIOS](https://github.com/corpnewt/GenSMBIOS) 一次性生成四项。
若 iMessage/FaceTime 激活异常，重新生成三码再试。

> 本仓库已开源，**不要把你自己的三码提交回来**；三码是每台机器（甚至每个安装）独立的标识。

---

## 7. 校验与复现

```bash
# 官方配置校验（应输出 No issues found）
tools/upstream-utils/ocvalidate.exe EFI/OC/config.plist

# 重新生成三张 SSDT 并回验
python tools/build_ssdt_aml.py

# 重新拉取全部组件
python tools/fetch_components.py

# 重新应用本机修正
python tools/finalise_config.py
```

**仍未验证**：所有内容都没有在 macOS 上实机跑过。`ocvalidate` 只保证配置结构合法，
不保证硬件能驱动。请按 P1→P7 逐阶段实测，每阶段失败就退回上一阶段。