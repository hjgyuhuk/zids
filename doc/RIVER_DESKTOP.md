# ziui × River 传统桌面环境架构方案

> **分支定位 (`river-desktop`)**：以 **River（非单体 Wayland 合成器，Zig 0.17.1 + wlroots 0.20）** 为底层显示与合成底座，将 `ziui` 演进为面向 Linux 的轻量级、传统桌面式 **窗口管理器 + 桌面壳层（WM + Desktop Shell）** 基础设施。

---

## 1. 定位与核心架构

### 1.1 为什么选择 River + `ziui` 进程分离
- **River 负责所有底层硬件与合成脏活**：DRM/KMS 原子模式设置、多 GPU / 多显示器、libinput 路由、Direct Scanout、Xwayland、以及帧精确渲染。
- **`ziui` 作为独立的 `river-window-management-v1` 客户端进程**：接管全部窗口管理策略与桌面 GUI 壳层（浮动窗口、贴边分屏、服务端标题栏、任务栏、开始菜单、窗口概览、通知与 OSD）。
- **核心收益**：
  - **崩溃隔离与热重启**：UI 或 WM 逻辑崩溃/更新后可毫秒级热重启，不杀掉用户的终端、浏览器等已打开应用。
  - **零重型运行时**：纯 Zig 0.17.1 + 原生 Wayland + EGL + FreeType2/Fontconfig，无 GTK/Qt/Electron 依赖，常驻内存极低，闲置 0% CPU。
  - **填补生态空白**：当前 `river-window-management-v1` 生态以平铺/滚动极客 WM 为主，缺乏一套带现代 2D 动效（`ziui.motion.wp` / `basic`）的轻量传统桌面。

### 1.2 进程与协议拓扑

```
┌────────────────────────────────────────────────────────────────┐
│  River Compositor (Zig + wlroots 0.20)                         │
│  DRM/KMS · libinput · Direct Scanout · Xwayland · Scene Graph  │
└───────────────▲──────────────────────────────▲─────────────────┘
                │ river-window-management-v1   │ wayland-client
                │ river-xkb-bindings-v1        │ (EGL / wl_shm)
                │ river-layer-shell-v1         │
┌───────────────┴──────────────────────────────┴─────────────────┐
│  ziui Desktop Shell & WM Process (Zig 0.17.1)                  │
│  ├── WM State Machine (manage / render 双缓冲事务循环)          │
│  ├── Shared GPU/Font Resources (EGLContext · FontAtlas · Theme)│
│  ├── Multi-Surface UI Hosts (Taskbar · StartMenu · Overview ·  │
│  │                           Decorations · Notifications)      │
│  └── System Daemons Bridge (poll 循环 · D-Bus · .desktop/图标)  │
└────────────────────────────────────────────────────────────────┘
```

---

## 2. `ziui` 底层必须完成的三项改造

当前 `ziui` 面向“单窗口 + 全局 `sokol_gfx` + 单 `UiContext`”设计；适配多 Surface 桌面壳层需要对底层做三处克制的解耦（保持零堆分配树与 `ziui` 常规应用模式向后兼容）：

### 2.1 共享资源与 Surface 上下文解耦
- **现状**：`src/ui.zig` 中 `UiContext` 按值持有 `FontAtlas`、`Renderer2D`、`Theme` 与 512 节点的 `UiTree`（单实例静态体积偏大）。
- **改造**：
  - 抽出 `SharedUiResources`（持有 `FontAtlas`、`Renderer2D`、`Theme`、`UiStrings`、`MotionEngine`）。
  - `SurfaceContext`（每个独立 Wayland Surface 一个）仅持有指向 `SharedUiResources` 的指针、独立的 `UiTree`（支持按需容量，如标题栏 32 节点、任务栏 128 节点、开始菜单/概览 512 节点）和 `InputState`。
  - 效果：同时开 15 个窗口标题栏 + 任务栏 + 开始菜单，只占用 **1 份 GPU 字体图集与着色器管线**。

