# 缺陷台账（HONOR BRI-XX）

参考 `luuumi-dev/nullarc` 的做法，把本机的已知问题、风险与待验证项按编号管理。
实机测试时新发现的问题直接追加到本表，修完更新状态。

**严重度**

- **S1 — 致命**：无法引导、系统卡死/重启、数据风险。
- **S2 — 严重**：重要外设或功能不可用，或频繁干扰使用。
- **S3 — 中**：可感知，但有绕过办法或极少出现。
- **S4 — 小**：外观/体验问题。

**状态**：`待实测` · `进行中` · `待验证`（修复已合入，等实机确认）· `已绕过` · `已修复` · `无解`（硬件/固件限制）

当前所有项都在 `待实测` 或 `待验证`——本项目尚未在 macOS 上实机跑过。

## 已合入待验证

| 编号 | 严重度 | 区域 | 现象 | 状态 | 说明 |
|---|---|---|---|---|---|
| B-01 | S1 | GPU / 内屏 | 内屏 2560×1600@120Hz 能否正常点亮、刷新率是否到 120 | `待验证` | `PhxBringup`/`PhxAccel` `IOPCIMatch` 含 `0x1900`；同芯片异面板可能只到 60Hz（nullarc issue #55）。按 `BUGS` 实机确认 |
| B-02 | S1 | 引导 | 首次进安装器 / 首次进系统是否成功 | `待实测` | 按 `BOOT-GUIDE.md` P1→P7 逐阶段测，不要一次全开 |
| B-03 | S2 | 睡眠 | S4 休眠（`hibernatemode 25`）能否睡眠→唤醒 | `待验证` | `SSDT-S3-FAKE` + `PhxSleepPolicy` + `HibernateMode=Auto` + `DiscardHibernateMap=True` 已合入。nullarc B-08 警告：Firebat 上强制开 S3 唤醒会死机；首次测试插电、备救砖 U 盘，先做回滚准备 |
| B-04 | S2 | 声卡 | SN6140 扬声器/耳机能否出声 | `待验证` | 定制 AppleALC（layout 15）+ SimpleHDA；本机 subsys `1EE72057` 与验证机 `1D05:1407` 不同，引脚通路未验证。无声先试 `-shdavd` |
| B-05 | S2 | 内置麦克风 | AMD ACP PDM 麦克风能否录音 | `待验证` | `AMDMicrophone.kext` 在 EFI 内默认禁用；进系统后装 `/Library/Extensions`（`docs/INSTALL.md` §9.6 A） |
| B-06 | S2 | 无线 | WCN6855 Wi-Fi + 蓝牙能否工作 | `待验证` | 蓝牙 `0489:E0E1` 是未测试 ID（按 Linux `btusb` 推断）；Driver 只在 ASUS TUF A14 验证过 |
| B-07 | S2 | 输入 | 键盘 / 触控板能否用 | `待验证` | `SSDT-KBD-CID` 补 `PNP0303`；触控板 `BLTP7853` I2C 0x2C，VoodooGPIO 对 AMD GPIO 中断支持有限，无响应时改轮询 |
| B-08 | S2 | USB | 外部 USB 口映射是否准确 | `待实测` | 当前用宽松映射 `USBToolBox + UTBDefault`；进系统后逐口插拔生成精确映射 |
| B-09 | S3 | 摄像头 | 内置 UVC 摄像头能否免驱 | `待实测` | `3277:0045` 标准 UVC，PRT3 已按内建映射 |
| B-10 | S3 | 亮度 | 亮度滑块 / Fn 键是否与面板同步 | `待实测` | 本机有 `_BCL/_BCM` 但无 `_BQC`；不同步先试 `SSDT-ALS0` |
| B-11 | S3 | 显示 | 外接 HDMI / USB-C DP 输出 | `待实测` | 需按本机 VFCT 提取 `vbios.bin`；`phxfb2/phxfb3` 是外接显示头使能参数 |
| B-12 | S3 | USB-C 热插拔 | 插入 USB-C 设备是否卡顿 20–30 秒 | `待验证` | `SSDT-ALIB.aml` + `ALIB→XLIB` 补丁已合入（nullarc B-01）；本机 OEM SSDT 的 ALIB 方法体与 Firebat 逐字节相同，预期受影响 |
| B-13 | S3 | GPU 挂起 | 长时间使用后 WindowServer 是否崩溃/黑屏 | `待实测` | `phxboot.sh` 自带回退（90s 内崩 3 次 / 1 小时内 3 次挂起回固件帧缓冲）；后台 `mediaanalysisd/photoanalysisd/Spotlight` 已排除在 Metal 之外 |
| B-14 | S4 | 电源 | 是否实现 0.34W S0i3 深度睡眠 | `无解` | 本机 DSDT 无 `_SB.LPS0`/`_GPE.LXEN`，接受缺失 |
| B-15 | S4 | 指纹 | Goodix `27C6:5F10` 指纹 | `无解` | 全网只有 Linux `libfprint`，无 macOS kext |
| B-16 | S4 | 其它 | Nahimic / Honor WMI / NFC / NPU | `无解` | 厂商私有，无驱动 |

## 已知限制 / 红线

| 编号 | 严重度 | 区域 | 说明 |
|---|---|---|---|
| L-01 | S1 | 系统完整性 | 严禁修改 macOS 密封系统卷（SSV）；`amfi=0x80` 下不要碰 FileVault |
| L-02 | S2 | 安全 / DRM | `amfi=0x80` 会让 FairPlay 视频（Apple TV+、Safari 里的 Netflix）失效，部分校验代码签名的 App 可能拒绝运行 |
| L-03 | S2 | 升级 | macOS OTA 前移除所有 `-btleadv*`；`revpatch=sbvmm`、`revcpu=0` 保持不变，禁止 `revpatch=cpuname`；`SSDT-CPUR.aml` 保持禁用 |
| L-04 | S3 | 引导 | 开机 90 秒保护期内不要重启（等 `/var/db/phxboot.pending` 消失）；首次用 `--windowserver` 前先开系统自动登录，否则登录窗口可能黑屏 |
| L-05 | S3 | 版本口径 | 上游 README 存在 v71/Build85 vs v69/Build84 不一致，以 HEAD 实际脚本与产物为准 |

## 待办（非缺陷）

- [ ] 添加 `EFI/OC/Resources/`，否则 OpenCanopy 图形菜单无主题资源（当前回退文字菜单）
- [ ] 评估是否加入 `apfs_aligned.efi`（关闭 `EnableJumpstart` 时使用）
- [ ] 在 `post-install/` 中补充本机 VFCT 提取 `vbios.bin` 的步骤
- [ ] 上游安装脚本假设无界 14 的目录布局，本机路径需适配

## 参考

- nullarc 的缺陷台账（B-01…B-65，S1–S4 分级）：<https://github.com/luuumi-dev/nullarc/blob/main/BUGS.md>
- 本机逐项适配依据：`PORT-PLAN.md`
- 分阶段测试：`BOOT-GUIDE.md`
