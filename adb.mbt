// adb 侧：设备枚举、推服务、端口转发、拉起/杀掉 scrcpy-server。
//
// 只依赖 PATH 里的 adb；所有命令走 @sys.pr_run（系统包自带的子进程门面）。

///|
/// 一次命令的结果（stdout 已去尾部空白）。
pub(all) struct AdbOut {
  ok : Bool
  out : String
}

///|
fn run(args : Array[String], timeout_ms~ : Int32 = 8000) -> AdbOut {
  match @sys.pr_run(adb_bin(), args, timeout_ms~) {
    Ok(o) => { ok: o.exit_code == 0, out: o.stdout.trim().to_owned() }
    Err(e) => { ok: false, out: e.to_string() }
  }
}

///|
/// 当前在线的设备序列号（state 为 device 的条目）。
pub fn adb_devices() -> Array[String] {
  let r = run(["devices"])
  let out : Array[String] = []
  if !r.ok {
    return out
  }
  for line in r.out.split("\n") {
    let cols = line.split("\t").collect()
    if cols.length() >= 2 && cols[1].trim() == "device" {
      out.push(cols[0].trim().to_owned())
    }
  }
  out
}

///|
/// 可执行文件路径（Linux /proc/self/exe）。
#borrow(out)
extern "c" fn ms_exe_path(out : Bytes, cap : Int32) -> Int32 = "ms_exe_path"

#borrow(out)
extern "c" fn ms_cwd(out : Bytes, cap : Int32) -> Int32 = "ms_cwd"

///|
fn exe_path() -> String? {
  let buf = Bytes::make(4096, b'\x00')
  let n = ms_exe_path(buf, buf.length())
  if n > 0 {
    Some(@utf8.decode_lossy(buf[0:n]))
  } else {
    None
  }
}

fn cwd_path() -> String? {
  let buf = Bytes::make(4096, b'\x00')
  let n = ms_cwd(buf, buf.length())
  if n > 0 {
    Some(@utf8.decode_lossy(buf[0:n]))
  } else {
    None
  }
}

fn is_abs(p : String) -> Bool {
  p.length() > 0 && p[0:1] == "/"
}

fn dir_of(path : String) -> String {
  let mut i = path.length() - 1
  while i >= 0 {
    if path[i:i + 1] == "/" {
      return path[0:i].to_owned()
    }
    i = i - 1
  }
  path
}

///|
/// 服务端 jar 的本地路径：先按可执行文件目录逐级上溯找 assets/（`moon run`
/// 的 cwd 不在工程根），再退当前目录与 QtScrcpy 安装位置。
pub fn server_jar_path() -> String? {
  let cands : Array[String] = ["assets/scrcpy-server"]
  match exe_path() {
    Some(p) => {
      let mut dir = dir_of(p)
      for i = 0; i < 7; i = i + 1 {
        cands.push(dir + "/assets/scrcpy-server")
        dir = dir_of(dir)
      }
    }
    None => ()
  }
  for p in cands {
    if @sys.sys_read_bytes_file(p) != None {
      if is_abs(p) {
        return Some(p)
      }
      match cwd_path() {
        Some(cwd) => return Some(cwd + "/" + p)
        None => return Some(p)
      }
    }
  }
  None
}

///|
/// adb 可执行文件：优先内置包（assets/adb/...），找不到回退 PATH 里的 adb。
/// 发行包按平台放入 `assets/adb/<platform>/adb(.exe)` 或整包
/// `assets/adb/platform-tools/`。
let g_adb_bin : Ref[String] = Ref("")

///|
pub fn adb_bin() -> String {
  if g_adb_bin.val != "" {
    return g_adb_bin.val
  }
  let plat = @sys.sys_platform()
  let names : Array[String] = if plat == "windows" {
    ["adb.exe", "adb"]
  } else {
    ["adb"]
  }
  let cands : Array[String] = []
  match exe_path() {
    Some(p) => {
      let mut dir = dir_of(p)
      for i = 0; i < 7; i = i + 1 {
        for n in names {
          cands.push(dir + "/assets/adb/" + plat + "/" + n)
          cands.push(dir + "/assets/adb/platform-tools/" + n)
          cands.push(dir + "/assets/adb/" + n)
        }
        dir = dir_of(dir)
      }
    }
    None => ()
  }
  let mut chosen = "adb"
  let mut found = false
  for p in cands {
    if !found && @sys.sys_path_exists(p) {
      chosen = p
      found = true
    }
  }
  g_adb_bin.val = chosen
  chosen
}

///|
/// 拉起服务：push jar → forward → nohup 启动。返回错误串或空串。
pub fn server_start(
  serial : String,
  jar : String,
  port : Int32,
  set : DevSettings,
) -> String {
  let dev_jar = "/data/local/tmp/scrcpy-server.jar"
  let base = ["-s", serial]
  // Android 14+ 不授权 media projection 时服务会直接 abort
  let _ = run(base + ["shell", "appops set com.android.shell PROJECT_MEDIA allow"])
  let push = run(base + ["push", jar, dev_jar], timeout_ms=20000)
  if !push.ok {
    return "推送 scrcpy-server 失败：\{push.out}"
  }
  let fwd = run(base + ["forward", "tcp:\{port}", "localabstract:scrcpy"])
  if !fwd.ok {
    return "端口转发失败（tcp:\{port}）：\{fwd.out}"
  }
  let cmd = "CLASSPATH=\{dev_jar} app_process / com.genymobile.scrcpy.Server 3.3.3 " +
    "log_level=info video=true audio=false control=true tunnel_forward=true " +
    set.server_args()
  let sh = run(
    base +
    [
      "shell",
      "nohup sh -c '\{cmd}' >/data/local/tmp/moonscrcpy.log 2>&1 &",
    ],
    timeout_ms=5000,
  )
  if !sh.ok {
    return "启动 scrcpy-server 失败：\{sh.out}"
  }
  ""
}

///|
/// 停服务：杀进程 + 撤端口转发。
pub fn server_stop(serial : String, port : Int32) -> Unit {
  let base = ["-s", serial]
  let _ = run(base + ["shell", "pkill -f com.genymobile.scrcpy.Server"])
  let _ = run(base + ["forward", "--remove", "tcp:\{port}"])
}

///|
/// 读服务端日志（连不上时给用户看原因）。
pub fn server_log(serial : String) -> String {
  let r = run(["-s", serial, "shell", "cat /data/local/tmp/moonscrcpy.log"])
  r.out
}
