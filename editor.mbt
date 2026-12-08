// 映射编辑器：画布叠加层（拖点 / 方向盘手柄）+ 右侧属性面板 + json 导入导出。

///|
/// 叠加层上可拖的锚点类型。
pub(all) enum Anchor {
  APos
  AStart
  AEnd
  ALeft
  ARight
  AUp
  ADown
}

///|
/// 正在拖的锚点。
pub let g_drag : Ref[(Int32, Anchor)?] = Ref(None)

///|
/// 当前选中的节点下标（-1 未选）。
pub fn selected_index() -> Int32 {
  let m = g_map.val
  if m.selected >= 0 && m.selected < m.nodes.length() {
    m.selected
  } else {
    -1
  }
}

// ---------- 坐标换算 ----------

///|
/// 相对坐标 → 画布本地像素。
pub fn norm_to_canvas(
  rect : (Double, Double, Double, Double),
  nx : Double,
  ny : Double,
) -> (Double, Double) {
  let (ox, oy, dw, dh) = rect
  (ox + nx * dw, oy + ny * dh)
}

///|
/// 画布本地像素 → 相对坐标（0~1 夹紧）。
pub fn canvas_to_norm(
  rect : (Double, Double, Double, Double),
  x : Double,
  y : Double,
) -> (Double, Double) {
  let (ox, oy, dw, dh) = rect
  if dw <= 0.0 || dh <= 0.0 {
    return (0.5, 0.5)
  }
  let nx = ((x - ox) / dw).clamp(min=0.0, max=1.0)
  let ny = ((y - oy) / dh).clamp(min=0.0, max=1.0)
  (nx, ny)
}

// ---------- 绘制 ----------

fn draw_mark(
  p : @render.Painter,
  x : Double,
  y : Double,
  color : String,
  label : String,
) -> Unit {
  p.set_fill_color(color)
  p.arc(x, y, 6.0, 0.0, 6.28318)
  p.fill()
  p.set_stroke_color("#FFFFFF")
  p.set_line_width(1.5)
  p.arc(x, y, 6.0, 0.0, 6.28318)
  p.stroke()
  if label != "" {
    p.flush()
    let _ = @text.draw_box_at(
      p,
      x + 8.0,
      y - 9.0,
      90.0,
      18.0,
      label,
      @text.Font::new("", 12.0),
      color,
      align=@text.Start,
      valign=@text.Center,
      wrap=false,
    )
  }
}

fn draw_handle(p : @render.Painter, x : Double, y : Double, color : String) -> Unit {
  p.set_fill_color(color)
  p.fill_rect(x - 4.0, y - 4.0, 8.0, 8.0)
  p.set_stroke_color("#FFFFFF")
  p.set_line_width(1.0)
  p.stroke_rect(x - 4.0, y - 4.0, 8.0, 8.0)
}

