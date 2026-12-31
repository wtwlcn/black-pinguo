# 逐项适配方案（详版）

每一项都标注：**实测依据 → 生成产物 → 验证方法 → 残留风险**。
所有"实测依据"来自本机 Windows 侧导出，可用 `tools/` 下脚本复现。

---

## A. ACPI：删掉 6 类无效表，新增 2 张本机表

### A1 必须删除的仓库 SSDT

| 仓库表 | 它定义的对象 | 本机实际情况 | 处置 |
|---|---|---|---|
| `SSDT-EC-USBX.aml` | `Scope(\_SB.PCI0.SBRG)` + `SBRG.EC` + `\_SB.USBX` | 本机**无 SBRG**；已有真实 EC `LPC0.EC0`（`_HID=PNP0C09`，`_CRS`=IO 0x62/0x66） | 删表，只保留 USBX 部分 → `SSDT-USBX.dsl` |
| `SSDT-HPET-PS2K.aml` | `\HPET._STA/_CRS` + `SBRG.PIC/TMR/RTC0/PS2K._CRS` | 本机 HPET 在 `\_SB.PCI0.HPET`；无 `PS2K`（raw DSDT 中 0 次）；无 SBRG | 删表 + 删对应 5 条补丁 |
| `SSDT-ADP1.aml` | `\_SB.ADP1._PSR` | 本机已有 `\_SB.ACAD`（`_HID=ACPI0003`，含 `_PSR`/`_STA`） | 删表，无需替代 |
| `SSDT-ALIB.aml` | `\_SB.ALIB`（2 参） | 本机 `\_SB.ALIB` **已存在**于 `SSDT_HONOR_EDK2_____00000002.aml`（2 参，off=1487） | 删表，否则对象重复定义报错 |
| `SSDT-DEEPIDLE.aml` | `\_SB.LPS0` + `\_GPE.LXEN` | 本机 DSDT 中 `LPS0`/`LXEN` 各 0 次；GPE 已被改名 `XL08/XL0D/XL0E/XL0F` | 删表，S0i3 另行处理 |
| `SSDT-CPUR.aml` | B550/A520 CPU 对象 | 本机 CPU 定义在 `SSD4` 的 `\_SB.PLTF.C000..C00F`（16 个，已确认） | 保持禁用（与仓库一致） |
| `SSDT-ALS0.aml` | 假环境光传感器 | 本机无 ALS0 | 可选，见 `SSDT-ALS0.dsl` |

### A2 必须保留复用的仓库 SSDT

**`SSDT-USB-Reset.aml`** —— 这是本次移植最有价值的发现之一。

它定义的 4 个 `_STA` 覆盖：
```
\_SB.PCI0.GP17.XHC0.RHUB
\_SB.PCI0.GP17.XHC1.RHUB
\_SB.PCI0.GP19.XHC3.RHUB
\_SB.PCI0.GP19.XHC4.RHUB
```
本机 DSDT 中这 4 个路径**逐字相同**，且本机**未定义任何 `RHUB._STA`**（已验证为空列表）→ 无对象冲突，可原样复用。已复制到 `EFI/ACPI/SSDT-USB-Reset.aml`。

### A3 新增的本机专属表

**`SSDT-USBX.dsl`**
- 依据：本机命名空间中 `\_SB.USBX` 不存在
- 作用：补 USB 供电属性，避免总线供电扩展坞/手机充电异常
- 参数取自仓库 AML 实测解码：`kUSBSleepPowerSupply=0x13EC(5100mA)`、`kUSBSleepPortCurrentLimit=0x0834(2100mA)`，Wake 同值
- 验证：进系统后 `ioreg -rc AppleUSBHostController | grep -i current`，接扩展坞不掉盘

**`SSDT-KBD-CID.dsl`**
- 依据：`\_SB.PCI0.LPC0.KBC0._HID = FUJ7401`（由 `0x01749A1A` 解码），且**无 `_CID`**
- 问题：VoodooPS2Controller 匹配 `PNP0303/030B/0320`，`FUJ7401` 不匹配 → 内置键盘可能不工作
- 方案：`Scope(\_SB.PCI0.LPC0.KBC0) { Name(_CID, EisaId("PNP0303")) }`
- 为什么用补 `_CID` 而不是改 `_HID`：`_CID` 不存在，新增无冲突；改 `_HID` 需字节补丁，风险更高
- 回退：若仍不识别，再做 `FUJ7401 → PNP0303` 的 `_HID` 改名补丁
- 验证：`ioreg -l | grep -i ApplePS2`，实测按键与 Fn 组合

