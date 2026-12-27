# SM 远程 (`sm_remote`)

**SM 远程**（`sm_remote`）是一款无需注册账号、无需自建服务器的跨平台局域网远程桌面软件。

> **为什么叫 `sm_remote`？**
> 本项目基于 **Sunshine** 与 **Moonlight** 两大开源项目进行二次开发与深度整合——**S** 代表 **Sunshine**（负责桌面端被控捕获与推流），**M** 代表 **Moonlight**（负责移动端与桌面端控制与解码）。`sm_remote` 通过同一套统一界面把两者封装在一起，开箱即用。

---

## 核心特性

- **零服务端依赖**：纯局域网直连，基于主机自签名证书固定（Pin）与四位配对码完成授权，无需登录账号。
- **一体化控制与被控**：
  - **桌面端（Linux / Windows / macOS）**：同时内置 Moonlight 与 Sunshine，既可控制其他设备，也可一键开启「本机被控」接收控制，支持**开机自启**与**打开应用时自动开启被控**。
  - **Android 端**：内置 Moonlight 核心，专为触屏优化的远程桌面控制端（仅作控制端，不做被控端）。
- **串流设置** 在主界面右上角点击齿轮，选择「默认串流设置」。单独调整一台电脑时，打开设备详情，点击「设备串流设置」。手机上可点击「观看模式」旁的调节图标。
- **外观** 在齿轮菜单中选择「跟随系统」「浅色模式」或「暗色模式」。默认跟随系统，重启后保留选择。
- **检查更新** 点击右上角的问号打开「使用帮助」，再点「检查更新」才会查询 [GitHub 最新正式版](https://github.com/lhx-666-cool/sm_remote/releases/latest)。发现新版后点「下载并安装」，应用会自动匹配安装包、下载并校验。启动和回到前台时不会检查更新。
- **设备管理与自动化**：
  - 支持 mDNS 与局域网子网自动扫描发现 Sunshine 主机，自动识别系统类型并记录 MAC 地址与最近连接时间。
  - 支持网络唤醒（Wake-on-LAN）、按设备保存独立串流参数覆盖、自定义快速启动应用列表，以及「仅观看模式」。
- **会话隐私与剪贴板**：被控端可分别允许隐私屏和双向文本同步。两项均默认关闭，控制端按当前会话开启，不会自动分享连接前的剪贴板。
- **移动端深度优化的串流体验**：
  - **多模式半透明/高透软键盘**：完整 PC 键盘（支持 `Fn` 切换 `F1–F12`、`Ctrl/Alt/Shift/Win` 单击黏滞与双击锁定）、独立「中文输入」系统输入法桥接（支持发送剪贴板文本）以及「功能/组合」面板。
  - **触控与操控**：支持直接触控与触控板模式（单指移动、轻点左键、双击按住/长按拖拽、双指轻点右键、三指开关键盘），可拖拽悬浮鼠标左右键与滚轮条、屏幕虚拟 Xbox 手柄。触控时显示加大的本地指针，停止操作后自动隐藏，视频中的主机光标不变。
  - **本地缩放**：双指捏合可围绕手指中点缩放画面（1–6 倍），不会改变远端应用缩放比例。放大后双指平移，用滚轮条滚动；缩回原大小或点「操作 → 还原画面」恢复双指滚动。仅观看模式也可缩放。
  - **会话工具栏**：即时调节画面铺满/比例、本地静音、仅观看切换、显示器热键切换（`F1–F13`）、画中画（PiP）、高清截图保存到 `Pictures/SM Remote`，以及实时串流诊断悬浮窗。

---

## 快速上手

1. **开启被控端**。在被控电脑上打开 **SM 远程**，进入「本机被控」点击「开启被控」，记录局域网 IP 与端口（默认 `47989`）。开启「开机自启」后，登录系统时会自动启动应用并开启被控。「打开应用时自动开启被控」也适用于手动打开应用。
   - 被控端默认使用电脑的主机名。点击名称旁的铅笔可修改，留空恢复默认名称。运行中可选「仅保存」或「保存并重启被控」。重启会断开当前会话。新名称在被控服务重新启动后生效，控制端刷新时会保留自定义备注。
   - 被控运行中若 Sunshine 意外退出，SM 远程会按原配置自动重启，后台运行时也有效。每次重试前分别等待 2、5、15、30、60 秒，稳定运行 2 分钟后重置次数。恢复后请从控制端重新连接。点击「停止被控」可取消恢复。连续 5 次重启仍无法稳定运行时，可在「本机被控」查看报错和运行日志，排查后重新开启。
   - Linux AppImage 请放在固定位置。如果旧版自启项指向临时挂载目录，手动打开新版一次即可修复。
2. **添加设备**：在控制端点击「添加设备」，等待自动扫描发现局域网主机，或手动输入主机 IP / 主机名及端口。
   - 在控制端选中设备，点击名称旁的铅笔即可改名，离线也能操作。新名称只在当前控制端显示。选择「跟随被控端名称」可恢复自动同步。
3. **完成首次配对**：点击「进入桌面」（或「观看模式」）后屏幕会弹出四位配对码，在被控电脑的「本机被控」→「待确认配对请求」中输入对应配对码即可完成授权。
4. **常用快捷键（桌面端串流窗口）**：
   - `Ctrl + Alt + Shift + X`：切换全屏 / 窗口
   - `Ctrl + Alt + Shift + P`：保存当前远程画面截图到「图片 / SM Remote」
   - `Ctrl + Alt + Shift + Q`：断开连接
   - `Ctrl + Alt + Shift + F1~F12`：按主机顺序切换显示器

---

### 下载并安装更新

下载期间可以取消。应用只接受对应版本和架构的正式发布包，并核对文件大小及 GitHub 提供的 SHA-256 摘要。没有匹配的安装包、校验失败或安装目录不可写时，可点「前往 GitHub」手动下载。

- **Android** 默认打开系统安装器。首次使用时，按系统提示允许 SM 远程安装未知应用，返回后确认安装。更新包必须与当前应用包名、签名一致且版本号更高。自行签名的版本通常无法直接覆盖安装官方版。
- **Shizuku** 为 Android 可选安装方式。先安装并启动 [Shizuku](https://shizuku.rikka.app/zh-hans/download/)（API 13 或更高），在更新弹窗中打开「使用 Shizuku 安装」，再点「下载并安装」并按提示授权。服务不可用或未授权时，可以在当前弹窗改用系统安装器，复用已校验的 APK。
- **桌面正式版** 安装时会停止本机被控、断开连接并重启应用。请先保存远程工作，并留出下载、解压和备份空间。Linux 支持 x64、ARM64 的 AppImage 和独立目录中的解压版。Windows 支持可写本地目录中的 x64 便携版。macOS 仅支持 Apple 芯片（ARM64），请将 `sm_remote.app` 放在 `/Applications` 或 `~/Applications` 后运行。

#### macOS 更新后无法开启被控

macOS 根据应用的[签名身份](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)识别录屏授权。从旧的临时签名版首次迁移到固定自签名版时，系统可能要求重新授权一次。打开「本机被控 → 打开录屏设置」，在「隐私与安全性 → 屏幕与系统音频录制」（部分系统显示「屏幕录制」）中允许 `sm_remote`。如果旧条目仍显示已开启但无法录屏，移除该条目，再点「+」添加当前安装的 `sm_remote.app`。完全退出应用（包括托盘），重新打开并开启被控。

### 隐私屏与剪贴板同步

1. 在被控电脑的「本机被控 → 被控设置 → 安全」中，按需打开「允许隐私屏」或「允许剪贴板同步」，保存并重新开启被控。两端均需使用支持此功能的 SM 远程；防火墙需允许局域网访问基础端口 + 2（默认 TCP `47991`）。
2. 进入控制会话，桌面端点串流工具栏「更多」，Android 点「操作 → 安全与声音」。两项功能可单独开关，切换仅观看、断开或重连时关闭。网络异常时隐私屏会在心跳超时后释放。
3. **隐私屏只遮挡显示，不锁键鼠**。Linux 支持 X11（RandR Gamma）及支持 ICC 的 KDE Plasma Wayland SDR 桌面（需要 `kscreen-doctor`），Windows 需支持排除捕获的桌面合成器，macOS 需支持显示器色彩转换。录屏方式、显卡、HDR、系统安全桌面和显示器热插拔都可能影响遮挡效果。首次使用务必在本机核实遮挡和远端画面，不能代替锁屏。
4. **剪贴板同步不是模拟粘贴**：开启后新复制的非空纯文本（UTF-8 最多 64 KiB）会写入另一端剪贴板，按常规方式粘贴。图片、文件和历史内容不传输。Android 需要前台焦点，Wayland 后台访问受桌面限制（KDE 可使用 Klipper）。仅对可信配对设备开放，复制密码等敏感信息前请关闭。原有「发送手机剪贴板」和「粘贴剪贴板」仍可用于一次性输入。

### Linux 使用 KMS 直接捕获

AppImage 和 `.tar.gz` 解压版均自带 Sunshine。进入「本机被控 → 被控设置 → 画面与编码」，将「捕获方式」改为「KMS（DRM 直接捕获）」，点击「安装并授权 KMS」，通过系统认证后保存设置。被控已运行时请关闭再开启。连接后可在被控日志中查找 `Screencasting with KMS` 确认实际使用的捕获方式。

- 安装需要桌面认证代理和 `pkexec`。系统在 `/opt/sm-remote-kms/<UID>` 中为当前账户安装经过校验的内置组件，只给其中的 Sunshine 授予 `CAP_SYS_ADMIN` 文件能力。该权限允许直接读取显示画面，请只对可信的发行包授权。
- 开机自启不会请求管理员权限。内置组件变化后，在相同位置点击「更新并授权 KMS」。自动捕获在授权可用时也会探测 KMS。强制选择 KMS 时，权限或显卡驱动不支持会提示错误，可改回自动捕获。
- 要移除组件，先关闭被控，在捕获方式中选择 KMS，点击「撤销 KMS 授权」。原有配对、被控设置和日志保留。

### Linux 从 SSH 启动

用**已经登录图形桌面的同一用户**在 SSH 里运行 `./sm_remote`，或用 `./sm_remote --autostart` 同时开启被控。未指定显示时会查找该用户的本地 Wayland、X11/Xwayland 和会话总线，窗口出现在电脑桌面上。不创建虚拟桌面、不跨用户登录，也不替代录屏授权。若使用了 SSH X11 转发，已有 `DISPLAY` 会被保留；需要连接本机桌面时请关闭转发。存在多个会话时可显式指定 `WAYLAND_DISPLAY` 或 `DISPLAY`、`XAUTHORITY`。

## 注意事项

- **显示分辨率与显示器切换**：Sunshine 不会通过标准 GameStream `/serverinfo` 协议向客户端上报物理显示器数量与名称，因此跨主机切换屏幕依赖 Sunshine 内置热键顺序切换；串流分辨率（`720p` / `1080p` / `1440p` / `4K`）与显示器编号互为独立配置。
- **系统权限**：首次启动本机被控或远程控制时，操作系统可能要求授予屏幕录制（如 Linux PipeWire/Portal、macOS Screen Recording）、辅助功能或虚拟输入设备权限；Windows 需放行本地局域网防火墙访问。
- **关闭窗口与后台运行（桌面端）**：点击窗口关闭按钮会先询问，可选择「后台运行」「退出并停止被控」或「取消」；后台运行时本机被控保持在线，可通过系统托盘恢复主界面，托盘中的退出操作也需确认。Linux 桌面若没有系统托盘宿主（如未启用 AppIndicator 扩展的 GNOME），主窗口不会隐藏，以免无法恢复。
- **Linux 无法创建 GL 上下文**：在显卡驱动或远程 X11 会话无法提供可用 OpenGL 时，可从解压后的目录运行 `FLUTTER_LINUX_RENDERER=software ./sm_remote`。软件渲染仅用于主界面兼容，性能低于硬件渲染；远程串流窗口仍需要 Moonlight 支持的图形环境。

---

## 从源码构建

环境要求：Flutter `3.50` / Dart `3.14` 附近兼容版本。先在项目根目录执行 `flutter pub get`。

### Android

需要 JDK 17/21、Android SDK 37 与 NDK `29.0.14206865`：

```sh
bash tool/android_prepare.sh
flutter build apk --release --split-per-abi
```

构建产物位于 `build/app/outputs/flutter-apk/`（常见真机安装 `app-arm64-v8a-release.apk`，未配置正式签名时默认使用调试签名）。

### 桌面端（Linux / Windows / macOS）

需在对应目标操作系统上安装 Flutter 桌面工具链以及 [Moonlight Qt v6.2.0 原生构建依赖](https://github.com/moonlight-stream/moonlight-qt/blob/v6.2.0/README.md#build-requirements)，然后暂存两套原生运行时组件：

```sh
python3 tools/desktop_stage.py
python3 tools/host_stage.py
flutter build linux   # Windows 用 flutter build windows，macOS 用 flutter build macos
```

- 每次执行 `flutter clean` 清理 `build/` 后需重新运行两步 `*_stage.py`（若本地已有 `build/*-downloads` 缓存可追加 `--offline`）。
- 从旧版源码升级后请重新运行两步 `*_stage.py`，以包含新版会话工具、隐私屏和 KMS 组件。Linux 构建另需 `patchelf` 和 XCB、Xau、XRandR、Little CMS 2、libcap、ACL 开发包（Debian/Ubuntu 可安装 `patchelf libxcb1-dev libxau-dev libxrandr-dev liblcms2-dev libcap-dev libacl1-dev`）。
- Linux 和 Windows 分发时请保留完整输出目录：Linux 运行目录中的 `sm_remote`，Windows 运行 `sm_remote.exe`，macOS 运行完整的 `sm_remote.app`。
- GitHub Linux 发布包在 Ubuntu 22.04 构建，并检查所有 ELF 文件不依赖高于 `GLIBC_2.35` 的版本；低于该版本的系统无法直接运行。请勿将更新发行版（如 Arch）本地构建的产物当作通用发布包。
- Linux 发布提供 x64 和 ARM64 的 `.tar.gz` 与 `.AppImage`。AppImage 下载后执行 `chmod +x sm_remote-linux-<架构>.AppImage`，再运行该文件；两种格式都要使用对应处理器架构的版本。
- 从 0.5.2 起，macOS 仅发布 Apple 芯片版 `sm_remote-macos-arm64.dmg`，不再提供 Intel Mac 版。打开镜像后，将 `sm_remote.app` 拖入「应用程序」文件夹。
- macOS 自签名版未经过 Apple 公证，首次打开时可能会被 Gatekeeper 拦截。请先[核实下载来源](https://support.apple.com/zh-cn/102445)。使用应用无需安装发布证书或更改系统的根证书信任设置。

### macOS 发布签名

macOS 发布包使用固定的代码签名身份，保留应用标识 `dev.smremote.smRemote`。普通本地 `flutter build macos` 仍使用临时签名。发布者首次配置时按以下步骤操作，后续版本复用同一份材料。

1. 已有证书时直接恢复备份。新发布者可执行 `bash tools/desktop/create-macos-certificate.sh`，生成有效期约 20 年的自签名证书。把输出的公开指纹填入 `.github/workflows/build.yml` 的 `MACOS_SELF_SIGN_IDENTITY`。脚本会拒绝覆盖已有目录。
2. 加密备份 `~/.config/sm-remote/macos-signing/`。其中 `github.env` 包含私钥的加密 PKCS#12 数据和密码，请勿提交、分享或打印到构建日志。用已登录的 GitHub CLI 在对应仓库执行 `gh secret set -f ~/.config/sm-remote/macos-signing/github.env`，或将文件中的 `MACOS_CERTIFICATE_P12_BASE64` 和 `MACOS_CERTIFICATE_PASSWORD` 分别保存到仓库 Actions Secrets。
3. 标签发布缺少任一 Secret 或证书与指纹不符时会失败。换证会使已安装的自签名版拒绝自动更新，并可能要求重新授权。使用 Apple Developer ID Application 的独立发布者可将 `MACOS_SELF_SIGN_IDENTITY` 设为 `''`，通过同名 Secrets 提供其证书和密码。

---

## 开源许可

本项目以 **GNU General Public License v3.0 (GPLv3)** 协议开源，详见 [LICENSE](LICENSE)。

底层原生流媒体组件来自以下优秀的开源项目：
- [Sunshine](https://github.com/SunshineStream/Sunshine)
- [Moonlight Qt](https://github.com/moonlight-stream/moonlight-qt/tree/v6.2.0)
- [Moonlight Android](https://github.com/moonlight-stream/moonlight-android/tree/b48494cb96bff23d8886c4775cc4f39a1075495d)
- [Moonlight Common C](https://github.com/moonlight-stream/moonlight-common-c)

二次分发时请保留上游许可声明，并按 GPLv3 协议要求附带对应源码与补丁说明。
