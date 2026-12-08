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

只装 Android SDK 的情况，把 `platform-tools` 加进 `PATH` 即可：

```bash
export PATH="$HOME/soft/android-sdk/platform-tools:$PATH"
adb version
```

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

## 平台限制

`stub/mirror.c` 目前按 Linux/POSIX 实现（socket 收流 + libavcodec 解码 + pthread）。
macOS 需改用对应 FFmpeg 库路径；Windows 需另行实现 Winsock 收流与 DLL 链接。
