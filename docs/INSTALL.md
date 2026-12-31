# HONOR BRI-XX 完整安装文档（Windows + macOS 双系统 · 无 U 盘 · DiskGenius 写入引导）

适用机型：**荣耀 BRI-XX，Ryzen 7 8845HS / Radeon 780M `1002:1900`**
配套 EFI：本仓库 `EFI/`（OpenCore **1.0.8**，官方 `ocvalidate` 校验通过）

> **先读这段**
> 本文档把「能照做的步骤」和「只能上机验证的未知」分开标注。
> 标 ⚠️ 的是**真实风险点**，标 ❓ 的是**未实测、可能失败**的环节。
> 全套方案含实验性内核态 GPU 驱动。核显 `1002:1900` 在支持列表内（PhxBringup/PhxAccel `IOPCIMatch` 含 `0x1900`，nullarc README 支持 `1002:15bf, 1900`），**点亮本身不是未知数**；需实测的是你这块 2560×1600@120Hz 面板的刷新率/时序（同芯片异面板可能只到 60Hz，见 nullarc issue #55）。
> 动手前请完整备份，并记录 BitLocker 恢复密钥。

阅读顺序：本文 §1→§9 照做；逐项技术依据见 `PORT-PLAN.md`；分阶段排错见 `BOOT-GUIDE.md`。

---

## §1 前提检查清单

| 项 | 要求 | 怎么确认 |
|---|---|---|
| 备份 | Windows 重要数据已备份 | 外置盘/云 |
| BitLocker | 若 C: 已加密，**先取得恢复密钥** | 设置→隐私和安全性→设备加密；或 `manage-bde -protectors -get C:` |
| 磁盘空间 | 目标盘可腾出 ≥150GB（macOS 本体+应用） | 见 §2 |
| 网络 | **安装器内必须能上网**（在线恢复安装） | 见 §6，这是最容易被忽略的硬前提 |
| Python 3 | 用于下载镜像 | `python --version` |
| DiskGenius | 用于分区与写入 ESP | 已装 |

---

## §2 磁盘现状（自行确认）

本仓库不记录任何一台具体机器的分区表。动手前请先在 Windows 的 **磁盘管理**（`diskmgmt.msc`）
或 **DiskGenius** 里看清自己的磁盘与分区，确认下面三件事，再决定把 macOS 放在哪块盘：

| 要确认的事 | 在哪里看 | 为什么重要 |
|---|---|---|
| 系统盘在哪块、有没有单独的 ESP | 磁盘管理 → 磁盘列表 | Windows 的 ESP 通常 100–300 MB；共用会覆盖 Windows fallback 引导 |
| 目标磁盘剩余空间是否 ≥150 GB | 磁盘管理 → 各分区容量 | macOS 本体 + 应用建议 150 GB 以上 |
| 目标磁盘是否已启用 BitLocker | `manage-bde -info C:` | 加密分区调整前必须先拿到恢复密钥 |

> 本仓库的 `EFI/config.plist` 已清空本机 SMBIOS 三码与磁盘相关标记；EFI 不依赖硬盘拓扑，
> 只要放到任一 FAT32 的 ESP 根目录即可引导。**分区操作请你自己用 DiskGenius 或磁盘管理执行。**

---

## §3 双系统磁盘规划（推荐方案）

**原则：macOS 放到与你 Windows 系统盘不同的另一块磁盘（或另一块空闲空间），互不覆盖。**
下面的示例用「目标盘」代指你选定的那块盘，用 `X:` 代指该盘上可压缩的分区。

在目标盘上腾出三块空间（从该盘一个数据分区压缩，DiskGenius 无损调整）：

| 新分区 | 大小 | 文件系统 | 用途 |
|---|---|---|---|
| A | **300 MB** | FAT32，类型设为 **EFI system partition** | 放 OpenCore（独立 ESP） |
| B | **8 GB** | FAT32，普通数据分区 | 放 macOS 恢复镜像 |
| C | **≥150 GB** | 先留未分配 / 或 FAT32 占位 | macOS 安装目标，安装时格成 APFS |

为什么用**独立 ESP** 而不是共用 Windows 系统盘上那个 ESP：

