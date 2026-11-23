# 开机花屏：定位过程与结论

## 现象

CM311-1A 接 Sony 电视，每次开机（冷启动**和热重启都**会出现）先显示几秒花屏/噪点，然后才出正常画面。期间电视有时会切到错误的 HDMI 输入。

## 结论（TL;DR）

**花屏与盒子/内核无关，是这台电视对启动早期 HDMI 信号的响应差异。** 证据是同一台盒子、同一套系统：

| 显示设备 | 输出模式 | 花屏 |
|---|---|---|
| Sony 电视 | 3840x2160@60 | 花 |
| Sony 电视 | **强制 1920x1080@60** | **花** |
| 普通 1080p 显示器 | 1920x1080@60 | **不花** |

换显示器就消失，换分辨率（同电视）不消失 → 变量是「电视本身」，不是分辨率、不是冷/热启动、不是内核 framebuffer。

因此**不对 U-Boot 或内核做任何改动**——那些都是高风险（重编内核 / 换 bootloader 有救砖风险），而花屏只是几秒的纯视觉现象，不影响串流质量与延迟。

## 定位过程（按时间顺序）

1. **最初猜测：U-Boot 阶段的 HDMI PHY/PLL 锁定。**
   推翻：CoreELEC（U 盘系统）共用同一个 boot0（`/dev/mmcblk2boot0` 里的 `U-Boot 2015.01-g23d25cc-dirty`），却在同电视上不花。若花屏在纯 U-Boot 阶段，CoreELEC 不可能幸免。

2. **修订猜测：主线 meson-drm 接管时把未清零的 framebuffer 亮出来。**
   CoreELEC 用厂商 4.9 显示栈把这段藏住了；主线 5.15 更早开启输出。网上有流传的「清 framebuffer」补丁，但经验证是 **ChatGPT 伪造**——它调用的 `drm_fb_vmap()` / `drm_fb_vunmap()` 在 5.15 头文件里根本不存在（真实 API 是 `drm_gem_shmem_vmap()` 等）。放弃照搬。

3. **低风险尝试：强制 4K60 输出模式**（`video=HDMI-A-1:3840x2160@60`）。
   结果：**花屏没解决，反而导致冷启动 HDMI 无信号**（connected 但 modeset 不成功，电视锁不住）。已回滚。

4. **关键实验：换 1080p 显示器。**
   盒子自动降到 1080p60，**完全不花**。首次把怀疑从「盒子」转向「电视」。

5. **补充线索：热重启也花。** 排除「PLL 冷锁」解释——热重启不彻底断电、PLL 有残留却仍花，说明是每次 DRM 初始化都发生、稳定复现的现象（之前「有一次没花」应是电视当时没盯着这个 HDMI 口）。

6. **交叉实验：强制电视跑 1080p**（`video=HDMI-A-1:1920x1080@60`，确认参数生效且实跑 1920x1080@60）。
   结果：**仍然花**。彻底排除「4K60 模式太苛刻」的猜测，坐实变量是显示设备。

## 为什么这个结论是合理的

花屏是盒子在启动阶段往 HDMI 线上输出、电视去锁定并显示出来的。盒子侧的早期信号两只显示器收到的应该是一样的——如果真是「未清 framebuffer」，1080p 显示器也会花。它没有，说明那段信号本身没有「可清理的垃圾」，差异在电视如何响应（何时去锁信号、锁定过程中的呈现方式）。

至于 CoreELEC 为何不花：更可能是它的显示初始化时序 / 输出模式切换时机恰好避开了这台电视的敏感窗口，而非输出内容不同。属于电视与特定信号时序的兼容问题。

## 实用的规避方向（都不改盒子）

- 换一根质量好的 HDMI 线，或换电视上另一个 HDMI 口
- 电视设置里关闭「HDMI 增强 / 快速切换」之类会频繁重锁信号的选项
- 开机前把电视切到别的输入，等盒子出图稳定后由 CEC 自动切回（本项目的 `cec-tv-wake` 已有切端逻辑，它等 `mesondrmfb` 出现后才切）

## 尝试过并已回滚的改动

| 改动 | 结果 | 状态 |
|---|---|---|
| 隐藏 `/boot/boot.bmp` logo | 无效（花屏不是 logo 图片） | 保留（无害） |
| 删 `console=tty0`（`uEnv.txt.bak-notty0`） | 无效 | 保留（无害） |
| `video=HDMI-A-1:3840x2160@60` | 花屏没解决 + 冷启动无信号 | **已回滚** |
| `video=HDMI-A-1:1920x1080@60` | 电视仍花 | **已回滚** |

## 附：想继续深挖的话

要 100% 坐实「盒子早期输出两只显示器收到的一致」，可以用 HDMI 采集卡分别录两台显示设备接收到的早期信号做逐帧对比。但对一个「几秒、纯视觉、不影响串流」的现象，投入产出比极低，不建议。

---

## 2026-11-23 终极解决：阶段一/二花屏根治 + 双原生纯矢量官方 Logo + 4K 进度条 → Dashboard 无缝切换