### A4 ACPI 补丁处置

上游 8 条里 **7 条删除、1 条恢复**，字节匹配实测见附录 I。

- 删除的 7 条：`PIC _CRS` 与 `RTC0 _CRS` 虽在本机命中 1/2 次，但配套 SSDT 指向 `SBRG.*`，改名后无人补回资源 → 会破坏中断。**不能只删 SSDT 留补丁，也不能只删补丁留 SSDT。**
- **恢复的 1 条：`ALIB→XLIB`**。它的 `TableSignature` 是 `SSDT` 而不是 `DSDT`，此前只扫 DSDT 得出"0 次命中"，结论有误。实测本机 `SSDT_HONOR_EDK2_____00000002.aml` 命中 1 次，且该表的 `ALIB` 方法体（偏移 1487–2978）与 nullarc 参考机 Firebat U6C 的 SSDT **逐字节相同**；本机 DSDT 中 `ALIB(0x0C, …)` 调用出现 9 次。nullarc B-01：USB-C 热插拔时 EC 触发该调用，Darwin/ACPICA 下报 `AE_AML_NO_RETURN_VALUE` 并卡顿 20–30 秒。
  - 修复成对使用：`EFI/OC/ACPI/SSDT-ALIB.aml` + `ACPI/Patch` 里的 `Method(ALIB,2)→Method(XLIB,2)`（`Count=1`、`TableSignature=SSDT`），由 `tools/merge_alib_fix.py` 合入。
  - `SSDT-ALIB.aml` 只在 `_OSI("Darwin")` 且 `Arg0==0x0C` 时返回 `Zero`，其余参数继续转发 OEM 的 `XLIB`；非 Darwin 系统完全不受影响。

---

## B. 显示：BOE 2560×1600@120Hz

### 实测依据（原始 EDID 解码）
```
面板      BOE0C97   (EDID 1.4, 256 字节, 1 个扩展块)
厂商/产品  BOE / 0x0C97  →  DisplayVendorID 0x9E5, DisplayProductID 0xC97
原生时序   2560×1600 @120.00Hz
像素时钟   554.88 MHz
HTotal 2720 (HBlank 160, HSync off 48 / width 32)
VTotal 1700 (VBlank 100, VSync off 63 / width 6)
次时序     2560×1600 @60.00Hz, 277.44 MHz
VRR 范围   48–120 Hz
物理尺寸   34×22 cm
```

### 生成产物
`display/DisplayProductID-c97.plist`，含真实 `IODisplayEDID` 与 5 条 `scale-resolutions`：

| 条目 | 物理像素 | HiDPI 标志 | 等效逻辑分辨率 |
|---|---|---|---|
| 原生 | 2560×1600 | 否 | 2560×1600 |
| HiDPI | 2560×1600 | 是 | **1280×800** |
| HiDPI | 2880×1800 | 是 | **1440×900** |
| HiDPI | 3360×2100 | 是 | **1680×1050** |
| HiDPI | 3840×2400 | 是 | **1920×1200** |

安装到 `DisplayVendorID-9e5/DisplayProductID-c97`。

### 必须注意
- **不要复用**仓库的 `panel_edid.bin` / `panel_summary.json` / `DisplayProductID-717`（那是 2880×1800 面板）
- 亮度：本机有 `GP17.VGA.LCD._BCL` 与 `_BCM`，但**没有 `_BQC`** → macOS 无法回读当前亮度。若滑块与实际不同步，优先试 `SSDT-ALS0.dsl`，其次考虑补 `_BQC`
- 显示输出：`VGA._DOD` 返回 7 个输出 ID（实测解码），与无界 14 的四头拓扑不同；外接多屏需从本机 VFCT 提取 `vbios.bin`，不要用仓库的
- 120Hz / VRR：仓库的 ProMotion DRR 是针对 2880×1800 面板调的，本机 48–120Hz 需实测，**不要默认开启**

---

## C. 音频：SN6140（已合入社区定制 AppleALC，备选精调）