> ⚠️ Windows 的 ESP 里通常已有 `\EFI\Boot\bootx64.efi`（Windows 的 fallback 引导）。
> 本仓库 `EFI/BOOT/BOOTx64.efi` 是 **OpenCore** 的同名文件，直接复制会**覆盖 Windows 的 fallback**。
> 用独立 ESP 可以完全不碰 Windows 引导，出问题只需在 BIOS 里改回启动顺序即可。

如果你坚持共用 Windows 的 ESP（本 EFI 约 19 MB，容量通常够）：
**必须先把 ESP 全部内容备份到本地文件夹**，且只复制 `OC` 目录、**不要覆盖 `BOOT`**，
然后按 §7 手动添加指向 `\EFI\OC\OpenCore.efi` 的启动项。

---

## §4 用 DiskGenius 建 ESP 并写入引导

1. 打开 DiskGenius，左侧选中**你选定的目标盘**（不是 Windows 系统盘）。
2. 右键该盘上要压缩的分区（示例里的 `X:`）→ **调整分区大小**，从尾部腾出 `300MB + 8GB + 150GB`（或你想要的 macOS 容量）。
   ⚠️ 调整分区前确认已备份；过程中不要断电。
3. 在空闲空间**新建分区 A**：大小 300MB，文件系统 **FAT32**。
   建好后右键该分区 → **更改分区参数 / 设置分区类型**，把类型 GUID 设为
   `C12A7328-F81F-11D2-BA4B-00A0C93EC93B`（EFI system partition）。
   DiskGenius 里通常可直接选择「EFI 系统分区」类型。
4. 新建**分区 B**：8GB，FAT32，卷标建议 `MACINSTALL`（普通数据分区，不要设成 ESP）。
5. 剩余 ≥150GB 先**保持未分配**，留给 macOS 安装器自己处理（见 §8）。
6. 给分区 A 临时**指派盘符**（DiskGenius 可直接浏览 ESP，也可指派盘符后用资源管理器）。
7. 把本仓库 **`EFI/` 目录下的内容**复制进分区 A，使最终结构为：
   ```
   分区A:\EFI\BOOT\BOOTx64.efi
   分区A:\EFI\OC\OpenCore.efi
   分区A:\EFI\OC\config.plist
   分区A:\EFI\OC\ACPI\*.aml
   分区A:\EFI\OC\Drivers\*.efi
   分区A:\EFI\OC\Kexts\*.kext
   分区A:\EFI\OC\Tools\OpenShell.efi
   ```
   ⚠️ 注意是「`EFI/` 的内容」而不是「`EFI` 文件夹本身」——
   不要写成 `分区A:\EFI\EFI\OC\...`，那样引导不了。
8. 复制完**校验**：`分区A:\EFI\OC\config.plist` 应约 58 KB；
   `Kexts` 下应有 27 个 `.kext` 目录。

---

## §5 macOS 镜像下载详细教程

#*** 方案 A：macrecovery 在线恢复镜像（推荐 · 不需要 Mac · 不需要 U 盘）

OpenCore 官方工具已随仓库提供，**已核实可用**。

**第 1 步：确认机型 ID 有效**

本仓库 `tools/upstream-utils/macrecovery/boards.json` 中：
```
Mac-27AD2F918AE68F61  ->  26.7
```
这是 MacBookPro16,1 的 board-id，对应 **macOS Tahoe 26.7**，与本项目目标版本一致。
（已实测确认该键存在；`boards.json` 的键是 board-id，值是 OS 版本号，不是机型名。）

**第 2 步：下载**

在仓库根目录打开 PowerShell 或 CMD：
```bat
cd tools\upstream-utils\macrecovery
python macrecovery.py -b Mac-27AD2F918AE68F61 -m 00000000000000000 download
```
或用官方批处理（自动找 Python）：
```bat
macrecovery.bat -b Mac-27AD2F918AE68F61 -m 00000000000000000 download
```

参数含义：
- `-b` board-id（决定拿到哪个版本）
- `-m` MLB，全零即可（恢复下载不校验真实 MLB）
- `download` 动作
- 默认输出目录就是 **`com.apple.recovery.boot`**（`-o` 可改）

**第 3 步：确认产物**

命令会在当前目录生成：
```
com.apple.recovery.boot\
├── BaseSystem.dmg
└── BaseSystem.chunklist
```
工具会自动用 chunklist **校验镜像完整性**，看到校验通过再往下走。