///|
/// 在画布上画所有映射节点（编辑态或映射开启时都画，便于对照）。
pub fn draw_map_overlay(
  p : @render.Painter,
  rect : (Double, Double, Double, Double),
) -> Unit {
  let m = g_map.val
  if m.nodes.length() == 0 && !m.has_mouse {
    return
  }
  let sel = m.selected
  if m.has_mouse {
    let (x, y) = norm_to_canvas(rect, m.mm_x, m.mm_y)
    draw_mark(p, x, y, "#4B8BE8", "鼠标视角")
  }
  for i = 0; i < m.nodes.length(); i = i + 1 {
    let n = m.nodes[i]
    let active = i == sel
    let color = if active { "#E8B34B" } else { "#3AA76D" }
    match n.ktype {
      Click | ClickTwice | ClickMulti => {
        let (x, y) = norm_to_canvas(rect, n.x, n.y)
        let label = if n.key != "" { n.key } else { n.ktype.name() }
        draw_mark(p, x, y, color, label)
      }
      Drag => {
        let (sx, sy) = norm_to_canvas(rect, n.start_x, n.start_y)
        let (ex, ey) = norm_to_canvas(rect, n.end_x, n.end_y)
        p.set_stroke_color(color)
        p.set_line_width(if active { 2.0 } else { 1.0 })
        p.begin_path()
        p.move_to(sx, sy)
        p.line_to(ex, ey)
        p.stroke()
        draw_handle(p, sx, sy, "#3AA76D")
        draw_handle(p, ex, ey, "#E5534B")
        draw_mark(p, sx, sy, color, n.key)
      }
      SteerWheel => {
        let (cx, cy) = norm_to_canvas(rect, n.x, n.y)
        let (lx, ly) = norm_to_canvas(rect, n.x - n.off_l, n.y)
        let (rx, ry) = norm_to_canvas(rect, n.x + n.off_r, n.y)
        let (ux, uy) = norm_to_canvas(rect, n.x, n.y - n.off_u)
        let (dx, dy) = norm_to_canvas(rect, n.x, n.y + n.off_d)
        p.set_stroke_color(color)
        p.set_line_width(1.0)
        p.begin_path()
        p.move_to(lx, ly)
        p.line_to(rx, ry)
        p.move_to(ux, uy)
        p.line_to(dx, dy)
        p.stroke()
        draw_mark(p, cx, cy, color, "WASD")
        draw_handle(p, lx, ly, "#4B8BE8")
        draw_handle(p, rx, ry, "#4B8BE8")
        draw_handle(p, ux, uy, "#4B8BE8")
        draw_handle(p, dx, dy, "#4B8BE8")
      }
    }
  }
  p.flush()
}

// ---------- 命中与拖动 ----------

fn anchors_of(n : KNode) -> Array[(Anchor, Double, Double)] {
  let out : Array[(Anchor, Double, Double)] = []
  match n.ktype {
    Click | ClickTwice | ClickMulti => out.push((APos, n.x, n.y))
    Drag => {
      out.push((AStart, n.start_x, n.start_y))
      out.push((AEnd, n.end_x, n.end_y))
    }
    SteerWheel => {
      out.push((APos, n.x, n.y))
      out.push((ALeft, n.x - n.off_l, n.y))
      out.push((ARight, n.x + n.off_r, n.y))
      out.push((AUp, n.x, n.y - n.off_u))
      out.push((ADown, n.x, n.y + n.off_d))
    }
  }
  out
}

fn hit_anchor(
  rect : (Double, Double, Double, Double),
  x : Double,
  y : Double,
) -> (Int32, Anchor)? {
  let m = g_map.val
  let mut best : (Int32, Anchor)? = None
  let mut best_d = 14.0
  for i = 0; i < m.nodes.length(); i = i + 1 {
    for a in anchors_of(m.nodes[i]) {
      let (part, nx, ny) = a
      let (cx, cy) = norm_to_canvas(rect, nx, ny)
      let d = ((cx - x) * (cx - x) + (cy - y) * (cy - y)).sqrt()
      if d < best_d {
        best_d = d
        best = Some((i, part))
      }
    }
  }
  // 鼠标视角起点也可拖
  if m.has_mouse {
    let (cx, cy) = norm_to_canvas(rect, m.mm_x, m.mm_y)
    let d = ((cx - x) * (cx - x) + (cy - y) * (cy - y)).sqrt()
    if d < best_d {
      best = Some((-1, APos))
    }
  }
  best
}

///|
/// 编辑态指针处理；返回 true 表示已消费（不再注入触摸）。
pub fn editor_pointer(
  rect : (Double, Double, Double, Double),
  ev : @widget.PointerEvent,
) -> Bool {
  match ev.kind {
    @widget.PointerKind::Down =>
      match hit_anchor(rect, ev.x, ev.y) {
        Some((idx, part)) => {
          g_drag.val = Some((idx, part))
          if idx >= 0 {
            select_node(idx)
          } else {
            g_map.val.selected = -1
            sync_panel()
          }
          @widget.invalidate()
          true
        }
        None => {
          // 空白处按下：取消选中
          g_map.val.selected = -1
          sync_panel()
          @widget.invalidate()
          false
        }
      }
    @widget.PointerKind::Move =>
      match g_drag.val {
        Some((idx, part)) => {
          let (nx, ny) = canvas_to_norm(rect, ev.x, ev.y)
          apply_drag(idx, part, nx, ny)
          @widget.invalidate()
          true
        }
        None => false
      }
    _ => {
      let had = g_drag.val is Some(_)
      g_drag.val = None
      had
    }
  }
}