### 实测依据
```
codec        HDAUDIO\FUNC_01&VEN_14F1&DEV_1F87&SUBSYS_1EE72057&REV_1001
控制器        1022:15E3  →  PciRoot(0x0)/Pci(0x8,0x1)/Pci(0x0,0x6)
HDMI 音频     1002:AA01 on 1002:1640 (GP17.HDAU, _ADR=1)
ACP 协处理器   1022:15E2 (GP17.ACP, _ADR=5)
```

**关键验证**：下载上游 AppleALC `Resources/PinConfigs.kext/Contents/Info.plist` 并全量扫描，
`0x14F11F87` 命中 **0 条**。最接近的是 `0x14F11F86`（CX8050，layout 15 / 21）。
→ **官方 AppleALC + layout-id=21 不可能驱动这颗 codec**，仓库必然用了改版 AppleALC。

从本机驱动 `oem28.inf` 提取到的真实 OEM verb（combo jack 在 NID `0x1C`）：
```
0x01C4F0F3   加速 combo 检测
0x01C39000   关闭 tip-ring 检测
0x01C4C084   关闭 combo 按键
```
这些可直接用作改版 layout 的初始化 verb。

### 缺的那份数据
引脚默认表（pin config default）由 Windows 驱动运行时下发，**不写入注册表**（已确认 `HKLM\...\Control\Conexant` 不存在，codec `Device Parameters` 为空）。因此无法从 Windows 取得，我不会编造。

### 采集与生成流程
> 已确认 WSL2（`microsoft-standard-WSL2` 内核）看不到真实声卡：`/proc/asound`、`/sys/class/sound` 均不存在，且内核未编译 `snd-hda-intel`。采集必须在裸机 Linux live USB 下做。

1. 做 Ubuntu 22.04/24.04 live USB（Rufus/balenaEtcher），引导到 "Try Ubuntu"（勿安装）；
   `sudo apt update && sudo apt install -y alsa-utils pciutils`，确认 `cat /proc/asound/cards` 能看到 codec。
   导出 dump（不要截断/美化）：
   ```bash
   sudo cat /proc/asound/card*/codec#* > codec-all.txt
   grep -l -i "0x14f11f87" /proc/asound/card*/codec#*
   sudo cat /proc/asound/card*/codec#<N> > sn6140.txt   # 选 14f1 那颗
   head -20 sn6140.txt   # 确认 Vendor Id 0x14f11f87 / Subsystem 0x1ee72057 / Revision 0x1001
   ```
   辅助信息：`sudo cat /sys/class/sound/hwC*D*/init_pin_configs`、`aplay -l`、`amixer -c0`、`lspci -nnk`。
2. 用本包工具生成 AppleALC 数据：
   ```bash
   python tools/codec_dump_to_applealc.py sn6140.txt --layout 21
   ```
   输出 `ConfigData.bin`、`pin-verbs.txt`、`PinConfigs-entry.json`。
   verb 编码为 `(nid<<20)|(verb<<8)|payload` 大端 32 位，引脚默认字节按 LSB→MSB 依次写入 `0x71C/71D/71E/71F`（已用合成样本自测通过）。
3. 把 `ConfigData` 填入改版 AppleALC 的 `PinConfigs.kext`，新增 `CodecID=0x14F11F87` 条目；
   `layout*.xml` / `Platforms*.xml` 以 CX8050（`0x14F11F86`）layout 21 为蓝本，按 dump 里的 node 连接关系改 PathMap。
4. Tahoe 已移除 `AppleHDA.kext`，模拟音频还需 `SimpleHDA`（仓库已启用）配合恢复。

### 已合入的社区方案
`chenhggu6475/Senary-SN6140-AppleALC-Hackintosh` 的 **SN6140-Test-v1** 已替换掉官方 AppleALC：
- `CodecID = 0x14F11F87`，layout `15`（`alcid=15`）；release 包**只含 layout 15**（上游源码里的 16/17 未打进）
- 模板是 CX8070 / ThinkPad E590 layout 15（MacPeet）
- 已在另一台 SN6140 机（翼龙 15 Pro，subsys `1D05:1407`）的 **Tahoe 26.7.2 + SimpleHDA** 上验证 layout 15
- 风险：本机 subsys 是 `1EE72057`，引脚通路**未验证**；且本机**没有走 HDA 的内置麦**（内置麦走 AMD ACP PDM，见 G 节），layout 15 的 `0x1A→0x14` 内置麦路径在本机无对应硬件，**仅外接耳机麦（`0x19→0x13`）可能有效**（待实测）