⚠️ **检查 `BaseSystem.dmg` 大小**：FAT32 单文件上限 4 GB。
若它超过 4 GB，分区 B 装不下 —— 此时改用方案 C（完整安装器），或把分区 B 格成 HFS+（需 Mac 环境）。
一般 Tahoe 恢复镜像在 1–2 GB 量级，8 GB 分区足够。

**第 4 步：放到分区 B**

把**整个 `com.apple.recovery.boot` 文件夹**复制到分区 B 的**根目录**：
```
分区B:\com.apple.recovery.boot\BaseSystem.dmg
分区B:\com.apple.recovery.boot\BaseSystem.chunklist
```
⚠️ 文件夹名必须**一字不差**（全小写、点分隔）。OpenCore 靠这个名字识别恢复启动项。

**常见报错**
| 现象 | 原因 / 处理 |
|---|---|
| `HTTP Error 403` | board-id 或 MLB 不被接受；换用 `boards.json` 里其它键试 |
| 卡住不动 / 超时 | Apple CDN 网络问题，换网络或重试；加 `-v` 看详细日志 |
| `Invalid chunklist` | 下载不完整，删掉输出目录重下 |
| 拿到的版本不是 26.x | 该 board-id 已被 Apple 指向旧版；换键或改用方案 C |

### 方案 B：真 Mac 制作完整安装器（离线安装，最稳）

有一台真实 Mac 时：App Store 下载 macOS Tahoe → 用 `createinstallmedia` 制作介质。
**优点：安装过程不需要联网**，绕开 §6 的硬前提。
缺点：需要 Mac，且常规做法需要 U 盘（你不想用 U 盘，则优先方案 A）。

### 方案 C：Windows 上取完整安装器（折中）

用 `corpnewt/gibMacOS` 在 Windows 下载官方 `InstallAssistant.pkg`。
但把它展开成可引导的安装介质通常仍需 macOS 环境，步骤比方案 A 复杂得多。
**仅当方案 A 的镜像超过 FAT32 上限、或安装器内无法联网时才考虑。**

---

## §6 ⚠️ 最容易被忽略的硬前提：安装器内必须能上网

**方案 A 是「在线恢复安装」**：恢复环境启动后，安装器要**从 Apple 服务器下载完整系统**（数 GB）。
恢复环境里没有网络 = 装不下去。

而你这台机器的网络现状：
- **Wi-Fi（Qualcomm WCN685x）**：EFI 已合入 `WCN6855-macOS` v0.0.11 驱动，但**恢复环境/安装器内是否生效未验证**；
  安装器联网仍以 USB 热点 / 有线网卡为准
- USB 有线网卡：若你手头有 USB 网卡，恢复环境是否自带驱动 ❓ **不确定**，只能作为备选

**可靠程度排序：**
1. **iPhone USB 个人热点** —— macOS 原生支持，恢复环境下通常可用，**最推荐**
   （iPhone 用数据线连电脑，手机上开启「个人热点」并信任此电脑）
2. USB 有线网卡 —— 可以试，不保证
3. 依赖已合入的 WCN6855 Wi‑Fi 驱动（EFI 已带，但安装器内未验证）
4. 改用**方案 B 完整安装器**（离线安装，不需要网络）

> 如果你没有 iPhone、也没有 USB 有线网卡 —— 在线恢复安装可能卡住。
> 此时请用方案 B（离线完整安装器）或先确认已合入的 Wi‑Fi 驱动在恢复环境里生效。

---

## §7 BIOS 设置与 UEFI 启动项

**BIOS（开机按 F2 / Del，荣耀机型通常是 F2）**
| 项 | 设为 |
|---|---|
| Secure Boot | **Disabled**（必须） |
| Fast Boot | Disabled |
| CSM / Legacy Boot | Disabled（纯 UEFI） |
| SATA / NVMe 模式 | AHCI / 原生 NVMe（不要 RAID） |
| UMA 显存 | **保持原厂 512 MiB**（实测本机就是 512MiB，与上游一致，别改） |
| VT-d / IOMMU | 可先保持开启；若卡 PCI 枚举再关 |

**添加 UEFI 启动项**（三种途径，任选）
1. **BIOS 里直接添加**：找 `Add Boot Option` / `Boot Option Priorities`，
   浏览到分区 A 的 `\EFI\BOOT\BOOTx64.efi`，命名为 `OpenCore`，设为第一启动项。
