// 键鼠映射模型：与 QtScrcpy keymap json 同构的读写。
//
// json 形状见 QtScrcpy docs/KeyMapDes_zh.md：坐标是 0~1 相对值，
// keyMapNodes 元素按 KMT_* 类型带各自的专有字段。

///|
pub(all) enum KType {
  Click // KMT_CLICK
  ClickTwice // KMT_CLICK_TWICE
  ClickMulti // KMT_CLICK_MULTI
  Drag // KMT_DRAG
  SteerWheel // KMT_STEER_WHEEL
  Pinch // KMT_PINCH（自定义：双指相向）
  Zoom // KMT_ZOOM（自定义：双指反向）
  MouseMove // KMT_MOUSE_MOVE（自定义：按键按住时鼠标滑动映射）
}

///|
pub fn KType::name(self : KType) -> String {
  match self {
    Click => "KMT_CLICK"
    ClickTwice => "KMT_CLICK_TWICE"
    ClickMulti => "KMT_CLICK_MULTI"
    Drag => "KMT_DRAG"
    SteerWheel => "KMT_STEER_WHEEL"
    Pinch => "KMT_PINCH"
    Zoom => "KMT_ZOOM"
    MouseMove => "KMT_MOUSE_MOVE"
  }
}

///|
pub fn KType::of_name(s : String) -> KType {
  match s {
    "KMT_CLICK_TWICE" => ClickTwice
    "KMT_CLICK_MULTI" => ClickMulti
    "KMT_DRAG" => Drag
    "KMT_STEER_WHEEL" => SteerWheel
    "KMT_PINCH" => Pinch
    "KMT_ZOOM" => Zoom
    "KMT_MOUSE_MOVE" => MouseMove
    _ => Click
  }
}

///|
/// 一个按键绑定：native-gui 的 keysym（三平台已统一到 X11 口径），
/// 或鼠标按钮号（1 左 / 2 中 / 3 右）。
pub(all) struct KeyBind {
  code : Int32
  mouse : Bool
}

///|
pub fn KeyBind::key(code : Int32) -> KeyBind {
  { code, mouse: false }
}

///|
pub fn KeyBind::mouse(button : Int32) -> KeyBind {
  { code: button, mouse: true }
}

///|
/// 一个映射节点。不同类型只用其中一部分字段，统一放一个记录里省得
/// 每次增删节点都要重建联合类型。
pub(all) struct KNode {
  mut comment : String
  mut ktype : KType
  mut key : KeyBind
  mut x : Double // pos / centerPos
  mut y : Double
  mut start_x : Double // drag startPos
  mut start_y : Double
  mut end_x : Double
  mut end_y : Double
  mut drag_speed : Double
  mut start_delay : Int32
  mut off_l : Double
  mut off_r : Double
  mut off_u : Double
  mut off_d : Double
  mut left_key : KeyBind
  mut right_key : KeyBind
  mut up_key : KeyBind
  mut down_key : KeyBind
  mut switch_map : Bool
  mut clicks : Array[(Int32, Double, Double)] // delay(ms), x, y
  mut x2 : Double // 捏合/放大第二点
  mut y2 : Double
  mut offset : Double // 轮盘滑出距离（相对画面）
  mut duration : Int32 // 轮盘滑动时长 ms
  mut reset_delay : Int32 // 鼠标滑动重置间隔 ms
  mut speed_x : Double // 鼠标滑动灵敏度
  mut speed_y : Double
}

///|
pub fn KNode::new(ktype : KType, key : KeyBind) -> KNode {
  {
    comment: "",
    ktype,
    key,
    x: 0.5,
    y: 0.5,
    start_x: 0.5,
    start_y: 0.6,
    end_x: 0.5,
    end_y: 0.4,
    drag_speed: 1.0,
    start_delay: 0,
    off_l: 0.06,
    off_r: 0.06,
    off_u: 0.06,
    off_d: 0.06,
    left_key: KeyBind::key(97),
    right_key: KeyBind::key(100),
    up_key: KeyBind::key(119),
    down_key: KeyBind::key(115),
    switch_map: false,
    clicks: [],
    x2: 0.25,
    y2: 0.5,
    offset: 0.12,
    duration: 100,
    reset_delay: 50,
    speed_x: 3.25,
    speed_y: 1.25,
  }
}

///|
/// 整张映射表。
pub(all) struct KeyMap {
  mut switch_key : KeyBind
  mut view_key : KeyBind
  mut overlay_key : KeyBind
  mut editor_key : KeyBind
  mut mm_x : Double
  mut mm_y : Double
  mut speed_x : Double
  mut speed_y : Double
  mut has_mouse : Bool
  mut nodes : Array[KNode]
  mut selected : Int32 // -1 = 未选中
}