若 layout 15 无声或麦克风异常：先加 `-shdavd`（SimpleHDA 通用后端）看能否出声
→ 最后用上面的 Linux live USB dump 流程做本机专属 layout（16/17 需自行用 source-overlay 编译）。

---

## D. USB：内建端口已确证，外部口需实测

### 实测依据（Windows `DEVPKEY_Device_LocationPaths`）

| 控制器 | PCI ID | ACPI 路径 | 端口数 |
|---|---|---|---|
| XHC0 | `1022:15B9` | `\_SB.PCI0.GP17.XHC0` | 7 |
| XHC1 | `1022:15BA` | `\_SB.PCI0.GP17.XHC1` | 2 |
| XHC2 | — | `\_SB.PCI0.GP19.XHC2` | 2 |
| XHC3 | `1022:15C0` | `\_SB.PCI0.GP19.XHC3` | 2 |
| XHC4 | `1022:15C1` | `\_SB.PCI0.GP19.XHC4` | 2 |

**内建设备（必须 `UsbConnector=255`，否则睡眠唤醒出问题）**：

| 端口 | 设备 | USB ID |
|---|---|---|
| XHC0 PRT3 | Internal camera（DSDT 中为 `PRT3.CAM1`） | `3277:0045` |
| XHC0 PRT4 | Goodix 指纹 | `27C6:5F10` |
| XHC0 PRT5 | **Qualcomm WCN685x 蓝牙** | `0489:E0E1` |

**已观察到外接设备的端口**：XHC0 PRT1/PRT2/PRT6（USB-A）、XHC3 PRT1/PRT2、XHC4 PRT1（USB-C）。
注意：`VID_339B` 的 HDB / RNDIS 接口是**外接手机**，不是内置摄像头，别误标为内建。

### 处置策略（重要）
`config.honor-bri.plist` 中：
- **保留** `USBToolBox.kext` + `UTBDefault.kext`（宽松映射，首次引导最安全）
- **禁用** `USBPorts-Wujie14.kext`（拓扑错误）
- 本包生成的 `USBPorts-HONOR-BRI.kext` 标记为**临时**，默认不启用

原因：错误的 codeless USB 映射会导致键鼠全失效、无法进系统。外部口的 `UsbConnector` 我只能按观察推断为 3（USB3 A），**必须在 macOS 上用 USBToolBox 逐口插拔确认**后再切换到精确映射。内建三个口的 255 是确证的，可以直接用。

---

## E. 触控板：I2C HID，参数已解码

### 实测依据（`_CRS` 资源模板逐字节解码）
```
设备      \_SB.I2CA.TPD0
_HID      BLTP7853      _CID  PNP0C50      _UID 5
I2C 总线   \_SB.I2CA  (AMDI0010, UID 0)   ← 与 Windows ACPI\AMDI0010\0 吻合
I2C 地址   0x2C
总线速率   400 kHz  (0x00061A80)
中断      GPIO 描述符 0x8C，资源源 \_SB.GPIO，引脚 8，flags 0x12
```
DSDT 里还有 `TPD1`（ELAN2611）与 `TPD2`（GXTP7863）两个备选料号，本机实际装的是 `TPD0`（Windows 枚举 `ACPI\BLTP7853\5` 确认，`_UID=5` 一致）。

### 方案
- kext：`VoodooI2C` + `VoodooI2CHID` + `VoodooGPIO` + `VoodooInput`（仓库已启用，保留）
- 因为 `_CID` 已是标准 `PNP0C50`，VoodooI2CHID 应能直接匹配，**无需改名补丁**
- **残留风险**：VoodooGPIO 对 AMD GPIO 控制器（`AMDI0030`）的中断支持有限。若触控板无响应或单击丢失，改走**轮询模式**（去掉 GPIO 中断依赖），这是 AMD 平台常见做法。此项必须实测，我无法在 Windows 侧预判。
- 验证：`ioreg -l | grep -i VoodooI2C`，实测多指手势与唤醒后可用性

