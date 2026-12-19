# pantheon-fork

> **直接 Fork 自 elementary OS Pantheon 8.x 的整体化桌面环境仓库** — 不再是外置补丁工具或运行时 hook 集合，所有改动直接落进源码树，任何发行版的用户都可以直接编译或通过包管理器整套安装。

旧版补丁堆栈工具仓库仍保留在 [`lolo-desu/pantheon-plus`](https://github.com/lolo-desu/pantheon-plus)；本仓库只包含**发行版无关的通用 Pantheon 桌面改动**，不含任何个人宿主机配置（驱动、硬盘、游戏加速、远程控制、个人睡眠策略等）。

## 仓库结构

```text
pantheon-fork/
├── UPSTREAM.lock          # 8 个上游 elementary/* 组件的精确基线 Tag / Commit SHA
├── Makefile               # 顶层统一入口（make build / make install / make pkg-arch）
├── scripts/build-all.sh   # 依赖顺序统一构建脚本（零 .patch、零 pacman/dpkg hook）
├── core/                  # 直接 Fork 后的完整上游源码树（全部改动已直接合入源码）
│   ├── gala/                  # 8.6.2 + Mutter 51 + 10 项交互/模糊/Genie/Alt+Tab 增强
│   ├── wingpanel/             # 8.0.4 + GTK4/Mutter 51 + 主题图标/焦点/热插拔/排序 + wingpanel-interface
│   ├── dock/                  # 8.3.3 + 托盘唤醒/200Hz 微缩放/工作区网格多选批量拖拽
│   ├── notifications/         # 8.1.2 + libnotify >= 0.8.8 image-path OSD 图标修复
│   ├── portals/               # 8.2.0 + 移除全屏白闪
│   ├── pantheon-agent-polkit/ # 8.1.0 + GcrPrompt 错密重试死锁修复
│   ├── panel-datetime/        # main (GTK4) + 简体中文 6 时段与日历头
│   └── panel-sound/           # main (GTK4) + MPRIS 去重与 PipeWire 多应用混音器
├── plugins/               # 自研 Gala & Wingpanel 原生插件
│   ├── gala-kimpanel/         # Wayland/X11 原生输入法候选框（动态跟随 @accent_color）
│   ├── gala-rounded-corners/  # 全窗口统一圆角（4x RGSS 抗锯齿）
│   ├── gala-snip/             # 合成器原生 GPU 冻结截图（动态跟随 @accent_color）
│   ├── gala-pop-shell/        # PopShell D-Bus 窗口高亮框
│   ├── wingpanel-tray/        # GTK4/GTK3 原生 SNI/AppIndicator 系统托盘与顶栏样式管理
│   └── wingpanel-control-center/ # 合并 3 图标轻拟物控制中心（动态跟随 @accent_color）
├── apps/                  # 配套原生桌面工具（pantheon-launcher / clip / snip / caffeine / plus-gui / Switchboard 面板）
├── input/                 # Fcitx5 XWayland 缩放插件与主题（可选构建）
├── theme/                 # 图标主题、GTK CSS、fontconfig 与通用 gsettings 预设
├── greeter/               # 纯 CSS GDM 暗玻璃主题工具（动态跟随强调色）
└── packaging/             # 跨发行版直接打包
    ├── arch/PKGBUILD          # Arch / CachyOS（provides/conflicts 整套替代原生包）
    ├── debian/                # Debian / Ubuntu（control / rules）
    └── fedora/                # Fedora / RPM（pantheon-fork.spec）
```

## 快速构建与安装

### 1. 统一源码构建（所有发行版通用）

```bash
git clone https://github.com/lolo-desu/pantheon-fork.git
cd pantheon-fork

# 编译并完整暂存到 ./build/stage（不改动当前系统）
make build

# 整套安装到 /usr（替代原生 Pantheon 组件）
sudo make install
```

只编译某个分组或组件：

```bash
./scripts/build-all.sh --only=core
./scripts/build-all.sh --only=gala,wingpanel
./scripts/build-all.sh --skip-fcitx5
```

### 2. 发行版原生打包

- **Arch / CachyOS**：
  ```bash
  cd packaging/arch && makepkg -si
  ```
- **Debian / Ubuntu**：
  ```bash
  cp -r packaging/debian .
  dpkg-buildpackage -us -uc
  ```
- **Fedora**：
  ```bash
  rpmbuild -ba packaging/fedora/pantheon-fork.spec
  ```

## 与上游同步

每个 `core/*` 组件对应的上游仓库与基线 SHA 均记录在 [UPSTREAM.lock](UPSTREAM.lock) 中，后续升级到 Pantheon 9.0.0 时可按组件做三路合并后直接提交进源码树，保持整体可安装状态。

## 许可

`core/` 与 Gala 插件沿用上游 `GPL-3.0-or-later`；自研 MIT 组件见根目录 [LICENSE](LICENSE)。
