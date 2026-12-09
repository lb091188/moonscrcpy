// MoonScrcpy 入口：主窗口（设备管理）+ 每台设备一扇投屏窗。
//
// 事件循环走 core/async 的 ExternalEventLoop：内核等待在专用线程，GUI 与
// 所有 MoonBit 回调留在主线程（loop.mbt）。

///|
/// 进程启动时挂外部事件循环，必须早于 async 运行时启动。
fn init {
  @async.set_external_event_loop(g_gui_loop)
}

///|
/// 刷新 adb 设备列表；选中设备失效时回落到第一台。
pub fn refresh_devices() -> Unit {
  let devs = adb_devices()
  // 列表没变就不重挂行：自动刷新每 2 秒一拍，无谓重建会打断焦点与滚动
  let old = g_device_list.get()
  let mut same = old.length() == devs.length()
  if same {
    for i = 0; i < devs.length(); i = i + 1 {
      if old[i] != devs[i] {
        same = false
      }
    }
  }
  if !same {
    g_device_list.splice(0, g_device_list.length(), devs)
  }
  let cur = g_selected.get()
  let mut keep = false
  for d in devs {
    if d == cur {
      keep = true
    }
  }
  if !keep {
    g_selected.set(if devs.length() > 0 { devs[0] } else { "" })
  }
  if devs.length() == 0 {
    g_status.set("未发现设备（检查 adb devices）")
  }
}

///|
/// 自动刷新：默认开，2 秒一拍。
fn auto_refresh_tick(a : @widget.WindowHost) -> Unit {
  if g_auto_refresh.get() {
    refresh_devices()
  }
  let _ = a.timer(2000, fn() { auto_refresh_tick(a) })
}

///|
async fn main {
  // 单实例：第二个实例只唤起已有窗口后退出，避免两个进程抢同一设备的服务
  match @shell.instance_claim("lkyh.moonscrcpy") {
    Ok(@shell.Existing) => {
      let _ = @shell.instance_wake("lkyh.moonscrcpy", [])
      return
    }
    _ => ()
  }
  let mounted = @ui.mount_window(
    [app_view()],
    title="MoonScrcpy - 设备管理",
    width=1040,
    height=600,
    handle=fn(a : @widget.WindowHost) {
      g_host.val = Some(a)
      g_status.set("点「连接」打开设备窗口")
      bind_settings_autosave()
      bind_editor_stores()
      refresh_devices()
      sync_panel()
      let _ = a.timer(2000, fn() { auto_refresh_tick(a) })
    },
  )
  match mounted {
    None => println("MoonScrcpy: 没有窗口后端或没有显示服务")
    Some(a) => {
      g_gui_loop.host = Some(a)
      @async.with_task_group(
        group => {
          g_group.val = Some(group)
          // GUI 退出（poll 里 step_no_wait 返回 false）前一直挂起
          g_gui_loop.done.wait()
        },
      )
      g_group.val = None
      // 退出前收掉所有设备会话与服务
      for w in g_wins.val {
        match w.mirror {
          Some(m) => m.stop()
          None => ()
        }
      }
      g_wins.val = []
    }
  }
}