---

## F. 电源与睡眠：降低预期

### 实测依据
- 本机 DSDT：`LPS0` 0 次、`LXEN` 0 次、`_S0I` 0 次
- GPE 处理函数已被 OEM 改名为 `XL08/XL0D/XL0E/XL0F`（raw AML 确认：`14 47 04 58 4C 30 38 00`），即**标准 `_Lxx` 通道失效**
- 电源事件走 EC `_Qxx`（48 个查询方法）
- 电池 `\_SB.BATT` 用 `_BIX`（无 `_BIF`），另有 `_BST`/`_BTP`/`_STA`
- AC `\_SB.ACAD`（ACPI0003）、盖 `\_SB.LID`（PNP0C0D）、电源键 `\_SB.PWRB`（PNP0C0C）齐备

### 处置
- `PhxS0ix.kext` **默认禁用**（本机 config 已改）：它依赖无界 14 的 `_SB.LPS0`/`_GPE.LXEN` 与特定 SMU/EC 时序，本机没有这套基础设施
- `PhxCPPC.kext` 可保留（Zen 4 CPPC EPP 通用），但需实测
- `SMCBatteryManager` + `ECEnabler` 保留：`_BIX` 受支持，EC 是标准 IO 0x62/0x66 EC
- **目标定为"常规睡眠唤醒稳定"**，不要追求 0.34W / 99.945% S0i3。那需要为本机重新设计 LPS0 与 GPE 通路，属于独立的深度开发课题
- ⚠️ **本机睡眠**：Windows `powercfg /a` 只报告「S0 低电量待机 + 休眠」，S1/S2/S3 明确报「系统固件不支持」；DSDT 里 `_S3` 只在 `CNSB==0 && DAS3==1` 时才定义。macOS 传统睡眠走 S3，固件不支持 → 已合入 **S4 休眠路线**（`SSDT-S3-FAKE.aml` + `PhxSleepPolicy.kext` + `HibernateMode=Auto` + `DiscardHibernateMap=True`，来自同芯片 `1002:1900` 参考机），**但参考机也未做过真实睡眠→唤醒实测**。验证前仍建议 `pmset disablesleep 1`
- 严禁屏蔽或修改 IOAPIC IRQ 8（本机 HPET `_CRS` 实测声明 IRQ0 + IRQ8，MMIO `0xFED00000`，IRQ8 归 HPET 而非 AppleRTC，与无界 14 同理）

---

## G. 无解项（明确接受缺失）

| 硬件 | 原因 |
|---|---|
| ~~Qualcomm WCN685x Wi-Fi/BT~~ | **已不再是缺项**：已合入 `tianang051-art/WCN6855-macOS` v0.0.11（Tahoe 原生），本机 `17cb:1103` 匹配，蓝牙 `0489:E0E1` 需实机验证（见 README 第 5.1 节） |
| Goodix 指纹 `27C6:5F10` | macOS 无第三方指纹驱动 |
| ~~摄像头 `3277:0045`~~ | **更正**：Windows 侧 `Class_0e/SubClass_03/Prot_00` 是标准 UVC，macOS 自带 UVC 驱动，**大概率免驱可用**（待实测）；`339B:4301` 是外接手机摄像头，不受影响 |
| ~~内置麦克风（阵列麦）~~ | **已合入**：走 AMD ACP（`1022:15E2` rev `0x63`）的 PDM 数字麦。`EFI/OC/Kexts/AMDMicrophone.kext`（Phoenix 版，7840HS 验证），在 `Kernel→Add` 中默认禁用，进系统后装 `/Library/Extensions`（`docs/INSTALL.md` §9.6） |
| Nahimic / A-Volute / Fortemedia APO | Windows 专属音效组件 |
| Honor WMI（`PNP0C14\HWMI`）、NFC（`NTAG0001`）、`PS8830xx` | 厂商私有，无驱动 |
| AMD IPU / NPU（`1022:1502`） | macOS 无支持 |

这些不影响系统可用性，规划时直接按"不可用"处理。

---

## H. 复现与审计

```bash
python tools/dump_hardware.py        # 重新导出 ACPI/EDID/音频事实
python tools/aml_parse.py            # 重新解析 30 张表
python tools/build_port_package.py   # 重新生成 config/显示/USB 产物
```