fn apply_drag(idx : Int32, part : Anchor, nx : Double, ny : Double) -> Unit {
  let m = g_map.val
  if idx < 0 {
    m.mm_x = nx
    m.mm_y = ny
    sync_panel()
    return
  }
  if idx >= m.nodes.length() {
    return
  }
  let n = m.nodes[idx]
  match part {
    APos => {
      n.x = nx
      n.y = ny
    }
    AStart => {
      n.start_x = nx
      n.start_y = ny
    }
    AEnd => {
      n.end_x = nx
      n.end_y = ny
    }
    ALeft => {
      n.x = nx + n.off_l
      n.y = ny
    }
    ARight => {
      n.off_r = (nx - n.x).clamp(min=0.01, max=0.9)
    }
    AUp => {
      n.off_u = (ny - n.y).abs().clamp(min=0.01, max=0.9)
    }
    ADown => {
      n.off_d = (ny - n.y).clamp(min=0.01, max=0.9)
    }
  }
  sync_panel()
}

// ---------- 面板绑定 ----------

///|
let s_type : @base.Store[String] = @base.Store::new("KMT_CLICK")

///|
let s_key : @base.Store[String] = @base.Store::new("")

///|
let s_comment : @base.Store[String] = @base.Store::new("")

///|
let s_x : @base.Store[String] = @base.Store::new("0.5")

///|
let s_y : @base.Store[String] = @base.Store::new("0.5")

///|
let s_sx : @base.Store[String] = @base.Store::new("0.5")

///|
let s_sy : @base.Store[String] = @base.Store::new("0.6")

///|
let s_ex : @base.Store[String] = @base.Store::new("0.5")

///|
let s_ey : @base.Store[String] = @base.Store::new("0.4")

///|
let s_ol : @base.Store[String] = @base.Store::new("0.06")

///|
let s_or : @base.Store[String] = @base.Store::new("0.06")

///|
let s_ou : @base.Store[String] = @base.Store::new("0.06")

///|
let s_od : @base.Store[String] = @base.Store::new("0.06")

///|
let s_lk : @base.Store[String] = @base.Store::new("Key_A")

///|
let s_rk : @base.Store[String] = @base.Store::new("Key_D")

///|
let s_uk : @base.Store[String] = @base.Store::new("Key_W")

///|
let s_dk : @base.Store[String] = @base.Store::new("Key_S")

///|
let s_switch : @base.Store[String] = @base.Store::new("Key_Tab")

///|
let s_mmx : @base.Store[String] = @base.Store::new("0.5")

///|
let s_mmy : @base.Store[String] = @base.Store::new("0.5")

///|
let s_msx : @base.Store[String] = @base.Store::new("3.25")

///|
let s_msy : @base.Store[String] = @base.Store::new("1.25")

///|
let s_mouse : @base.Store[Bool] = @base.Store::new(false)

fn pf(s : String) -> Double {
  @str.parse_double(s) catch {
    _ => 0.0
  }
}

///|
/// 选中节点 → 面板控件。
pub fn select_node(idx : Int32) -> Unit {
  let m = g_map.val
  m.selected = idx
  sync_panel()
}