2. **DiskGenius**：部分版本提供「设置 UEFI 启动项」功能，可直接添加指向该文件的条目。
3. **EasyUEFI**（Windows 下）：新建条目 → 类型 Linux/其它 → 选择分区 A → 指向 `\EFI\BOOT\BOOTx64.efi`。

⚠️ 不要用 `bcdedit /set {bootmgr} path` 去改 Windows 引导管理器路径 —— 那会动 Windows 引导链，
出问题更难恢复。用上面三种之一。

---

## §8 安装流程

1. 重启，从 **OpenCore** 启动（BIOS 第一启动项，或开机按 F12 选）。
2. OpenCore 菜单里应能看到：
   - `Windows`（自动扫描到 Windows 系统盘的 Windows 引导）
   - `macOS Base System` / `UEFI: ...`（分区 B 的恢复镜像）
   - `OpenShell`（辅助工具，排错用）
   ❓ 若看不到恢复项：确认文件夹名是 `com.apple.recovery.boot` 且在分区根目录；
   本 config 的 `ScanPolicy=0`（不限制扫描），仍看不到就进 OpenShell 用 `map` 看分区是否被识别。
3. **首次引导建议先按 `BOOT-GUIDE.md` 的 P1 精简 kext**，确认能进恢复环境再逐步加回。
4. 进入恢复环境后：
   - 先确认**网络可用**（§6）。恢复环境右上角/菜单栏可看网络状态。
   - 打开**磁盘工具** → 选中目标盘上那块 ≥150GB 空闲空间 → 新建卷，格式 **APFS**，
     名称如 `Macintosh HD`。
     ⚠️ **千万不要动 Windows 系统盘**。磁盘工具里按容量和位置仔细核对。
   - 退出磁盘工具 → **重新安装 macOS** → 目标选刚建的 APFS 卷。
5. 安装会**重启多次**。每次重启都要**从 OpenCore 启动**，并选择：
   - 中途：`macOS Installer`（临时安装卷）
   - 完成后：`Macintosh HD`
   ⚠️ macOS 安装器可能在目标盘上**自建一个 ESP** 并把自己设为第一启动项。
   若某次重启直接进了 macOS 安装而没经过 OpenCore，回 BIOS 把 **OpenCore 改回第一**。
6. 走完设置向导进桌面后，先做 §9 的安装后配置，再按 `BOOT-GUIDE.md` P2→P7 逐项启用功能。

---

## §9 安装后配置

### 9.0 进桌面后第一件事：先锁死睡眠（防自动睡死）

首次进桌面前先做这一步，与参考机 `beiqi7/METAPHYUNI-MetawiseBook-7840H-Hackintosh` 的初装流程一致：

```bash
sudo pmset -a disablesleep 1 sleep 0 hibernatemode 0 standby 0 autopoweroff 0 powernap 0 proximitywake 0 tcpkeepalive 0 womp 0
sudo pmset -c displaysleep 10
sudo pmset -b displaysleep 5
```

原因：macOS 传统睡眠走 S3，本机固件在 Windows 侧只报告 S0 低电量待机 + 休眠（`powercfg /a`），
S3 是否可用**未经实测**；先锁死避免自动睡死。确认加速栈稳定后，再按参考机思路决定是否启用
浅层睡眠（参考机用 `sleep-wake/` 的 `PhxS0ix` + 用户态唤醒守护，且硬锁 `26.7.5 / XNU 25.6.0`，
**不可直接照搬**本机）。

### 9.1 显示（内屏 2560×1600 HiDPI）
把 `display/DisplayProductID-c97.plist` 安装为：
```
/System/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-9e5/DisplayProductID-c97
```
（先备份原目录；需要关闭 SIP 或使用可写路径，具体依 Tahoe 的卷保护策略）
提供 1280×800 / 1440×900 / 1680×1050 / 1920×1200 四档 HiDPI。

### 9.2 GPU 固件与加速产物（本轮已补齐）
`post-install/` 现在包含完整栈，**版本已按上游 commit 固定**（见 `post-install/manifest.json`）：