交叉验证链（三方吻合，可信度较高）：
1. AML 命名空间解析得到的 ACPI 路径
2. Windows `Win32_PnPEntity` 的 `ACPI\...` 硬件 ID 与 `_UID`
3. Windows `DEVPKEY_Device_LocationPaths` 的 `ACPI(_SB_)#ACPI(PCI0)#...` 路径

例如触控板：解析得 `I2CA.TPD0 _HID=BLTP7853 _UID=5` ↔ Windows `ACPI\BLTP7853\5` ↔ 位置路径挂 `AMDI0010` UID0，三者一致。

**仍未验证的部分**：所有产物都没有在 macOS 上实机跑过。AML 解析器对模块级可执行代码存在跳过（DSDT 报告 958 处 anomaly），命名空间与字段提取经上述三方交叉验证，但方法体语义未做完整反编译。涉及方法内部逻辑的判断（如 S0i3 可行性）基于对象存在性与 OEM 命名模式，属于合理推断而非确证。
---

## 附录 I. ACPI 补丁字节匹配实测（7 条删除、1 条恢复）

逐表全量扫描（不再只扫描 DSDT）：

| 补丁 | TableSignature | 本机匹配 | 判定 |
|---|---|---|---|
| `ALIB→XLIB (SSDT1)` | `SSDT` | `SSDT_HONOR_EDK2_____00000002.aml` × 1 | **恢复并启用**（见 A4，nullarc B-01）|
| `PIC _CRS→XCRS` | `DSDT` | DSDT × 1 | 删除：命中但依赖 `SBRG.PIC`，本机无 SBRG |
| `TMR _CRS→XCRS` | `DSDT` | 0 | 删除：失效 |
| `RTC0 _CRS→XCRS` | `DSDT` | DSDT × 2 | 删除：命中但依赖 `SBRG.RTC0` |
| `HPET _STA→XSTA` | `DSDT` | 0 | 删除：失效 |
| `HPET _CRS→XCRS` | `DSDT` | 0 | 删除：失效（本机 `_CRS` 内含 `PLA-ASL` 注释串，字节布局不同）|
| `PS2K _CRS→XCRS` | `DSDT` | 0 | 删除：失效（本机是 `KBC0`）|
| `ADP1 _PSR→XPSR` | `DSDT` | 0 | 删除：失效（本机是 `ACAD`）|

除 `ALIB→XLIB` 外，其余即使个别字节命中，其配套 SSDT 指向不存在的 `SBRG` 子树，只会把 PIC/RTC 的 `_CRS` 改名却无人补回资源，反而破坏中断。

> 勘误：旧版本表 `ALIB→XLIB` 记为"0 次 / 失效"，原因是当时只扫了 DSDT，而该补丁的 `TableSignature` 是 `SSDT`。

---

## 附录 J. 无线 / 声卡 / 麦克风 / 睡眠：社区方案对照详表

### J1. Wi‑Fi + 蓝牙（Qualcomm WCN6855，`tianang051-art/WCN6855-macOS` v0.0.11）

| 项 | 值 |
|---|---|
| kext 顺序 | `BlueToolFixup` → `IntelBTPatcher` → `BluetoothWCN6855` → `AirportWCN6855`（`MinKernel=25.0.0`）|
| Wi‑Fi PCI 匹配 | `0x110317cb`（本机 `17cb:1103` 完全一致）|
| 本机 Wi‑Fi ACPI 路径 | `\_SB.PCI0.GPP6.WLAN` → `PciRoot(0x0)/Pci(0x2,0x2)/Pci(0x0,0x0)` |
| 蓝牙 USB ID | `0489:E0E1`（已新增 personality；原版只列到 `0489:E0E2`）|
| 本机蓝牙位置 | XHC0 PRT5（`UsbConnector=255` 内建，已映射）|
| DeviceProperties | `model` / `device_type` / `pci-aspm-default=<00000000>` / `built-in=<01>` |
| 首启 boot-args | `itlwm_cc=CN itlwm_he=1 -itlwmwpa3 -btlfxboardid -btlfxlemask` |