///|
/// 模型 → 面板 store（选中变化、拖动后调用）。
pub fn sync_panel() -> Unit {
  let m = g_map.val
  s_switch.set(m.switch_key)
  s_mmx.set("\{m.mm_x}")
  s_mmy.set("\{m.mm_y}")
  s_msx.set("\{m.speed_x}")
  s_msy.set("\{m.speed_y}")
  s_mouse.set(m.has_mouse)
  let idx = selected_index()
  if idx < 0 {
    s_type.set("KMT_CLICK")
    s_key.set("")
    s_comment.set("")
    return
  }
  let n = m.nodes[idx]
  s_type.set(n.ktype.name())
  s_key.set(n.key)
  s_comment.set(n.comment)
  s_x.set("\{n.x}")
  s_y.set("\{n.y}")
  s_sx.set("\{n.start_x}")
  s_sy.set("\{n.start_y}")
  s_ex.set("\{n.end_x}")
  s_ey.set("\{n.end_y}")
  s_ol.set("\{n.off_l}")
  s_or.set("\{n.off_r}")
  s_ou.set("\{n.off_u}")
  s_od.set("\{n.off_d}")
  s_lk.set(n.left_key)
  s_rk.set(n.right_key)
  s_uk.set(n.up_key)
  s_dk.set(n.down_key)
}

///|
/// 面板 → 模型（任一输入变化时调用）。
pub fn apply_panel() -> Unit {
  let m = g_map.val
  m.switch_key = s_switch.get()
  m.mm_x = pf(s_mmx.get())
  m.mm_y = pf(s_mmy.get())
  m.speed_x = pf(s_msx.get())
  m.speed_y = pf(s_msy.get())
  m.has_mouse = s_mouse.get()
  let idx = selected_index()
  if idx < 0 {
    return
  }
  let n = m.nodes[idx]
  n.ktype = KType::of_name(s_type.get())
  n.key = s_key.get()
  n.comment = s_comment.get()
  n.x = pf(s_x.get())
  n.y = pf(s_y.get())
  n.start_x = pf(s_sx.get())
  n.start_y = pf(s_sy.get())
  n.end_x = pf(s_ex.get())
  n.end_y = pf(s_ey.get())
  n.off_l = pf(s_ol.get())
  n.off_r = pf(s_or.get())
  n.off_u = pf(s_ou.get())
  n.off_d = pf(s_od.get())
  n.left_key = s_lk.get()
  n.right_key = s_rk.get()
  n.up_key = s_uk.get()
  n.down_key = s_dk.get()
}

// ---------- 节点增删 / 导入导出 ----------

///|
pub fn add_node() -> Unit {
  let m = g_map.val
  let n = KNode::new(Click, "Key_1")
  m.nodes.push(n)
  select_node(m.nodes.length() - 1)
}

///|
pub fn delete_selected() -> Unit {
  let m = g_map.val
  let idx = selected_index()
  if idx < 0 {
    return
  }
  let _ = m.nodes.remove(idx)
  m.selected = if m.nodes.length() == 0 { -1 } else if idx >= m.nodes.length() {
    m.nodes.length() - 1
  } else {
    idx
  }
  sync_panel()
}

///|
/// 打开 json 选择框；返回路径。
fn pick_json(open : Bool, default_name : String) -> String? {
  let dlg = if open {
    @sys.FileDialog::new_open()
  } else {
    @sys.FileDialog::new_save()
  }
  dlg.set_filters("QtScrcpy 映射:json|所有文件:*")
  if !open {
    dlg.set_filename(default_name)
    // 导出默认落到 QtScrcpy 的 keymap 目录，省得每次翻路径
    dlg.set_folder("/home/lkyh/soft/QtScrcpy/usr/share/keymap")
  }
  let parent = match g_host.val {
    Some(h) => h.wid().to_int64()
    None => 0L
  }
  let ok = dlg.run_for_window(parent)
  let path = dlg.get_result()
  dlg.destroy()
  if ok && path != "" {
    Some(path)
  } else {
    None
  }
}