| 目录 | 内容 | 说明 |
|---|---|---|
| `firmware/` | 15 个微码：`gc_11_0_1_*`、`psp_13_0_4/13_0_11`、`sdma_6_0_1`、`vcn_4_0_2`、`dcn_3_1_4_dmcub` | **PhxBringup 经 PSP 加载 GPU/显示固件必需** |
| `runtime/` | `phxboot.sh`、`kinst.sh`、`full.sh`、`LaunchDaemons`、`phxctl`、`vcnup` | GPU 拉起、AuxKC 重建、VCN 固件加载编排 |
| `ext-display/` | `dmubboot`、`hdmid_wait`、`ddcbb`、`fb1cfg`、`edp-on.sh` 等 | 内屏点亮与外接输出 |
| `native-metal/` | `NVMTLDriver.bundle` | 自研 Metal 3 |
| `phxva/` | VCN 4.0.2 四件套 | AV1/HEVC/VP9/H.264 硬编解 |
| `nvmtl/` | RADV 回退路径 | 出问题可切回 |
| `wujiebar/` | `WujieBar.app` | 菜单栏控制中心 |
| `upstream-scripts/` | `install_vcn.sh`、`switch_metal_driver.sh`、`rollback_*.sh` 等 | 官方安装/回滚脚本 |

⚠️ **这些脚本与固件是按无界 14 调的**。安装路径与红线照用，但**面板相关参数需按本机 2560×1600 调整**。
执行前务必先读脚本，别盲跑。核心红线：
- 严禁修改 macOS 密封系统卷（SSV）
- 禁止裸 `--native` 重启；用 `switch_metal_driver.sh --upgrade-ws`
- 开机 90 秒保护期内不要重启（等 `/var/db/phxboot.pending` 消失）
- `amfi=0x80` 下不要在系统设置里碰 FileVault；同时 FairPlay 视频（Apple TV+、Safari 里的 Netflix）会失效，部分校验代码签名的 App 可能拒绝运行
- 保持 `revpatch=sbvmm`、`revcpu=0`；**禁止** `revpatch=cpuname`

救砖（退回软件帧缓冲）：
```bash
sudo touch /Users/Shared/gpu/phxboot-off && sudo nvram -d phxfb-boot && sudo reboot
```

**自动回退**（`post-install/runtime/phxboot.sh` 内置）：某次启动 GPU 拉起没走完（挂起/断电），
下一次启动会自动跳过加速栈并建 `phxboot-off`；WindowServer 在 90 秒内崩 3 次会自动退回固件帧缓冲；
1 小时内 3 次 GPU 挂起同样回退。手动关闭/恢复：`touch` / `rm` `/Users/Shared/gpu/phxboot-off`。

**开启自动登录**：若用 `--windowserver` 模式，**重启前先在「系统设置 → 用户与群组」打开自动登录**，
否则 GPU 路径下登录窗口可能黑屏（nullarc INSTALL 明确要求）。

**验收命令**（nullarc 给出的三条标准）：
```bash
tail -n 3 /var/log/phxboot.log                 # 末尾应为 done
system_profiler SPDisplaysDataType | grep -E "Chipset Model|Metal"   # AMD Radeon 780M + Metal 3
sysctl debug.nvaccel_iop_ok | head -1          # 画面变化时应持续增长
```

### 9.3 音频
已合入 SN6140 定制 AppleALC（`14F1:1F87`，layout 15）+ `SimpleHDA`。
若无声：加 `-shdavd`（SimpleHDA 通用后端）先试出声；仍不行再 Linux live USB 抓 codec dump
→ `tools/codec_dump_to_applealc.py` 精调（见 `PORT-PLAN.md` C 节）。
⚠️ 内置麦克风走 AMD ACP PDM，**与 HDA/AppleALC 无关**，需按 §9.6 A 单独安装 `AMDMicrophone.kext`；
外接耳机麦可能经 combo jack 工作（layout 15 的 `0x19→0x13`，待实测）。

### 9.4 USB
当前用 `USBToolBox + UTBDefault`（宽松映射，安全）。进系统后用 USBToolBox 逐口插拔生成精确映射。
**内建三口必须 `UsbConnector=255`**：XHC0 PRT3 摄像头、PRT4 指纹、PRT5 蓝牙。

### 9.5 双系统时间不一致
Windows 用本地时间、macOS 用 UTC，来回切会差 8 小时。在 **Windows** 侧改注册表：
```
HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation
新建 DWORD: RealTimeIsUniversal = 1
```
然后重启 Windows 并重新校准时间。