- **AirDrop / Continuity 未默认开启**：`-qcaadv`、`-qwzawdlnative`、`-itlawdl*`、`qwzawdlsamechan=2`、`-itlawdlhideinfra` 需先确认纯 Wi‑Fi 与蓝牙可用后再加；**macOS 更新前要先去 `-qcaadv` 启动一次**。
- 该驱动只在 ASUS TUF A14（8845H、`17cb:1103`、Tahoe 26.7.5）验证过；本机蓝牙 `0489:E0E1` 是未测试 ID（Linux `btusb` 归类 `BTUSB_QCA_WCN6855`，kext 自检 ROM 版本）。

### J2. 声卡（Senary SN6140 `14F1:1F87`，`chenhggu6475/Senary-SN6140-AppleALC-Hackintosh` `SN6140-Test-v1`）

| 项 | 值 |
|---|---|
| CodecID | `0x14F11F87`（`351346567`）|
| Layout | `15`（`alcid=15`，DeviceProperties 同步写入小端 data）；release 只含 layout 15 |
| 基础模板 | CX8070 / ThinkPad E590 layout 15（MacPeet）|
| 配合驱动 | `SimpleHDA.kext`（Tahoe 恢复 AppleHDA，已启用）|

- 官方 AppleALC `HDAConfigDefault` 无 `14F1:1F87` 条目，注入 layout-id 不会出声。
- 仅在机械革命翼龙 15 Pro（subsys `1D05:1407`）Tahoe 26.7.2 上验证；本机 subsys `1EE72057` **引脚通路未验证**。
- 无声时：先加 `-shdavd`（SimpleHDA 通用后端）→ 再考虑 Linux live USB 抓 dump 精调（上游源码 layout 16/17 未打进 release）。
- **内置麦克风不经 HDA**：录音端点走 AMD ACP PDM（`1022:15E2`），layout 15 的 `0x1A→0x14` 在本机无对应硬件；仅外接耳机麦（`0x19→0x13`）可能有效（待实测）。
- 引脚默认表由 Windows 驱动运行时下发、不落盘，本机无法从 Windows 读出；layout 15 沿用社区模板。

### J3. 内置麦克风（AMD ACP 6.3 PDM）候选对比

| 项目 | 匹配 | 测试机 / ACP rev | 注入方式 | 对本机的适配度 |
|---|---|---|---|---|
| **`bbbbrt/mechrevo-wujie14pro-7840hs-780m-hackintosh-efi`** 自带 `AMDMicrophone.kext` | `0x15e21022` | **7840HS（Phoenix，ACP 6.3）实机验证可用** | OpenCore `Kernel→Add`（上游需 `VoodooHDA_BL`；本包改依赖 `IOAudioFamily`） | ⭐⭐⭐ **同代 Phoenix**，二进制含 `ACP 6.3 Phoenix` 分支 |
| `bluuesmokes/AMDACP6xMic` | `0x15e21022` | HP 7520U，ACP rev `0x6f` | OpenCore 直注（内嵌 IOAudioFamily 740.1，无需 SIP/VoodooHDA/AppleALC）| ⭐⭐ 机制最干净，但只接受 `0x60/0x62/0x6f`，**不含 `0x63`** |
| `vodangtue/Hackintosh-MSI-Bravo15-Radeon660M` 的 `ACPMic` | `0x15e21022` | MSI Bravo 15，ACP rev `0x60` | AuxKC（`/Library/Extensions`），需 `-acpmic` | ⭐ 只支持 `0x60/0x6F` |
| 上游 `qhuyduong/AMDMicrophone` | `0x15e21022` | Renoir rev `0x01` | `/Library/Extensions` + `csr-active-config=01000000` | ⭐ 只支持 Renoir |

已合入修正：`Info.plist` 依赖 `org.voodoo.driver.VoodooHDA` 改为 `com.apple.iokit.IOAudioFamily`（反汇编确认零 VoodooHDA 符号）；`Kernel→Add` 中 `Enabled=false`（Tahoe 上 IOAudioFamily 加载晚，需进系统装 `/Library/Extensions`，本机 `csr-active-config=0x87f` 已含 `CSR_ALLOW_UNTRUSTED_KEXTS`）。
存档于 `community/mic/AMDMicrophone-Phoenix/`。备选 `AMDACP6xMic` 需自行把 `0x63` 加白。

### J4. 睡眠路线对比

