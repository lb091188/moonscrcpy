// 设备窗位置持久化：$HOME/.config/MoonScrcpy/windows/<序列号>.json。
//
// 只记窗口左上角；尺寸每次按视频分辨率与屏幕重新算，换设备/换分辨率都
// 不会留下不合适的窗口大小。

fn winpos_path(serial : String) -> String? {
  match config_dir() {
    Some(dir) => {
      let _ = @sys.sys_make_dirs(dir + "/windows")
      Some(dir + "/windows/" + file_of_serial(serial) + ".json")
    }
    None => None
  }
}

///|
/// 读上次窗口位置；文件不存在或坏掉给 None。
pub fn load_window_pos(serial : String) -> (Int32, Int32)? {
  let path = match winpos_path(serial) {
    Some(p) => p
    None => return None
  }
  let text = match @sys.sys_read_text_file(path) {
    Some(t) => t
    None => return None
  }
  let root = match @sys.vsc_json_parse(text) {
    Some(o) => o
    _ => return None
  }
  let x = match jint(@sys.vsc_json_get(root, "x")) {
    Some(v) => v
    None => return None
  }
  let y = match jint(@sys.vsc_json_get(root, "y")) {
    Some(v) => v
    None => return None
  }
  Some((x, y))
}

///|
/// 记下窗口位置（拖动结束与关窗时调用）。
pub fn save_window_pos(serial : String, x : Int32, y : Int32) -> Unit {
  match winpos_path(serial) {
    Some(path) => {
      let _ = @sys.sys_write_text_file(
        path,
        "{\n  \"x\": \{x},\n  \"y\": \{y}\n}\n",
      )
    }
    None => ()
  }
}
