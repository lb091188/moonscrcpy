// 设备设置：每台设备一份，落在 $HOME/.config/MoonScrcpy/devices/<序列号>.json。
//
// 字段对齐 scrcpy 3.3.3 的服务端参数；只收录当前管线真正支持的项
// （audio/control 必须固定关闭/开启，否则投屏与触摸会断）。

///|
/// 一台设备的连接设置（直接映射成 scrcpy-server 的 key=value 参数）。
pub(all) struct DevSettings {
  mut max_size : Int32 // 视频边长上限，0 = 原始分辨率
  mut bit_rate_mbps : Int32 // 视频码率（Mbps）
  mut max_fps : Int32 // 帧率上限，0 = 不限
  mut video_codec : String // h264 / h265 / av1
  mut show_touches : Bool
  mut stay_awake : Bool
  mut turn_screen_off : Bool
  mut power_on : Bool
}

///|
pub fn DevSettings::new() -> DevSettings {
  {
    max_size: 800,
    bit_rate_mbps: 8,
    max_fps: 0,
    video_codec: "h264",
    show_touches: false,
    stay_awake: false,
    turn_screen_off: false,
    power_on: false,
  }
}

///|
/// 拼成 scrcpy-server 的参数串（不含 log_level 等固定项）。
pub fn DevSettings::server_args(self : DevSettings) -> String {
  let b = StringBuilder()
  b.write_string("max_size=\{self.max_size}")
  if self.bit_rate_mbps > 0 {
    b.write_string(" video_bit_rate=\{self.bit_rate_mbps * 1000000}")
  }
  if self.max_fps > 0 {
    b.write_string(" max_fps=\{self.max_fps}")
  }
  b.write_string(" video_codec=\{self.video_codec}")
  if self.show_touches {
    b.write_string(" show_touches=true")
  }
  if self.stay_awake {
    b.write_string(" stay_awake=true")
  }
  if self.turn_screen_off {
    b.write_string(" turn_screen_off=true")
  }
  if self.power_on {
    b.write_string(" power_on=true")
  }
  b.to_string()
}

// ---------- 表单绑定（只服务当前选中设备） ----------

///|
pub let g_set_max_size : @base.Store[Int32] = @base.Store::new(800)

///|
pub let g_set_bitrate : @base.Store[Int32] = @base.Store::new(8)

///|
pub let g_set_fps : @base.Store[Int32] = @base.Store::new(0)

///|
pub let g_set_codec : @base.Store[String] = @base.Store::new("h264")

///|
pub let g_set_show_touches : @base.Store[Bool] = @base.Store::new(false)

///|
pub let g_set_stay_awake : @base.Store[Bool] = @base.Store::new(false)

///|
pub let g_set_turn_off : @base.Store[Bool] = @base.Store::new(false)

///|
pub let g_set_power_on : @base.Store[Bool] = @base.Store::new(false)

///|
/// 加载设置期间置位，避免程序化 set 触发回写。
let g_loading : Ref[Bool] = Ref(false)

///|
/// 配置目录（首次用时创建）。
pub fn config_dir() -> String? {
  match @sys.sys_getenv("HOME") {
    Some(home) if home.length() > 0 => {
      let dir = home + "/.config/MoonScrcpy"
      let _ = @sys.sys_make_dirs(dir + "/devices")
      Some(dir)
    }
    _ => None
  }
}

///|
/// 序列号当文件名：冒号、斜杠等替换成下划线。
fn file_of_serial(serial : String) -> String {
  let b = StringBuilder()
  for ch in serial {
    match ch {
      ':' | '/' | '\\' => b.write_char('_')
      _ => b.write_char(ch)
    }
  }
  b.to_string()
}

fn settings_path(serial : String) -> String? {
  match config_dir() {
    Some(dir) => Some(dir + "/devices/" + file_of_serial(serial) + ".json")
    None => None
  }
}

fn jint(v : @sys.VscJson?) -> Int32? {
  match @sys.vsc_json_int64(v) {
    Some(n) => Some(n.to_int())
    None => None
  }
}

///|
/// 从原始文本里读布尔：内置 JSON 解析器把 true/false 都归成 VscJBool，
/// 分不出取值，这里按 key 直接扫值（兼容手写成 1/0 的情况）。
fn raw_bool(text : String, key : String) -> Bool? {
  let needle = "\"" + key + "\""
  let i = match text.find(needle) {
    Some(i) => i
    None => return None
  }
  let n = text.length()
  let mut j = i + needle.length()
  while j < n {
    let c = text[j:j + 1]
    if c == ":" || c == " " || c == "\t" || c == "\n" || c == "\r" {
      j = j + 1
    } else {
      break
    }
  }
  if j + 4 <= n && text[j:j + 4] == "true" {
    Some(true)
  } else if j < n && text[j:j + 1] == "1" {
    Some(true)
  } else if j + 5 <= n && text[j:j + 5] == "false" {
    Some(false)
  } else if j < n && text[j:j + 1] == "0" {
    Some(false)
  } else {
    None
  }
}

