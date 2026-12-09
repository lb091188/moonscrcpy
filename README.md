# MoonScrcpy

基于 [native-gui](https://github.com/lb091188/moonbit-native-gui) 的 MoonBit 桌面投屏工具：
多窗口管理多台 Android 设备、复用 scrcpy 3.3.3 官方协议投屏与控制、内置 QtScrcpy 兼容的键鼠映射编辑器。

## 依赖

- MoonBit 工具链（`moon`，内置实验性的 `core/async`）
- `adb`（Android platform-tools）
- FFmpeg 开发库：`libavcodec`、`libswscale`、`libavutil`（由 `ffmpeg-mbt` 链接）
- C 编译器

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

MoonBit 依赖（`native-gui@0.3.4`、`yoga-mbt@0.1.2`、`ffmpeg-mbt@0.3.0`）在 mooncakes 上，首次构建会自动拉取；也可手动 `moon install`。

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

## 原生后端

项目本身没有自写 C 代码：

- 收流/控制：`moonbitlang/core/async/socket`（原生 TCP），事件循环通过
  `external_loop_integration` 与 native-gui 的 `step_no_wait` 对接
- 解码：`ffmpeg-mbt` 的 `RawVideoDecoder`（H.264/H.265/AV1 裸流），三平台
  FFmpeg 链接/运行库由该包的 prebuild 负责
- adb 调用：`@sys.pr_run`

Linux 已真机验证；macOS / Windows 依赖 `core/async` 与 `ffmpeg-mbt` 的平台实现，
尚未在本项目做真机验证。