///|
/// 导入 json 到编辑器。
pub fn import_keymap() -> Unit {
  match pick_json(true, "") {
    Some(path) => {
      match @sys.sys_read_text_file(path) {
        Some(text) =>
          match KeyMap::parse(text) {
            Some(m) => {
              g_map.val = m
              sync_panel()
              g_status.set("已导入 \{path}")
              @widget.invalidate()
            }
            None => g_status.set("json 解析失败：\{path}")
          }
        None => g_status.set("读文件失败：\{path}")
      }
    }
    None => ()
  }
}

///|
/// 导出到 json（默认落到 QtScrcpy 的 keymap 目录）。
pub fn export_keymap() -> Unit {
  let m = g_map.val
  let text = m.to_json()
  let default_dir = "/home/lkyh/soft/QtScrcpy/usr/share/keymap"
  match pick_json(false, "custom.json") {
    Some(path) => {
      let _ = default_dir
      if @sys.sys_write_text_file(path, text) {
        g_status.set("已导出 \{path}")
      } else {
        g_status.set("写文件失败：\{path}")
      }
    }
    None => ()
  }
}

// ---------- 属性面板 ----------

fn on_edit() -> Unit {
  apply_panel()
  @widget.invalidate()
}

fn num_row(label : String, store : @base.Store[String]) -> @widget.Node {
  @ui.row(
    [
      @ui.text(label, font_size=12.0),
      @ui.input(store, width=90.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
    ],
    column_gap=6.0,
    align_items=@yoga.AlignItems::Center,
  )
}

fn key_row(label : String, store : @base.Store[String]) -> @widget.Node {
  @ui.row(
    [
      @ui.text(label, font_size=12.0),
      @ui.input(store, width=90.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
    ],
    column_gap=6.0,
    align_items=@yoga.AlignItems::Center,
  )
}

///|
/// 右侧属性面板（固定结构，选中变化时同步 store）。
pub fn map_panel() -> @widget.Node {
  let types = [
    "KMT_CLICK", "KMT_CLICK_TWICE", "KMT_CLICK_MULTI", "KMT_DRAG",
    "KMT_STEER_WHEEL",
  ]
  let body = @ui.col(
    [
      @ui.text("映射设置", font_size=14.0, weight=@text.Bold),
      key_row("切换键", s_switch),
      @ui.row(
        [
          @ui.checkbox("鼠标视角", s_mouse, font_size=12.0),
        ],
        column_gap=6.0,
      ),
      num_row("起点 x", s_mmx),
      num_row("起点 y", s_mmy),
      num_row("灵敏度 x", s_msx),
      num_row("灵敏度 y", s_msy),
      @ui.divider(),
      @ui.text("选中节点", font_size=14.0, weight=@text.Bold),
      @ui.row(
        [
          @ui.text("类型", font_size=12.0),
          @ui.select(types, s_type, width=150.0, on_change=fn(
            _s,
          ) { on_edit() }),
        ],
        column_gap=6.0,
        align_items=@yoga.AlignItems::Center,
      ),
      key_row("按键", s_key),
      key_row("注释", s_comment),
      num_row("pos x", s_x),
      num_row("pos y", s_y),
      @ui.divider(),
      @ui.text("方向盘 / 拖拽", font_size=13.0),
      num_row("左偏移", s_ol),
      num_row("右偏移", s_or),
      num_row("上偏移", s_ou),
      num_row("下偏移", s_od),
      key_row("左键", s_lk),
      key_row("右键", s_rk),
      key_row("上键", s_uk),
      key_row("下键", s_dk),
      @ui.divider(),
      @ui.text("拖拽映射", font_size=13.0),
      num_row("起点 x", s_sx),
      num_row("起点 y", s_sy),
      num_row("终点 x", s_ex),
      num_row("终点 y", s_ey),
      @ui.divider(),
      @ui.button("删除选中节点", variant=@ui.Danger, on_click=fn() {
        delete_selected()
        @widget.invalidate()
      }),
    ],
    row_gap=6.0,
    width=280.0,
  )
  @ui.scroll_view([body], @ui.ScrollState::new(), width=296.0, height=600.0)
}