///|
pub fn KeyMap::empty() -> KeyMap {
  {
    switch_key: KeyBind::key(65289),
    view_key: KeyBind::mouse(2),
    overlay_key: KeyBind::key(65470),
    editor_key: KeyBind::key(65471),
    mm_x: 0.5,
    mm_y: 0.5,
    speed_x: 3.25,
    speed_y: 1.25,
    has_mouse: false,
    nodes: [],
    selected: -1,
  }
}

// ---------- 取数助手（VscJson） ----------

fn jd(v : @sys.VscJson?) -> Double {
  match v {
    Some(@sys.VscJFloat(f)) => f
    Some(@sys.VscJInt(i)) => i.to_double()
    _ => 0.0
  }
}

fn js(v : @sys.VscJson?) -> String {
  match v {
    Some(@sys.VscJStr(s)) => s
    _ => ""
  }
}

fn jb(v : @sys.VscJson?) -> Bool {
  match v {
    Some(@sys.VscJBool) => true
    _ => false
  }
}

fn obj_get(o : @sys.VscJson, k : String) -> @sys.VscJson? {
  @sys.vsc_json_get(o, k)
}

fn pos_of(v : @sys.VscJson?) -> (Double, Double) {
  match v {
    Some(@sys.VscJObj(_) as o) => (jd(obj_get(o, "x")), jd(obj_get(o, "y")))
    _ => (0.5, 0.5)
  }
}

// ---------- 解析 ----------

///|
/// 解析 QtScrcpy keymap json；语法坏或不是对象给 None。
pub fn KeyMap::parse(text : String) -> KeyMap? {
  let root = match @sys.vsc_json_parse(text) {
    Some(v) => v
    None => return None
  }
  match root {
    @sys.VscJObj(_) => ()
    _ => return None
  }
  let m = KeyMap::empty()
  m.switch_key = key_bind_of(obj_get(root, "switchKey")).unwrap_or(
    KeyBind::key(65289),
  )
  match key_bind_of(obj_get(root, "viewKey")) {
    Some(b) => m.view_key = b
    None => ()
  }
  match key_bind_of(obj_get(root, "overlayKey")) {
    Some(b) => m.overlay_key = b
    None => ()
  }
  match key_bind_of(obj_get(root, "editorKey")) {
    Some(b) => m.editor_key = b
    None => ()
  }
  match obj_get(root, "mouseMoveMap") {
    Some(@sys.VscJObj(_) as mm) => {
      m.has_mouse = true
      let (x, y) = pos_of(obj_get(mm, "startPos"))
      m.mm_x = x
      m.mm_y = y
      m.speed_x = if jd(obj_get(mm, "speedRatioX")) > 0.0 {
        jd(obj_get(mm, "speedRatioX"))
      } else {
        3.25
      }
      m.speed_y = if jd(obj_get(mm, "speedRatioY")) > 0.0 {
        jd(obj_get(mm, "speedRatioY"))
      } else {
        1.25
      }
    }
    _ => ()
  }
  match obj_get(root, "keyMapNodes") {
    Some(@sys.VscJArr(items)) =>
      for item in items {
        match item {
          @sys.VscJObj(_) => m.nodes.push(parse_node(item))
          _ => ()
        }
      }
    _ => ()
  }
  Some(m)
}

///|
/// 读按键绑定：新格式是 keysym 整数，或 `{"button": 3}`；同时兼容
/// 旧 QtScrcpy 的 "Key_W"/"Mouse_Left" 名称。
fn key_bind_of(v : @sys.VscJson?) -> KeyBind? {
  match v {
    Some(@sys.VscJInt(i)) => Some(KeyBind::key(i.to_int()))
    Some(@sys.VscJFloat(f)) => Some(KeyBind::key(f.to_int()))
    Some(@sys.VscJStr(s)) =>
      match s {
        "Mouse_Left" | "LeftButton" => Some(KeyBind::mouse(1))
        "Mouse_Middle" | "MiddleButton" => Some(KeyBind::mouse(2))
        "Mouse_Right" | "RightButton" => Some(KeyBind::mouse(3))
        _ => {
          let ks = qt_key_to_keysym(s)
          if ks > 0 {
            Some(KeyBind::key(ks))
          } else {
            None
          }
        }
      }
    Some(@sys.VscJObj(_) as o) =>
      match @sys.vsc_json_int64(obj_get(o, "button")) {
        Some(v) => Some(KeyBind::mouse(v.to_int()))
        None => None
      }
    _ => None
  }
}

