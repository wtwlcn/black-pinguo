# 隐私处理说明

本仓库已**开源**。脱敏遵循一条原则：
**安装/引导功能上必需的配置保留；可定位到某一台具体设备或个人的信息一律剔除。**

- `EFI/OC/config.plist` 的 SMBIOS 三码**已清空为占位值**（`REDACTED-*` / 全零 UUID / 全零 ROM）。
  使用者必须自行用 GenSMBIOS 生成自己的三码（见 `BOOT-GUIDE.md` 第 6 节）。
- 本机**磁盘个数、容量、分区表、盘符、NVMe 控制器路径**全部移除，文档改用通用「目标盘」表述。
- 本机**内存容量、主机名、Windows 用户路径**不再出现。
- USB 外设原始清单（真实网卡 MAC、设备序列号）与品牌型号描述已剔除；端口映射只保留「外接/内建」类别。

## 已排除的文件

| 文件 | 排除原因 |
|---|---|
| `usb/devices_all.json` | 含 USB 网卡真实 MAC 地址，以及 U 盘 / 移动硬盘 / 相机 / 手机的设备序列号 |
| `usb/topology.json` | 同上，含外设序列号 |
| `tools/privacy_audit.py`（原始版） | 原始版本硬编码了本机主板序列号等标识符；仓库内改为从 gitignored 文件读取的通用版 |
| `acpi_parsed/` | 体积大且可由脚本重新生成 |
| `reference/` | 第三方上游仓库副本，避免二次分发与许可问题 |
| `audio/AppleALC_PinConfigs_Info.plist` | 上游 AppleALC 文件，请自行从官方仓库获取 |

## 已做的脱敏（开源前一次性清理）

- **SMBIOS 三码**：`SystemSerialNumber` / `MLB` / `SystemUUID` / `ROM` 全部置为占位值
  （`REDACTED-*`、全零 UUID、全零 ROM）；使用者用 GenSMBIOS 自行生成
- **磁盘布局**：`docs/INSTALL.md` §2 与 `BOOT-GUIDE.md` §1 不再列出本机的磁盘个数、总容量、
  各分区容量与盘符，改为「查看自己的磁盘管理 → 用目标盘 / X: 代指」的通用步骤
- **DeviceProperties**：移除两块 NVMe 的 `built-in` 标记（会暴露本机有 2 块 NVMe）；
  只保留 Wi-Fi（WCN6855）与声卡（布局 15）两项
- **脚本**：`tools/finalise_config.py` 的 NVMe 路径清单置空、去掉了具体硬盘型号与盘序号注释；
  `tools/build_port_package.py` 的外接端口观察记录改为通用类别（不再写品牌型号）
- **元数据 JSON**：`EFI/finalise-log.json` 的 NVMe 路径改为 `NVMe #1/#2`；
  `EFI/components-manifest.json` 中一条含本机绝对路径的错误记录改为正常条目
- **文档**：移除内存容量、USB 网卡具体型号等本机细节
- USB 端口映射中的外设品牌型号描述改为通用类别
- 移除 JSON 中的 Windows 注册表实例路径、`ContainerID`、`Security` 描述符、`ParentIdPrefix` 等字段
- 内屏 EDID 文件重命名为 `panel_edid.bin`，去掉 Windows 设备实例 ID

## 保留的信息及理由

- 机型 `HONOR BRI-XX`、CPU/GPU/codec 的 PCI ID、ACPI 路径：属于**硬件规格**，是这套移植方案
  的必要依据，同型号机器都适用，不代表任何一台具体设备
- `acpi/*.aml` 原始固件表：同型号机器的通用固件；已逐字节扫描，不含主板序列号、机器名、用户名或 MAC
- 扫描命中的 GUID（`4D1EDE05-…`、`7C436110-…`、`{4d36e96c-…}`）是 Apple/OpenCore 与 Windows 的公开标准常量
- 扫描若命中 `123456789ABCDEF`，那是 Apple MLB 校验字母表
  `0123456789ABCDEFGHJKLMNPQRSTUVWXYZ` 的子串（存在于 OpenCore 二进制与 macserial 文档中），**不是设备序列号**
- 上游 kext / EFI 二进制与 `post-install/` 产物按**字节原样**复制，未做任何文本改写，
  避免脱敏逻辑破坏可用组件；其内容为第三方公开发行物，不含本机信息

## 自行复核

```bash
python tools/privacy_audit.py     # 需先建 tools/local-identifiers.json
```