| 路线 | 方案 | 状态 |
|---|---|---|
| **S4 休眠**（已合入，`hibernatemode 25`）| `SSDT-S3-FAKE.aml`（Darwin 伪造 `_S3`）+ `PhxSleepPolicy.kext`（拦截睡眠策略，只答 `kTypeHibernate`）+ `HibernateMode=Auto` + `DiscardHibernateMap=True` | 参考机 `yuyufeimike-commits/MECHREVO-Xingyao14-255-780M...`（同 `1002:1900` Phoenix）已部署、静态验证 PASS=17，**未做真实睡眠→唤醒** |
| 浅层 Deep Idle（未采用）| 玄派 `sleep-wake/`：`PhxS0ix.kext`（IRQ7 极性补丁）+ `xuanpai_waked` 用户态守护 + 合盖/电源键双路唤醒 | 玄派 7840H 插电态实测通过（睡 93.9s → 0.58s 亮屏），但 `PhxS0ix` 硬锁 `26.7.5 / XNU 25.6.0`，**不可照搬** |

回滚：`HibernateMode` 改回 `None`、`DiscardHibernateMap` 改回 `False`，删掉 `SSDT-S3-FAKE.aml` 与 `PhxSleepPolicy.kext` 两条。
`SSDT-S3-FAKE` 在 Darwin 下无条件定义 `_S3`，本机 DSDT `_S3` 是条件定义；若出现 ACPI 重名导致无法进系统，先禁用该 SSDT。

> ⚠️ 来自 nullarc B-08 的警告（Firebat U6C，同代 Phoenix 固件）：**"用 DSDT 强制打开 S3 后，唤醒会直接死机"**——固件没有 S3 所需的基础设施，且 `PhxBringup`/`PhxAMDFB` 必须在 `setPowerState` 里重新初始化 GPU（BAR0、MES/KIQ 环、eDP 时序、背光）。本机 `PhxBringup` 二进制已含 `PhxBringup::setPowerState` 与 `registerPowerDriver` 符号，但仍**不能在未实测的情况下承诺唤醒成功**。
> 此外：GPU 驱动在 S4 唤醒后能否恢复，是 S4 能否成立的前提；如果唤醒黑屏/重启，先按上面的回滚删掉 `SSDT-S3-FAKE.aml`，不要继续叠加变量。

---

## 附录 K. 交付物清单

```
├── README.md / PORT-PLAN.md / BOOT-GUIDE.md   ← 结论 / 逐项方案 / 分阶段排错
├── BUGS.md                                    ← 缺陷台账（B-xx 编号 + S1–S4 分级）
├── docs/INSTALL.md             ← ★ 完整安装文档：镜像下载教程 + DiskGenius 无 U 盘双系统
├── PRIVACY.md / NOTICE.md / DISCLAIMER.md     ← 脱敏说明 / 上游归属与许可 / 法律声明
├── LICENSE / LICENSES/                        ← 原创部分 MIT；第三方许可全文
├── EFI/                        ← 直接复制到 ESP 即可引导
│   ├── BOOT/BOOTx64.efi
│   └── OC/
│       ├── OpenCore.efi        (1.0.8)
│       ├── config.plist        ← 本机版，已生成三码，ocvalidate 通过
│       ├── ACPI/               ← 6 张已编译 AML（5 启用 + ALS0 可选）
│       ├── Drivers/            ← OpenRuntime / OpenHfsPlus / ResetNvramEntry / OpenCanopy
│       ├── Kexts/              ← 27 个 bundle，28 条启用项全部存在
│       └── Tools/OpenShell.efi
├── EFI/ACPI/*.dsl              ← SSDT 源码
├── EFI/config-changelog.json / finalise-log.json / mmio-candidates.json
├── post-install/               ← 进系统后装的加速栈（约 27 MiB，上游 commit 已固定）
│   ├── firmware/ runtime/ ext-display/ native-metal/ phxva/ nvmtl/ wujiebar/ upstream-scripts/
│   └── manifest.json
├── display/ usb/ acpi/ audio/ facts.json   ← 本机实测产物与原始证据
├── community/                  ← 社区方案原始存档（mic/ sleep/）
└── tools/                      ← 采集/解析/构建/合入脚本 + upstream-utils/
```