fn parse_node(o : @sys.VscJson) -> KNode {
  let ktype = KType::of_name(js(obj_get(o, "type")))
  let n = KNode::new(
    ktype,
    key_bind_of(obj_get(o, "key")).unwrap_or(KeyBind::key(49)),
  )
  n.comment = js(obj_get(o, "comment"))
  n.switch_map = jb(obj_get(o, "switchMap"))
  match ktype {
    Click | ClickTwice => {
      let (x, y) = pos_of(obj_get(o, "pos"))
      n.x = x
      n.y = y
    }
    ClickMulti => {
      match obj_get(o, "clickNodes") {
        Some(@sys.VscJArr(cs)) =>
          for c in cs {
            match c {
              @sys.VscJObj(_) =>
                n.clicks.push(
                  (
                    @sys.vsc_json_int64(obj_get(c, "delay")).unwrap_or(0L).to_int(),
                    pos_of(obj_get(c, "pos")).0,
                    pos_of(obj_get(c, "pos")).1,
                  ),
                )
              _ => ()
            }
          }
        _ => ()
      }
    }
    Drag => {
      let (sx, sy) = pos_of(obj_get(o, "startPos"))
      let (ex, ey) = pos_of(obj_get(o, "endPos"))
      n.start_x = sx
      n.start_y = sy
      n.end_x = ex
      n.end_y = ey
      n.drag_speed = jd(obj_get(o, "dragSpeed"))
      if n.drag_speed <= 0.0 {
        n.drag_speed = 1.0
      }
      n.start_delay = @sys.vsc_json_int64(obj_get(o, "startDelay"))
        .unwrap_or(0L)
        .to_int()
    }
    SteerWheel => {
      let (cx, cy) = pos_of(obj_get(o, "centerPos"))
      n.x = cx
      n.y = cy
      n.off_l = jd(obj_get(o, "leftOffset"))
      n.off_r = jd(obj_get(o, "rightOffset"))
      n.off_u = jd(obj_get(o, "upOffset"))
      n.off_d = jd(obj_get(o, "downOffset"))
      match @sys.vsc_json_int64(obj_get(o, "duration")) {
        Some(v) => n.duration = v.to_int()
        None => ()
      }
      if n.duration <= 0 {
        n.duration = 100
      }
      match key_bind_of(obj_get(o, "leftKey")) {
        Some(b) => n.left_key = b
        None => ()
      }
      match key_bind_of(obj_get(o, "rightKey")) {
        Some(b) => n.right_key = b
        None => ()
      }
      match key_bind_of(obj_get(o, "upKey")) {
        Some(b) => n.up_key = b
        None => ()
      }
      match key_bind_of(obj_get(o, "downKey")) {
        Some(b) => n.down_key = b
        None => ()
      }
    }
    Pinch | Zoom => {
      let (sx, sy) = pos_of(obj_get(o, "startPos"))
      let (ex, ey) = pos_of(obj_get(o, "endPos"))
      n.start_x = sx
      n.start_y = sy
      n.end_x = ex
      n.end_y = ey
    }
    MouseMove => {
      let (cx, cy) = pos_of(obj_get(o, "pos"))
      n.x = cx
      n.y = cy
      n.speed_x = if jd(obj_get(o, "speedRatioX")) > 0.0 {
        jd(obj_get(o, "speedRatioX"))
      } else {
        3.25
      }
      n.speed_y = if jd(obj_get(o, "speedRatioY")) > 0.0 {
        jd(obj_get(o, "speedRatioY"))
      } else {
        1.25
      }
      match @sys.vsc_json_int64(obj_get(o, "resetDelay")) {
        Some(v) => n.reset_delay = v.to_int()
        None => ()
      }
      if n.reset_delay <= 0 {
        n.reset_delay = 50
      }
    }
  }
  n
}

// ---------- 序列化 ----------

fn esc(s : String) -> String {
  let b = StringBuilder()
  for ch in s {
    match ch {
      '"' => b.write_string("\\\"")
      '\\' => b.write_string("\\\\")
      '\n' => b.write_string("\\n")
      '\r' => b.write_string("\\r")
      '\t' => b.write_string("\\t")
      _ => b.write_char(ch)
    }
  }
  b.to_string()
}

fn num(d : Double) -> String {
  // 去掉多余的尾零（0.5 保持 0.5，0.123456789 原样）
  "\{d}"
}

fn bind_json(b : KeyBind) -> String {
  if b.mouse {
    "{\"button\": \{b.code}}"
  } else {
    b.code.to_string()
  }
}

fn pos_json(x : Double, y : Double) -> String {
  "{\"x\": " + num(x) + ", \"y\": " + num(y) + "}"
}