### 9.6 内置麦克风（AMD ACP 6.3）与 S4 休眠

#### A. 内置麦克风 —— 需要进系统后手动安装

`EFI/OC/Kexts/AMDMicrophone.kext` 已随 EFI 分发，但在 `Kernel → Add` 中是 **`Enabled = false`**。
原因：Tahoe 上 `IOAudioFamily` 加载很晚，从 OpenCore 注入的旧式 kext 链接不上（上游文档与
`AMDACP6xMic` 都这么写）。正确做法是进系统后装进 `/Library/Extensions`：

```bash
sudo cp -R /Volumes/EFI/EFI/OC/Kexts/AMDMicrophone.kext /Library/Extensions/
sudo chown -R root:wheel /Library/Extensions/AMDMicrophone.kext
sudo chmod -R 755 /Library/Extensions/AMDMicrophone.kext
sudo kmutil load -p /Library/Extensions/AMDMicrophone.kext
```

重启后在「系统设置 → 隐私与安全性」里允许扩展，再到「声音 → 输入」确认出现 `AMD Digital Microphone`
（或 `AMD Phoenix ACP 6.3 Microphone`）。本机 `csr-active-config=0x87f` 已含 `CSR_ALLOW_UNTRUSTED_KEXTS`，
无需再改 SIP。

> 这份 kext 来自 `bbbbrt/mechrevo-wujie14pro-7840hs-780m-hackintosh-efi`（7840HS / Phoenix 实测可用），
> 我们只把 `Info.plist` 的 `VoodooHDA` 依赖换成了 `com.apple.iokit.IOAudioFamily`（二进制里本来就只有
> IOAudioFamily 符号）。卸载：删掉 `/Library/Extensions/AMDMicrophone.kext` 后重建缓存重启。

#### B. S4 休眠 —— 配置已合入，系统层还需两行 pmset

配置层已经就位：`SSDT-S3-FAKE.aml`（已启用）、`PhxSleepPolicy.kext`（已启用）、
`Misc → Boot → HibernateMode = Auto`、`Booter → Quirks → DiscardHibernateMap = True`。
进系统后执行：

```bash
sudo pmset -a hibernatemode 25 standby 0 autopoweroff 0 tcpkeepalive 0 powernap 0
```

验证（插电 + 备好救砖 U 盘）：

```bash
sysctl debug.phxsleep_installed debug.phxsleep_calls debug.phxsleep_last_type debug.phxsleep_last_mode
# 期望：installed=1, last_type=4, last_mode=25
sudo pmset -g | grep -i hibernatemode
ls -l /var/vm/sleepimage
```

> ⚠️ **参考机也只做到"部署 + 静态验证"，没做过真实睡眠→唤醒**。首次测试务必插电、保存好文档、
> 备一张可启动 U 盘。失败回滚：`HibernateMode` 改回 `None`、`DiscardHibernateMap` 改回 `False`，
> 删掉 `SSDT-S3-FAKE.aml` 与 `PhxSleepPolicy.kext` 两项，`sudo pmset -a hibernatemode 3 standby 1`。
> 在验证通过前，§9.0 的 `pmset disablesleep 1` 仍是推荐默认。

---

## §10 Windows 侧注意事项

- ⚠️ **关闭快速启动与休眠**：控制面板→电源选项→选择电源按钮功能→取消「启用快速启动」；
  管理员 CMD 执行 `powercfg /h off`。否则共享分区可能被写坏。
- ⚠️ **BitLocker**：改动引导可能触发恢复界面，务必先存好恢复密钥。
- 不要在 Windows 磁盘管理里「初始化」或「格式化」macOS 的 APFS 分区（Windows 认不出，会提示格式化 —— **点取消**）。
- 想默认进 Windows：BIOS 把 Windows Boot Manager 设第一，需要 macOS 时开机按 F12 选 OpenCore。
  想默认进 OpenCore 菜单：把 OpenCore 设第一，在菜单里选系统（推荐）。

---

## §11 排错速查