### 2.2 Linux 桌面多 Surface 渲染与透明合成
- **现状**：`sokol_gfx` 为全局单例状态机，不适合在同一进程内高频切换多个不同尺寸的 `EGLSurface`；现有窗口默认不透明。
- **改造**：
  - 为 Linux Wayland 桌面模式提供极薄的 **GLES3 / EGL 渲染后端**（约 200 行，直接承接 `Renderer2D` 现有的 20 字节 `Vertex2D` 顶点格式与单条 R8/RGBA8 混合 Shader），单 `EGLContext` 配合多 `EGLSurface`，绘制前 `eglMakeCurrent` + 设置 viewport。
  - **多 Surface 非阻塞同步**：必须设置 `eglSwapInterval(dpy, 0)` 避免多个 Surface 串行阻塞 VSync，改由各 Surface 的 Wayland `wl_surface.frame` 回调统一节流。
  - **透明背景**：EGL 配置启用 8-bit Alpha，清屏 `rgba(0, 0, 0, 0)`，支持悬浮任务栏、阴影、圆角与淡入淡出。
  - **鼠标穿透**：对接 `wl_surface_set_input_region`，确保透明浮层空白处不拦截底层应用窗口点击。
  - **分层策略（可选优化）**：高频重绘/带 2D 动效的主壳层（任务栏、开始菜单、概览、通知）走 EGL；静态且极小的窗口标题栏（~28px 高）可视实测情况共用 EGL 或走 `wl_shm` 软渲染。

### 2.3 统一 `poll` 事件驱动循环
- **现状**：桌面常驻设施必须与 Wayland 事件、D-Bus 系统通知、时钟/动效定时器协同，且完全静止时 0 唤醒。
- **改造**：
  - 在桌面壳层主循环中用 `poll` 监听：
    1. `wl_display_get_fd()`（Wayland + `river-window-management-v1` 事件）
    2. D-Bus Session/System socket fd（托盘、通知、网络、电量、音量）
    3. 动态超时：`anySurfaceNeedsRedraw()` 为真时按刷新率步进，否则设到下一个整分钟/定时器事件或阻塞休眠。

---

## 3. River 协议映射与桌面部件设计

### 3.1 `river-window-management-v1` 事务循环映射
严格遵循协议的双缓冲两阶段事务，确保跨进程控制多窗口时帧精确、无撕裂：
1. **Manage 阶段**（`manage_start` → 修改窗口尺寸/焦点/最大化/全屏/可见性 → `manage_finish`）
2. **Render 阶段**（`render_start` → 更新窗口坐标、Z-order、裁剪框、边框与 `river_decoration_v1` / `river_shell_surface_v1` 布局 → `render_finish`）

### 3.2 桌面组件与协议角色对应

| 桌面组件 | Wayland / River 协议角色 | 交互与动效设计（直连 `ctx.motion`） |
|---|---|---|
| **窗口管理（浮动 + 贴边分屏）** | `river_window_v1` + `river_seat_v1` | 自由拖拽/边缘缩放（`op_start_pointer`）、贴边半屏/四分屏、最大化/最小化、Z-order 叠放 |
| **服务端窗口标题栏** | `river_decoration_v1`（挂于窗口上方/下方） | 统一主题色、窗口标题、最小化/最大化/关闭按钮、聚焦态 `MicroRole.focus` 高亮 |
| **任务栏（多屏独立）** | `river_shell_surface_v1`（或 `river-layer-shell-v1`） | 开始按钮、打开窗口列表（点击切换/最小化）、系统托盘、音量/网络/电量、时钟 |
| **开始菜单 / 应用启动器** | `river_shell_surface_v1`（高 Z-order） | 搜索框（复用 `searchInput`）、固定应用网格、分类切换；弹出走 `MotionRole.popup` / `.panel` |
| **窗口概览 / Alt-Tab 切换器** | `river_shell_surface_v1` + 窗口缩放/排列 | 快捷键触发（`river_xkb_bindings_v1`），网格展示当前活动窗口，支持键鼠快速定位 |
| **系统通知与 OSD** | `river_shell_surface_v1`（顶层覆盖） | 复用 `ToastQueue` 与 `MotionRole.toast`（WP 右侧滑入 / Basic 底部上浮），支持音量/亮度条 OSD |

---

## 4. 系统集成与图标管线