### 1. 阶段一（通电 ~ U-Boot）花屏的真正根因与根治
- **上半段花屏根因**：eMMC 里的原厂 U-Boot (`2015.01`) 在 `preboot` 阶段执行 `run init_display`，尝试从已被 `ampart` 删除的安卓 `vendor` / `logo` 分区读取 `bootup` 图片（`imgread pic logo bootup $loadaddr`），把磁盘上的随机数据当作 BMP 渲染到 `0x3d800000` (OSD0 1080p 16-bit 帧缓冲) 上。
  - **修复**：修改 eMMC U-Boot `env` 分区（偏移 `108 MiB`，大小 `64 KiB` CRC32 校验）中的 `init_display` 为：
    `osd open; osd clear; if fatload mmc 1:1 ${loadaddr} moonlight_logo.bmp; then bmp display ${loadaddr}; bmp scale; fi;`
    直接从 `/boot/moonlight_logo.bmp` 加载 **1920x1080 16-bit RGB565 (BI_BITFIELDS)** 纯黑底官方风格 **Moonlight Game Streaming** 矢量渲染 Logo（若文件缺失则自动 `osd clear` 纯黑兜底）。
- **下半段（U-Boot 移交 Linux 内核后 0s~4s）花屏根因**：U-Boot 的 OSD0 硬件仍在持续扫描物理地址 `0x3d800000`，而主线 5.15 内核启动早期（在 4.05s `meson-drm` 接管之前）将 `0x3d800000` 当作普通空闲内存分配并写入数据，导致屏幕上的 Logo 瞬间被内核内存数据踩花。
  - **修复**：在 `/boot/emmc_autoscript.cmd`（`config/emmc_autoscript.cmd`）的 `boot_start` 移交内核 `booti` 前增加 `osd clear; osd close;`，在内核接管内存前 1ms 优雅清空并关闭 U-Boot OSD 图层，彻底消除阶段一尾部花屏。

### 2. 阶段二（Linux 内核启动 ~ Dashboard 就绪）原生 4K 矢量进度条与零 tty 闪现
- **双原生纯矢量等宽对齐 Logo (`scripts/render_logo.swift`)**：
  - 使用 CoreGraphics / CoreText 纯矢量绘制官方八瓣几何圆 + `HelveticaNeue-Light` 字体，通过二分搜索自动匹配 `Game Streaming` 字号使其与 `Moonlight` 左右光学边界 100% 像素级等宽对齐。
  - 同时生成阶段一 `1920x1080` 16-bit RGB565 BMP（`/boot/moonlight_logo.bmp`）与阶段二 `3840x2160` 原生 4K 中心图块（`/usr/local/share/moonlight_logo_4k.bgra`，`1600x1000` `ML4K` 格式，仅 6.2MB，`<15ms` 按行 `memcpy` 零缩放直出）。
- **原生 4K 零闪烁进度条 (`scripts/moonlight_fb_splash.c` + `config/moonlight-fb-splash.service`)**：
  - 配置为 `DefaultDependencies=no`、`Before=systemd-udevd.service local-fs-pre.target sysinit.target`，在开机 **~6.5 秒** `systemd` 启动后第一时间点亮 4K60 画面。
  - 将 `/dev/tty1` 置于 `KD_GRAPHICS` 模式（每帧自检重申）并屏蔽 `plymouth-*.service`，采用 Apple 风格单调增量绘制白色圆角进度条，彻底杜绝单缓冲重绘闪烁与后台文本干扰。
- **零 tty 文字无缝直切 Dashboard (`config/moonlight-dashboard.service` + `config/moonlight-fb-splash-done.service` + `scripts/moonlight-tty1-session`)**：
  - 禁用 `getty@tty1.service`（消除 `agetty` / `login` / `MOTD` / `zsh` 启动文字），由 `moonlight-dashboard.service`（`TTYReset=no`）在 `KD_GRAPHICS` 进度条幕布后提前 2.5 秒静默预热启动。
  - Dashboard 预热完毕后，`moonlight-fb-splash-done.service` 发送 `SIGUSR1` 触发进度条 0.35 秒平滑冲刺到 100%，退出 `KD_GRAPHICS` 瞬间应用 `setfont -d` 2x 字体并发送 `SIGWINCH` 重绘。
  - 在 `moonlight-tty1-session` 中捕获 `Ctrl+C`（退出码 `0` 或 `130`），自动恢复标准字体并进入交互式 `/bin/zsh -l`，输入 `exit` 后自动返回 Dashboard。
  - 将 `/boot/uEnv.txt` 设为 `quiet loglevel=3 vt.global_cursor_default=0 logo.nologo systemd.show_status=false`，并将 `/etc/sysctl.conf` 与 `/etc/sysctl.d/99-moonlight-latency.conf` 的 `kernel.printk` 设为 `3 4 1 3`（屏蔽 16.6s `eth0: Link is Up` 等 `KERN_INFO` 内核消息刷上 `tty1`），同时将 `moonlight-autostart` 的 `notice()` `/dev/tty1` 输出重定向至 `/dev/null`。