| 现象 | 优先尝试 |
|---|---|
| 没有 OpenCore 菜单 | BIOS 启动项指错文件；确认是分区 A 的 `\EFI\BOOT\BOOTx64.efi`；Secure Boot 是否关了 |
| 菜单里没有恢复项 | 文件夹名/位置不对；OpenShell 里 `map` 看分区；确认 FAT32 |
| 卡内存映射 / no suitable memory | 本机 FCH 在 `0xFED80000`（上游 `0xFD000000`）。试开启 `DevirtualiseMmio` 并填 `EFI/mmio-candidates.json` 里的地址 |
| 卡 PCI 枚举 | `DisableIoMapper=true`，或 BIOS 关 VT-d |
| 黑屏无显示 | ❓ 显卡未点亮。退 P1 精简 kext（先只留 PhxBringup）、临时去掉 `phxfb2=1 phxfb3=1` 排除外接头干扰；进系统后用 §9.2 救砖命令回 GOP |
| 键盘无反应 | `SSDT-KBD-CID` 已补 PNP0303；仍不行则做 `FUJ7401→PNP0303` 的 `_HID` 改名补丁 |
| 触控板无反应/丢单击 | ❓ AMD GPIO 中断支持有限，改轮询模式 |
| 安装器下载失败 | 网络问题，见 §6；换 iPhone USB 共享 |
| 重启后直接进 Windows | BIOS 启动顺序被改，把 OpenCore 设回第一 |

---

## §12 明确做不到的部分

| 功能 | 状态 |
|---|---|
| Wi-Fi / 蓝牙 | ✅ 已合入 WCN6855 社区驱动；AirDrop/接续未默认开启，**待实测** |
| **内置麦克风** | ✅ 已随 EFI 分发 `AMDMicrophone.kext`（Phoenix ACP 6.3，**默认禁用**），进系统后按 §9.6 装到 `/Library/Extensions` |
| 外接耳机麦 | ⚠️ 由 layout 15 的 `0x19→0x13` 提供，**待实测** |
| 摄像头 `3277:0045` | ✅ 标准 UVC（`Class_0e/SubClass_03/Prot_00`），**大概率免驱，待实测**（需 PRT3 端口映射 255） |
| 指纹 `27C6:5F10` | ❌ macOS 无第三方指纹驱动 |
| NFC、NPU、Nahimic 音效、荣耀 WMI | ❌ macOS 无驱动，永久缺失 |
| **睡眠** | ⚠️ 固件无 S3；**S4 休眠已合入配置**（`SSDT-S3-FAKE` + `PhxSleepPolicy` + `HibernateMode=Auto` + `DiscardHibernateMap=True`），未做真实睡眠实测 —— 见 §9.6。注意 nullarc B-08 警告：Firebat 上强制开 S3 唤醒会死机，首次测试务必先做回滚准备 |
| 休眠（hibernate） | ⚠️ 未验证 |
| 0.34W S0i3 深度睡眠 | ❌ 本机 DSDT 无 `_SB.LPS0`/`_GPE.LXEN`，不可复现 |
| 音频（扬声器） | ✅ 已合入 SN6140 定制 AppleALC（layout 15）+ SimpleHDA，**待实测**，见 §9.3 |
| 显卡加速 | ✅ `1002:1900` 在支持列表（`IOPCIMatch` 含 `0x1900`）；⚠️ 本机 2560×1600@120 面板时序/刷新率**待实测**（同芯片异面板可能只到 60Hz） |

---

## §13 合规提示与法律声明

- **Apple 软件许可协议通常限定 macOS 仅在 Apple 硬件上运行**。本方案仅供个人学习、技术研究与**非商业**使用，
  是否安装 macOS 由你自行判断并承担合规责任。
- **PolyForm Noncommercial 1.0.0**：本仓库中源自 NullMoth 的组件（`PhxAccel`、`NVMTLDriver` 等）**禁止商业使用**，
  并须附 `Required Notice: Copyright (c) 2026 NullMoth Systems (https://nullmothsystems.com)`。
- **AMD GPU/VCN 微码**（`post-install/firmware/`）仅可按二进制形式再分发，**禁止逆向工程**。
- 本仓库**不含**任何 Apple 专有镜像/驱动/固件、OEM VBIOS dump、MSDM 密钥或真实序列号；macOS 需自行合法取得。
- 完整条款（无担保、风险自担、非官方声明、商标说明）见仓库根目录 **`DISCLAIMER.md`**；
  第三方来源与许可分层见 **`NOTICE.md`** 与 **`LICENSES/`**。使用即视为同意。**本声明不构成法律意见。**