复用 `src/platform/linux_portal.zig` 已验证的纯 Zig D-Bus 通信经验，逐步接入桌面必需的系统信息：
1. **应用与 SVG 图标管线（`PlutoSVG` + `IconAtlas`）**：
   - **`.desktop` 扫描**：扫描 `/usr/share/applications` 与 `~/.local/share/applications`，缓存应用名、可执行命令与图标名，并按 Freedesktop Icon Theme 规范解析图标路径。
   - **SVG 光栅化（`PlutoSVG` + `PlutoVG`）**：内置纯 C 源码（位于 `vendor/plutovg` 与 `vendor/plutosvg`，通过 `build.zig` 静态编入 `ziui-desktop`，零 Cairo/GLib 等外部图形库依赖），按目标物理像素尺寸 `px = @round(logical_size * dpi_scale)` 一次性 CPU 光栅化为 RGBA8，并按当前深/浅主题传入 `currentColor` 保证 `-symbolic.svg` 清晰可见；PNG 图标与壁纸复用 `zigimg`（按需懒解码）。
   - **共享图标图集（`IconAtlas`）**：复用 `FontAtlas` 的货架打包（shelf packing）与脏行局部上传（`glTexSubImage2D`）架构，维护一张共享 `512×512` RGBA8 图标图集（支持同尺寸原位覆写 `upsertRgba` 承接动态托盘图标热更新，以及 `clear()` 承接图标主题与明暗主题热切换）。`Renderer2D` 与 `.image_box` 节点均支持 UV 区域，使开始菜单、任务栏和切换器中的图标合并为 **1 个 Draw Call**。
2. **D-Bus 系统桥接与会话集成**：
   - 会话激活：启动时设置 `XDG_CURRENT_DESKTOP=ziui` / `XDG_SESSION_TYPE=wayland` 并导出至 `systemd --user` 与 D-Bus，通过 `ziui-session.service`（`BindsTo=graphical-session.target`）激活用户图形会话并在退出时清理。
   - 输入法：多 Surface 接入客户端 `zwp_text_input_v3`，配合 River 合成器侧的 `zwp_input_method_v2` / `zwp_virtual_keyboard_v1` 支持中文等 IME 输入（如 `fcitx5`）。
   - 通知：`org.freedesktop.Notifications`（与 SNI 共用同一个 session `sd_bus` 连接，零新增 fd）
   - 托盘：`StatusNotifierWatcher` / `StatusNotifierItem`（SNI），支持异步 `IconPixmap` 真实图标渲染、`NewIcon` 热更新与异步 `com.canonical.dbusmenu` 右键菜单
   - 状态：后台 `pthread` + Linux `eventfd` 零轮询唤醒，分级心跳（闲置 15s / 状态面板打开 3s），读取电池/背光、NetworkManager Wi-Fi、PipeWire/WirePlumber 音量
3. **内置异步壁纸、多显示器输出管理、独立设置应用（`ziui-settings`）与 `inotify` 热重载**：
   - 使用置底（`river_node_v1_place_bottom`）、点击穿透的每屏独立 `wl_shm` 静态层承载壁纸（零外部守护进程，静止时 0 CPU/GPU），由常驻后台线程 `WallpaperWorker`（`eventfd` 唤醒主循环）执行 `zigimg` 解码与 `cover`/`contain`/`stretch`/`center` 双线性缩放，不阻塞主循环；缩放变化时即时同步 `wp_viewport` 逻辑目标并复用物理分辨率缓冲。
   - 内置原生 `zwlr_output_manager_v1` 客户端（`wlr_output_scale.c`，零 `wlr-randr` 依赖），通过单后台工作线程合并队列原子应用多显示器启用状态、坐标排布与缩放比例（`100%–300%`），避免与 River WM 主循环互锁。
   - 独立跨平台设置应用 `ziui-settings`（Linux 下与 `ziui-desktop` 共享同一套 Vulkan / GLES3 `MultiSurfaceHost` 2D 后端）提供 **Appearance**（深浅主题、7 组主题强调色 Accent Color、任务栏高度、浮窗淡出时长、图标主题）、**Wallpaper**（3 列缩略图网格 + 后台 `ThumbWorker` 解码与增量脏行上传）、**Sound**（输出音量与静音）、**Display**（多显示器枚举/启停/独立缩放/一键排列、背光亮度与电源信息）、**Network**、**Shortcuts** 6 个页面，原子写入 `$XDG_CONFIG_HOME/ziui/desktop.conf`（滑块带 120ms 防抖），由 `ziui-desktop` 通过 Linux `inotify` 零轮询实时热重载。

---

## 5. 分阶段落地路线