///|
/// 输出 QtScrcpy 兼容 json（4 空格缩进，键顺序与官方示例一致）。
pub fn KeyMap::to_json(self : KeyMap) -> String {
  let b = StringBuilder()
  b.write_string("{\n")
  b.write_string("    \"switchKey\": \{bind_json(self.switch_key)}")
  b.write_string(",\n    \"viewKey\": \{bind_json(self.view_key)}")
  b.write_string(",\n    \"overlayKey\": \{bind_json(self.overlay_key)}")
  b.write_string(",\n    \"editorKey\": \{bind_json(self.editor_key)}")
  if self.has_mouse {
    b.write_string(",\n    \"mouseMoveMap\": {\n")
    b.write_string("        \"startPos\": \{pos_json(self.mm_x, self.mm_y)},\n")
    b.write_string("        \"speedRatioX\": \{num(self.speed_x)},\n")
    b.write_string("        \"speedRatioY\": \{num(self.speed_y)}\n")
    b.write_string("    }")
  }
  b.write_string(",\n    \"keyMapNodes\": [")
  for i = 0; i < self.nodes.length(); i = i + 1 {
    let n = self.nodes[i]
    if i > 0 {
      b.write_string(",")
    }
    b.write_string("\n        {\n")
    b.write_string("            \"comment\": \"\{esc(n.comment)}\",\n")
    b.write_string("            \"type\": \"\{n.ktype.name()}\"")
    let sep = ",\n"
    match n.ktype {
      Click | ClickTwice => {
        b.write_string(sep + "            \"pos\": \{pos_json(n.x, n.y)}")
        b.write_string(sep + "            \"key\": \{bind_json(n.key)}")
        if n.switch_map {
          b.write_string(sep + "            \"switchMap\": true")
        }
      }
      ClickMulti => {
        b.write_string(sep + "            \"key\": \{bind_json(n.key)}")
        b.write_string(sep + "            \"clickNodes\": [")
        for j = 0; j < n.clicks.length(); j = j + 1 {
          let (delay, cx, cy) = n.clicks[j]
          if j > 0 {
            b.write_string(",")
          }
          b.write_string(
            "\n                {\"delay\": \{delay}, \"pos\": \{pos_json(cx, cy)}}",
          )
        }
        if n.clicks.length() > 0 {
          b.write_string("\n            ")
        }
        b.write_string("]")
      }
      Drag => {
        b.write_string(sep + "            \"key\": \{bind_json(n.key)}")
        b.write_string(
          sep + "            \"startPos\": \{pos_json(n.start_x, n.start_y)}",
        )
        b.write_string(
          sep + "            \"endPos\": \{pos_json(n.end_x, n.end_y)}",
        )
        b.write_string(sep + "            \"dragSpeed\": \{num(n.drag_speed)}")
        if n.start_delay > 0 {
          b.write_string(sep + "            \"startDelay\": \{n.start_delay}")
        }
      }
      SteerWheel => {
        b.write_string(sep + "            \"centerPos\": \{pos_json(n.x, n.y)}")
        b.write_string(sep + "            \"leftOffset\": \{num(n.off_l)}")
        b.write_string(sep + "            \"rightOffset\": \{num(n.off_r)}")
        b.write_string(sep + "            \"upOffset\": \{num(n.off_u)}")
        b.write_string(sep + "            \"downOffset\": \{num(n.off_d)}")
        b.write_string(sep + "            \"leftKey\": \{bind_json(n.left_key)}")
        b.write_string(sep + "            \"rightKey\": \{bind_json(n.right_key)}")
        b.write_string(sep + "            \"upKey\": \{bind_json(n.up_key)}")
        b.write_string(sep + "            \"downKey\": \{bind_json(n.down_key)}")
        b.write_string(sep + "            \"duration\": \{n.duration}")
      }
      Pinch | Zoom => {
        b.write_string(sep + "            \"key\": \{bind_json(n.key)}")
        b.write_string(
          sep + "            \"startPos\": \{pos_json(n.start_x, n.start_y)}",
        )
        b.write_string(
          sep + "            \"endPos\": \{pos_json(n.end_x, n.end_y)}",
        )
      }
      MouseMove => {
        b.write_string(sep + "            \"key\": \{bind_json(n.key)}")
        b.write_string(sep + "            \"pos\": \{pos_json(n.x, n.y)}")
        b.write_string(sep + "            \"speedRatioX\": \{num(n.speed_x)}")
        b.write_string(sep + "            \"speedRatioY\": \{num(n.speed_y)}")
        b.write_string(sep + "            \"resetDelay\": \{n.reset_delay}")
      }
    }
    b.write_string("\n        }")
  }
  if self.nodes.length() > 0 {
    b.write_string("\n    ")
  }
  b.write_string("]\n}\n")
  b.to_string()
}
