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
}

///|
pub fn KType::name(self : KType) -> String {
  match self {
    Click => "KMT_CLICK"
    ClickTwice => "KMT_CLICK_TWICE"
    ClickMulti => "KMT_CLICK_MULTI"
    Drag => "KMT_DRAG"
    SteerWheel => "KMT_STEER_WHEEL"
  }
}

///|
pub fn KType::of_name(s : String) -> KType {
  match s {
    "KMT_CLICK_TWICE" => ClickTwice
    "KMT_CLICK_MULTI" => ClickMulti
    "KMT_DRAG" => Drag
    "KMT_STEER_WHEEL" => SteerWheel
    _ => Click
  }
}

///|
/// 一个映射节点。不同类型只用其中一部分字段，统一放一个记录里省得
/// 每次增删节点都要重建联合类型。
pub(all) struct KNode {
  mut comment : String
  mut ktype : KType
  mut key : String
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
  mut left_key : String
  mut right_key : String
  mut up_key : String
  mut down_key : String
  mut switch_map : Bool
  mut clicks : Array[(Int32, Double, Double)] // delay(ms), x, y
}

///|
pub fn KNode::new(ktype : KType, key : String) -> KNode {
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
    left_key: "Key_A",
    right_key: "Key_D",
    up_key: "Key_W",
    down_key: "Key_S",
    switch_map: false,
    clicks: [],
  }
}

///|
/// 整张映射表。
pub(all) struct KeyMap {
  mut switch_key : String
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
    switch_key: "Key_Tab",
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
  m.switch_key = match @sys.vsc_json_str(obj_get(root, "switchKey")) {
    Some(s) => s
    None => "Key_Tab"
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

fn parse_node(o : @sys.VscJson) -> KNode {
  let ktype = KType::of_name(js(obj_get(o, "type")))
  let n = KNode::new(ktype, js(obj_get(o, "key")))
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
      match @sys.vsc_json_str(obj_get(o, "leftKey")) {
        Some(s) => n.left_key = s
        None => ()
      }
      match @sys.vsc_json_str(obj_get(o, "rightKey")) {
        Some(s) => n.right_key = s
        None => ()
      }
      match @sys.vsc_json_str(obj_get(o, "upKey")) {
        Some(s) => n.up_key = s
        None => ()
      }
      match @sys.vsc_json_str(obj_get(o, "downKey")) {
        Some(s) => n.down_key = s
        None => ()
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

fn pos_json(x : Double, y : Double) -> String {
  "{\"x\": " + num(x) + ", \"y\": " + num(y) + "}"
}

///|
/// 输出 QtScrcpy 兼容 json（4 空格缩进，键顺序与官方示例一致）。
pub fn KeyMap::to_json(self : KeyMap) -> String {
  let b = StringBuilder()
  b.write_string("{\n")
  b.write_string("    \"switchKey\": \"\{esc(self.switch_key)}\"")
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
        b.write_string(sep + "            \"key\": \"\{esc(n.key)}\"")
        if n.switch_map {
          b.write_string(sep + "            \"switchMap\": true")
        }
      }
      ClickMulti => {
        b.write_string(sep + "            \"key\": \"\{esc(n.key)}\"")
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
        b.write_string(sep + "            \"key\": \"\{esc(n.key)}\"")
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
        b.write_string(sep + "            \"leftKey\": \"\{esc(n.left_key)}\"")
        b.write_string(sep + "            \"rightKey\": \"\{esc(n.right_key)}\"")
        b.write_string(sep + "            \"upKey\": \"\{esc(n.up_key)}\"")
        b.write_string(sep + "            \"downKey\": \"\{esc(n.down_key)}\"")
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