### Phase 0：多 Surface 与共享资源重构（已完成）
- [x] 拆分 `SharedUiResources` 与 `SurfaceContext`（支持每 Surface 独立配置 `UiTree` 节点容量）。
- [x] 完成 Linux 桌面用 GLES3/EGL 多 Surface 后端 + RGBA 透明清屏验证（单进程共享单个 `EGLContext` 与 `FontAtlas`）。

### Phase 1：最小可运行 River WM + 任务栏 PoC（已完成）
- [x] 引入 `river-window-management-v1`、`river-xkb-bindings-v1` 协议绑定（C 桥接 + Zig 强类型封装）。
- [x] 实现基础浮动窗口管理（新建居中、点击聚焦置顶、`Super+左键` 拖拽移动、`Super+右键` / 8 方向缩放、关闭）。
- [x] 用 `ziui` 挂载底部任务栏（`river_shell_surface_v1`），稳定窗口排序、按钮省略号与溢出预算、时钟居右。

### Phase 2：传统桌面核心体验（已完成）
- [x] 接入 `river_decoration_v1`：为非 CSD 窗口自动绘制统一风格的标题栏与三键（4px 拖拽阈值、双击最大化）。
- [x] 实现开始菜单（`.desktop` 扫描 + 搜索过滤 + `IconAtlas` 单批次渲染 + `ctx.motion` 弹入动效 + 4 字节 `1×1` `wl_shm` 点击外部关闭遮罩）。
- [x] 增加拖拽贴边半屏/最大化（Aero Snap 含半透明预览浮层）与基础键盘切换（`Alt+Tab` / `Super+Tab`）。

### Phase 3：桌面完整化（已完成）
- [x] 接入 SNI 系统托盘（`libsystemd` sd-bus Watcher/Host、异步 `IconPixmap` 真实图标 + `NewIcon` 热更新、异步 `com.canonical.dbusmenu` 右键菜单、药丸形态托盘项）。
- [x] 接入独立圆角状态面板（音量滑块/静音、Wi-Fi 开关/扫描/列表/密码连接、电量/AC 百分比与进度条、通知中心面板），支持 240ms 平滑淡出与点击任务栏托盘一步切换。
- [x] 接入 `org.freedesktop.Notifications` 驱动圆角通知卡片与 `XF86Audio*`/`XF86MonBrightness*` 音量/亮度 OSD。
- [x] 完成事件驱动主循环优化（`eventfd` worker 唤醒、分级心跳、异步 dbusmenu 超时接入、毫秒精度整点时钟唤醒）。
- [x] 接入多 Surface `zwp_text_input_v3` IME 与 `systemd --user` `graphical-session.target` 会话激活。
- [x] 内置每屏独立 `wl_shm` 后台线程异步解码壁纸层与 `$XDG_CONFIG_HOME/ziui/desktop.conf` `inotify` 热重载。
- [x] 共享 Linux Vulkan 2D 后端（`vk_renderer.c` + 内嵌 SPIR-V，`-Dvulkan=true` 默认启用并保留 `-Dvulkan=false` GLES3 开关），`ziui-desktop` 与 Linux `ziui-settings` 统一脱离 `sokol_gfx` GL。
- [x] 独立桌面设置应用 `ziui-settings`（Appearance 含深浅模式与主题强调色 / Wallpaper 3 列缩略图网格 / Sound / Display 多显示器与缩放配置 / Network / Shortcuts，实时联动 `ziui-desktop`）。
- [x] 开始菜单底部加入 `Power` 四合一菜单（`Lock` 调 `waylock` / `Log Out` / `Reboot` / `Power Off`），支持单按 `Super` 键（松开触发、不干扰组合键与拖拽）唤起/关闭开始菜单。
- [x] 系统 UI 矢量微图标（`ui_icons.zig`：Start 网格、标题栏三键、三级弧线音量/网络/动态电池与 AC 插头药丸）。
- [x] 任务栏窗口按钮右键菜单（最小化/还原、最大化/还原、关闭）、`Super+Left/Right/Up/Down` 贴靠/最大化/还原快捷键与浮动窗口工作区边界钳制。
- [x] 应用图标管线（开始菜单 + 任务栏窗口按钮：Freedesktop 图标主题解析、PNG `zigimg` + SVG `PlutoSVG`/`PlutoVG` 静态光栅化与 `512×512` 共享图集）。
- [x] 接入截图快捷键（`Print` / `Super+Shift+P` 全屏，`Shift+Print` / `Super+Shift+S` 选区；`grim` + `slurp` + `wl-copy` + `notify-send`）。
- [x] 实现窗口概览 / `Alt+Tab` 切换器浮层（`Alt+Tab` / `Alt+Shift+Tab` / `Super+Tab` / `Super+Shift+Tab` 弹出居中 MRU 窗口列表，支持应用图标与方向键/点击选择，松开 `Alt`/`Super` 提交聚焦）。
- [x] 完善多显示器（多 `wl_output`）独立任务栏、独立壁纸、跨屏拖动、按屏贴靠、弹窗跟随活跃屏、拔屏按比例自动回迁，以及原生 `zwlr_output_manager_v1` 多屏缩放与位置配置。

