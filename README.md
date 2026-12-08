# MoonScrcpy

基于 [native-gui](https://github.com/lb091188/moonbit-native-gui) 的 MoonBit 桌面投屏工具：
多窗口管理多台 Android 设备、复用 scrcpy 3.3.3 官方协议投屏与控制、内置 QtScrcpy 兼容的键鼠映射编辑器。

## 依赖

- MoonBit 工具链（`moon`）
- `adb`（Android platform-tools）
- FFmpeg 开发库：`libavcodec`、`libswscale`、`libavutil`
- C 编译器与 pthread

Ubuntu / Debian：

```bash
sudo apt install build-essential libavcodec-dev libswscale-dev libavutil-dev adb
```

程序查找 adb 的顺序：

1. 内置包 `assets/adb/<platform>/adb`（Windows 为 `adb.exe`）
2. 内置整包 `assets/adb/platform-tools/adb`
3. 内置单文件 `assets/adb/adb`
4. 系统 `PATH` 里的 `adb`

发行包按平台只放一份 Google platform-tools 的 adb 二进制即可；开发机也可以先用 `PATH` 里的 adb。`<platform>` 取值 `linux` / `macos` / `windows`。

MoonBit 依赖（`native-gui@0.3.4`、`yoga-mbt@0.1.2`）在 mooncakes 上，首次构建会自动拉取；也可手动 `moon install`。

## scrcpy-server 准备

仓库已内置官方 `scrcpy-server` v3.3.3（`assets/scrcpy-server`，90164 字节）：

```text
sha256: 7e70323ba7f259649dd4acce97ac4fefbae8102b2c6d91e2e7be613fd5354be0
```

需要重新准备时，从 scrcpy 官方 Release 下载同名资产并改名：

```bash
cd /path/to/moonscrcpy
curl -L -o assets/scrcpy-server \
  https://github.com/Genymobile/scrcpy/releases/download/v3.3.3/scrcpy-server-v3.3.3
sha256sum assets/scrcpy-server
```

注意：`adb.mbt` 里启动服务端写死了版本号 `3.3.3`，换 jar 版本时两处要一起改。

## 设备准备

1. 手机开启「开发者选项 → USB 调试」，连接后用 `adb devices` 确认状态是 `device`（不是 `unauthorized` / `offline`）。
2. Android 14+ 需要 media projection 授权，程序会自动执行 `appops set com.android.shell PROJECT_MEDIA allow`。
3. 首次启动会推送 jar 到 `/data/local/tmp/scrcpy-server.jar` 并建立端口转发，无需手动操作。

## 运行

```bash
cd /path/to/moonscrcpy
moon run .
```

- 主窗口左侧管理设备，右侧是选中设备的连接设置
- 点某台设备的「连接」打开独立投屏窗口；同一设备重复点击只会前置已有窗口
- 设置按设备保存到 `~/.config/MoonScrcpy/devices/<序列号>.json`，下次连接生效

## 原生后端（C stub）

视频解码依赖 FFmpeg（H.264/H.265/AV1），必须经过 C ABI，这一层无法用纯 MoonBit 替代；
当前 `stub/mirror.c` 是 Linux/POSIX 实现（socket 收流 + libavcodec + pthread）。

跨平台计划是把 C 层做成「一份协议/解码逻辑 + 平台适配」：

- socket：POSIX `sys/socket.h` / Windows `winsock2.h` 抽成 `net_*`
- 线程：pthread / Win32 thread
- FFmpeg：Linux/macOS 链接 dev 库；Windows 使用 vendored import lib + dll

macOS / Windows 目前尚未实现，Linux 可直接构建运行。