///|
/// 读一台设备的设置；文件不存在或坏掉时给默认值。
pub fn load_settings(serial : String) -> DevSettings {
  let s = DevSettings::new()
  let path = match settings_path(serial) {
    Some(p) => p
    None => return s
  }
  let text = match @sys.sys_read_text_file(path) {
    Some(t) => t
    None => return s
  }
  let root = match @sys.vsc_json_parse(text) {
    Some(@sys.VscJObj(_) as o) => o
    _ => return s
  }
  let get = fn(key : String) -> @sys.VscJson? {
    @sys.vsc_json_get(root, key)
  }
  match jint(get("maxSize")) {
    Some(v) => s.max_size = v.clamp(min=0, max=8192)
    None => ()
  }
  match jint(get("videoBitRateMbps")) {
    Some(v) => s.bit_rate_mbps = v.clamp(min=1, max=200)
    None => ()
  }
  match jint(get("maxFps")) {
    Some(v) => s.max_fps = v.clamp(min=0, max=240)
    None => ()
  }
  match @sys.vsc_json_str(get("videoCodec")) {
    Some(c) =>
      if c == "h264" || c == "h265" || c == "av1" {
        s.video_codec = c
      }
    None => ()
  }
  match raw_bool(text, "showTouches") {
    Some(v) => s.show_touches = v
    None => ()
  }
  match raw_bool(text, "stayAwake") {
    Some(v) => s.stay_awake = v
    None => ()
  }
  match raw_bool(text, "turnScreenOff") {
    Some(v) => s.turn_screen_off = v
    None => ()
  }
  match raw_bool(text, "powerOn") {
    Some(v) => s.power_on = v
    None => ()
  }
  s
}

///|
pub fn DevSettings::to_json(self : DevSettings) -> String {
  "{\n" +
  "  \"maxSize\": \{self.max_size},\n" +
  "  \"videoBitRateMbps\": \{self.bit_rate_mbps},\n" +
  "  \"maxFps\": \{self.max_fps},\n" +
  "  \"videoCodec\": \"\{self.video_codec}\",\n" +
  "  \"showTouches\": \{self.show_touches},\n" +
  "  \"stayAwake\": \{self.stay_awake},\n" +
  "  \"turnScreenOff\": \{self.turn_screen_off},\n" +
  "  \"powerOn\": \{self.power_on}\n" +
  "}\n"
}

///|
pub fn save_settings(serial : String, s : DevSettings) -> Unit {
  match settings_path(serial) {
    Some(path) => {
      let _ = @sys.sys_write_text_file(path, s.to_json())
    }
    None => ()
  }
}

///|
/// 表单当前值 → DevSettings。
pub fn form_settings() -> DevSettings {
  {
    max_size: g_set_max_size.get().clamp(min=0, max=8192),
    bit_rate_mbps: g_set_bitrate.get().clamp(min=1, max=200),
    max_fps: g_set_fps.get().clamp(min=0, max=240),
    video_codec: g_set_codec.get(),
    show_touches: g_set_show_touches.get(),
    stay_awake: g_set_stay_awake.get(),
    turn_screen_off: g_set_turn_off.get(),
    power_on: g_set_power_on.get(),
  }
}

///|
/// 把文件里的设置灌进表单 Store。
pub fn load_settings_into_form(serial : String) -> Unit {
  g_loading.val = true
  let s = load_settings(serial)
  g_set_max_size.set(s.max_size)
  g_set_bitrate.set(s.bit_rate_mbps)
  g_set_fps.set(s.max_fps)
  g_set_codec.set(s.video_codec)
  g_set_show_touches.set(s.show_touches)
  g_set_stay_awake.set(s.stay_awake)
  g_set_turn_off.set(s.turn_screen_off)
  g_set_power_on.set(s.power_on)
  g_loading.val = false
}

///|
/// 表单任一改动回写当前设备文件。
pub fn save_current_settings() -> Unit {
  if g_loading.val {
    return
  }
  let serial = g_selected.get()
  if serial == "" {
    return
  }
  save_settings(serial, form_settings())
}