---

## 6. 虚拟机开发与热重启流程

在 macOS 宿主机开发时，可将代码同步到 Linux 虚拟机并在不退出 River 会话（保留已打开应用）的情况下热重启 `ziui-desktop`。

- **测试虚拟机**：`das@192.168.64.9`
- **远端构建目录**：`/home/das/ziui-test`（River 由 TTY 启动：`/usr/bin/river -no-xwayland -c /home/das/ziui-test/zig-out/bin/ziui-desktop`）

### 1) 同步源码并在虚拟机内构建与测试

```bash
rsync -az src/ das@192.168.64.9:/home/das/ziui-test/src/
# 若修改了 vendor/、build.zig 或 build.zig.zon，一并同步：
# rsync -az vendor/ das@192.168.64.9:/home/das/ziui-test/vendor/
# rsync -az build.zig build.zig.zon das@192.168.64.9:/home/das/ziui-test/
ssh das@192.168.64.9 'cd /home/das/ziui-test && zig build && zig build test'
```

### 2) 热重启 `ziui-desktop`

通过 `systemd-run --user` 在独立 user unit 中拉起新二进制（避免 SSH 会话断开时被 `systemd-logind` 清理）：

```bash
ssh das@192.168.64.9 '
pkill -x ziui-desktop 2>/dev/null || true
sleep 0.5
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
export WAYLAND_DISPLAY="wayland-1"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
systemctl --user reset-failed ziui-desktop-hot.service 2>/dev/null || true
systemd-run --user --unit=ziui-desktop-hot --collect \
  -E XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
  -E WAYLAND_DISPLAY="$WAYLAND_DISPLAY" \
  -E DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
  /bin/sh -c "exec /home/das/ziui-test/zig-out/bin/ziui-desktop >/tmp/ziui-desktop.log 2>&1"
sleep 1.0
ps -ef | grep -E "ziui-desktop" | grep -v grep
tail -n 20 /tmp/ziui-desktop.log
'
```

### 注意事项
- **Polkit 权限边界**：通过 SSH 热重启的新 `ziui-desktop` 不属于本地 `seat0` logind 会话，`Power` 菜单中的 `Reboot` / `Power Off`（`systemctl reboot/poweroff`）会被 Polkit 拒绝；验证电源动作时需在虚拟机本地 TTY 会话中重新启动 River。
- **日志排查**：热重启后的标准输出与错误均重定向至 `/tmp/ziui-desktop.log`。

## 实机 `greetd` 会话部署

仓库提供了开箱即用的会话启动脚本 [`scripts/ziui-session.sh`](../scripts/ziui-session.sh) 与桌面入口 [`scripts/ziui-desktop.desktop`](../scripts/ziui-desktop.desktop)：

```bash
sudo install -m 755 zig-out/bin/ziui-desktop /usr/local/bin/ziui-desktop
sudo install -m 755 zig-out/bin/ziui-settings /usr/local/bin/ziui-settings
sudo install -m 755 scripts/ziui-session.sh /usr/local/bin/ziui-session.sh
sudo install -m 644 scripts/ziui-desktop.desktop /usr/share/wayland-sessions/ziui-desktop.desktop
```

在 `/etc/greetd/config.toml` 中可直接指向 `/usr/local/bin/ziui-session.sh`（或让 `tuigreet` 读取 `/usr/share/wayland-sessions`）。脚本会在 River 启动后自动按需拉起已安装的 `polkit` 认证代理、`fcitx5`（含 Wayland IME 环境变量）、`swayidle`（5 分钟锁屏 / 10 分钟息屏 / 休眠前锁屏）并刷新 `xdg-desktop-portal` 环境。