///|
/// 订阅所有表单 Store，改动即落盘（进程内只调一次）。
pub fn bind_settings_autosave() -> Unit {
  g_set_max_size.subscribe(fn(_v) { save_current_settings() })
  g_set_bitrate.subscribe(fn(_v) { save_current_settings() })
  g_set_fps.subscribe(fn(_v) { save_current_settings() })
  g_set_codec.subscribe(fn(_v) { save_current_settings() })
  g_set_show_touches.subscribe(fn(_v) { save_current_settings() })
  g_set_stay_awake.subscribe(fn(_v) { save_current_settings() })
  g_set_turn_off.subscribe(fn(_v) { save_current_settings() })
  g_set_power_on.subscribe(fn(_v) { save_current_settings() })
}

// ---------- 设置表单视图 ----------

fn setting_row(label : String, ctl : @widget.Node) -> @widget.Node {
  @ui.form_item(label, ctl, label_width=110.0)
}

///|
/// 开关 + 跟状态走的「开/关」文字（switch 自带的 on_text 不随状态更新）。
fn switch_with_text(state : @base.Store[Bool]) -> @widget.Node {
  @ui.row(
    [
      @ui.switch(state),
      @ui.bind_label(
        state,
        fn(v) { if v { "开" } else { "关" } },
        font_size=12.0,
        color="#8A93A6",
      ),
    ],
    column_gap=6.0,
    align_items=@yoga.AlignItems::Center,
  )
}

fn settings_form(serial : String) -> @widget.Node {
  load_settings_into_form(serial)
  let body = @ui.col(
    [
      setting_row(
        "最大分辨率",
        @ui.stepper(g_set_max_size, min=0, max=8192, step=64),
      ),
      setting_row("视频码率 Mb/s", @ui.stepper(g_set_bitrate, min=1, max=200, step=1)),
      setting_row("最高帧率", @ui.stepper(g_set_fps, min=0, max=240, step=5)),
      setting_row(
        "视频编码",
        @ui.select(["h264", "h265", "av1"], g_set_codec, width=296.0),
      ),
      setting_row("显示触摸", switch_with_text(g_set_show_touches)),
      setting_row("保持唤醒", switch_with_text(g_set_stay_awake)),
      setting_row("熄屏投屏", switch_with_text(g_set_turn_off)),
      setting_row("先开机", switch_with_text(g_set_power_on)),
      @ui.divider(),
      @ui.text("键鼠映射", font_size=14.0, weight=@text.Bold),
      setting_row("显示覆盖层", switch_with_text(g_overlay)),
      @ui.row(
        [
          @ui.button("打开映射编辑器", variant=@ui.Soft, on_click=fn() {
            open_editor_for_selected()
          }),
        ],
        column_gap=6.0,
      ),
      @ui.row(
        [
          @ui.button("导入映射", variant=@ui.Soft, on_click=fn() { import_keymap() }),
          @ui.button("导出映射", variant=@ui.Text, on_click=fn() { export_keymap() }),
          @ui.button("添加节点", variant=@ui.Text, on_click=fn() {
            add_node()
            @widget.invalidate()
          }),
          @ui.button("删除选中", variant=@ui.Danger, on_click=fn() {
            delete_selected()
            @widget.invalidate()
          }),
        ],
        column_gap=6.0,
      ),
      @ui.text(
        "0 = 原始分辨率；修改立即保存到 ~/.config/MoonScrcpy，下次连接生效",
        font_size=12.0,
        color="#8A93A6",
        wrap=true,
      ),
      @ui.text(
        "映射覆盖层在设备窗画面之上显示；编辑时拖动节点与锚点，属性在上方修改",
        font_size=12.0,
        color="#8A93A6",
        wrap=true,
      ),
    ],
    row_gap=6.0,
    padding=12.0,
  )
  @ui.scroll_view(
    [body],
    @ui.ScrollState::new(),
    handle=fn(w) {
      w.node.set_flex_grow(1.0)
      w.node.set_min_width(@yoga.fixed(0.0))
    },
  )
}

///|
/// 右侧设置面板：未选设备时显示提示。
pub fn settings_panel() -> @widget.Node {
  @widget.bind_node(g_selected.signal(), fn(serial : String) -> @widget.Node {
    if serial == "" {
      @ui.col(
        [
          @ui.text(
            "选中左侧设备后在此修改连接设置",
            font_size=13.0,
            color="#8A93A6",
          ),
        ],
        grow=1.0,
        padding=12.0,
      )
    } else {
      settings_form(serial)
    }
  })
}
