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
/// 表单代际：选中/新增/删除/换类型时 +1，重建左列表与右表单。
pub let g_form_gen : @base.Store[Int32] = @base.Store::new(0)

///|
/// 坐标拾取状态：节点下标 + 锚点。
pub let g_pick_pos : Ref[(Int32, Anchor)?] = Ref(None)

///|
/// 按键拾取状态：节点下标 + 字段名（key/left/right/up/down）。
pub let g_pick_key : Ref[(Int32, String)?] = Ref(None)

///|
/// 从类型库拖向画面时的预览：类型 + 指针窗口坐标。
pub let g_new_drag : Ref[(KType, Double, Double)?] = Ref(None)

///|
/// 全局快捷键拾取：switch / view / overlay / editor。
pub let g_pick_global : Ref[String?] = Ref(None)

///|
/// 写入全局快捷键。
pub fn set_global_key(field : String, bind : KeyBind) -> Unit {
  let m = g_map.val
  match field {
    "switch" => m.switch_key = bind
    "view" => m.view_key = bind
    "overlay" => m.overlay_key = bind
    "editor" => m.editor_key = bind
    _ => ()
  }
  sync_panel()
  @widget.invalidate()
}

///|
/// 编辑器的布尔 Store 改动后写回模型（只绑一次）。
pub fn bind_editor_stores() -> Unit {
  s_mouse.subscribe(fn(_v) {
    apply_panel()
    @widget.invalidate()
  })
}

fn bump_form() -> Unit {
  g_form_gen.set(g_form_gen.get() + 1)
}

fn set_node_key(idx : Int32, field : String, bind : KeyBind) -> Unit {
  let m = g_map.val
  if idx < 0 || idx >= m.nodes.length() {
    return
  }
  let n = m.nodes[idx]
  match field {
    "key" => n.key = bind
    "left" => n.left_key = bind
    "right" => n.right_key = bind
    "up" => n.up_key = bind
    "down" => n.down_key = bind
    _ => ()
  }
  sync_panel()
  @widget.invalidate()
}

///|
/// 在画面中心加一个映射并选中。
pub fn add_mapping(ktype : KType) -> Unit {
  let (key, comment) = match ktype {
    Click => (KeyBind::key(49), "按键点击")
    Drag => (KeyBind::key(50), "滑动")
    Pinch => (KeyBind::key(51), "捏合")
    Zoom => (KeyBind::key(52), "放大")
    SteerWheel => (KeyBind::key(53), "方向轮盘")
    MouseMove => (KeyBind::key(118), "鼠标滑动")
    _ => (KeyBind::key(49), "映射")
  }
  let n = KNode::new(ktype, key)
  n.comment = comment
  match ktype {
    SteerWheel => {
      n.off_l = 0.12
      n.off_r = 0.12
      n.off_u = 0.12
      n.off_d = 0.12
    }
    _ => ()
  }
  g_map.val.nodes.push(n)
  select_node(g_map.val.nodes.length() - 1)
  bump_form()
}

///|
/// 在画面相对坐标处添加映射（类型库拖进画面）。
pub fn add_mapping_at(ktype : KType, nx : Double, ny : Double) -> Unit {
  add_mapping(ktype)
  let idx = selected_index()
  if idx < 0 {
    return
  }
  let n = g_map.val.nodes[idx]
  match ktype {
    Click | MouseMove => {
      n.x = nx
      n.y = ny
    }
    Drag => {
      n.start_x = nx
      n.start_y = (ny - 0.08).clamp(min=0.0, max=1.0)
      n.end_x = nx
      n.end_y = (ny + 0.08).clamp(min=0.0, max=1.0)
    }
    Pinch | Zoom => {
      n.start_x = (nx - 0.1).clamp(min=0.0, max=1.0)
      n.start_y = ny
      n.end_x = (nx + 0.1).clamp(min=0.0, max=1.0)
      n.end_y = ny
    }
    SteerWheel => {
      n.x = nx
      n.y = ny
    }
    _ => {
      n.x = nx
      n.y = ny
    }
  }
  sync_panel()
  bump_form()
}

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
/// 映射遮罩：默认 30% 白底；选中再叠 10% 黑底，让图形在亮画面上仍清晰。
fn mask_circle(
  p : @render.Painter,
  x : Double,
  y : Double,
  r : Double,
  active : Bool,
) -> Unit {
  p.set_fill_color("#FFFFFF4D")
  p.arc(x, y, r, 0.0, 6.28318)
  p.fill()
  if active {
    p.set_fill_color("#0000001A")
    p.arc(x, y, r, 0.0, 6.28318)
    p.fill()
  }
}

///|
/// 在画布上画所有映射节点与遮罩（编辑态或映射开启时都画）。
pub fn draw_map_overlay(
  p : @render.Painter,
  rect : (Double, Double, Double, Double),
) -> Unit {
  let m = g_map.val
  let (_, _, dw, dh) = rect
  if m.nodes.length() == 0 && !m.has_mouse {
    return
  }
  let sel = m.selected
  if m.has_mouse {
    let (x, y) = norm_to_canvas(rect, m.mm_x, m.mm_y)
    mask_circle(p, x, y, 22.0, false)
    draw_mark(p, x, y, "#4B8BE8", "鼠标视角")
  }
  for i = 0; i < m.nodes.length(); i = i + 1 {
    let n = m.nodes[i]
    let active = i == sel
    let color = if active { "#E8B34B" } else { "#3AA76D" }
    match n.ktype {
      Click | ClickTwice | ClickMulti => {
        let (x, y) = norm_to_canvas(rect, n.x, n.y)
        mask_circle(p, x, y, 24.0, active)
        draw_mark(p, x, y, color, keybind_text(n.key))
      }
      Drag => {
        let (sx, sy) = norm_to_canvas(rect, n.start_x, n.start_y)
        let (ex, ey) = norm_to_canvas(rect, n.end_x, n.end_y)
        p.set_stroke_color("#FFFFFF4D")
        p.set_line_width(30.0)
        p.begin_path()
        p.move_to(sx, sy)
        p.line_to(ex, ey)
        p.stroke()
        mask_circle(p, sx, sy, 16.0, active)
        mask_circle(p, ex, ey, 16.0, active)
        p.set_stroke_color(color)
        p.set_line_width(if active { 2.0 } else { 1.0 })
        p.begin_path()
        p.move_to(sx, sy)
        p.line_to(ex, ey)
        p.stroke()
        draw_handle(p, sx, sy, "#3AA76D")
        draw_handle(p, ex, ey, "#E5534B")
        draw_mark(p, sx, sy, color, keybind_text(n.key))
      }
      Pinch | Zoom => {
        let (sx, sy) = norm_to_canvas(rect, n.start_x, n.start_y)
        let (ex, ey) = norm_to_canvas(rect, n.end_x, n.end_y)
        let c = match n.ktype {
          Pinch => "#E5534B"
          _ => "#3AA76D"
        }
        p.set_stroke_color("#FFFFFF4D")
        p.set_line_width(26.0)
        p.begin_path()
        p.move_to(sx, sy)
        p.line_to(ex, ey)
        p.stroke()
        mask_circle(p, sx, sy, 18.0, active)
        mask_circle(p, ex, ey, 18.0, active)
        p.set_stroke_color(c)
        p.set_line_width(if active { 2.0 } else { 1.0 })
        p.begin_path()
        p.move_to(sx, sy)
        p.line_to(ex, ey)
        p.stroke()
        draw_handle(p, sx, sy, "#E5534B")
        draw_handle(p, ex, ey, "#E5534B")
        draw_mark(p, sx, sy, c, keybind_text(n.key))
      }
      MouseMove => {
        let (x, y) = norm_to_canvas(rect, n.x, n.y)
        mask_circle(p, x, y, 24.0, active)
        draw_mark(p, x, y, color, keybind_text(n.key))
      }
      SteerWheel => {
        let (cx, cy) = norm_to_canvas(rect, n.x, n.y)
        let (lx, ly) = norm_to_canvas(rect, n.x - n.off_l, n.y)
        let (rx, ry) = norm_to_canvas(rect, n.x + n.off_r, n.y)
        let (ux, uy) = norm_to_canvas(rect, n.x, n.y - n.off_u)
        let (dx, dy) = norm_to_canvas(rect, n.x, n.y + n.off_d)
        let rr = n.off_l * dw.min(dh) + 20.0
        mask_circle(p, cx, cy, rr, active)
        p.set_stroke_color(color)
        p.set_line_width(1.0)
        p.begin_path()
        p.move_to(lx, ly)
        p.line_to(rx, ry)
        p.move_to(ux, uy)
        p.line_to(dx, dy)
        p.stroke()
        draw_mark(p, cx, cy, color, "轮盘")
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
    Pinch | Zoom => {
      out.push((AStart, n.start_x, n.start_y))
      out.push((AEnd, n.end_x, n.end_y))
    }
    MouseMove => out.push((APos, n.x, n.y))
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

fn dist_point_seg(
  px : Double,
  py : Double,
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
) -> Double {
  let dx = bx - ax
  let dy = by - ay
  let l2 = dx * dx + dy * dy
  if l2 <= 0.0001 {
    return ((px - ax) * (px - ax) + (py - ay) * (py - ay)).sqrt()
  }
  let t = (((px - ax) * dx + (py - ay) * dy) / l2).clamp(min=0.0, max=1.0)
  let cx = ax + t * dx
  let cy = ay + t * dy
  ((px - cx) * (px - cx) + (py - cy) * (py - cy)).sqrt()
}

///|
/// 点击遮罩区域命中节点（不要求点在锚点上）。
fn hit_node(
  rect : (Double, Double, Double, Double),
  x : Double,
  y : Double,
) -> Int32? {
  let m = g_map.val
  for i = 0; i < m.nodes.length(); i = i + 1 {
    let n = m.nodes[i]
    let hit = match n.ktype {
      Click | ClickTwice | ClickMulti | MouseMove | SteerWheel => {
        let (cx, cy) = norm_to_canvas(rect, n.x, n.y)
        ((cx - x) * (cx - x) + (cy - y) * (cy - y)).sqrt() <= 30.0
      }
      Drag | Pinch | Zoom => {
        let (sx, sy) = norm_to_canvas(rect, n.start_x, n.start_y)
        let (ex, ey) = norm_to_canvas(rect, n.end_x, n.end_y)
        dist_point_seg(x, y, sx, sy, ex, ey) <= 26.0
      }
    }
    if hit {
      return Some(i)
    }
  }
  None
}

///|
/// 编辑态指针处理；返回 true 表示已消费（不再注入触摸）。
pub fn editor_pointer(
  rect : (Double, Double, Double, Double),
  ev : @widget.PointerEvent,
) -> Bool {
  // 坐标拾取：下一次画面左键记录位置，右键/画面外取消
  match g_pick_pos.val {
    Some((idx, anchor)) =>
      match ev.kind {
        @widget.PointerKind::Down => {
          if ev.button == 3 {
            g_pick_pos.val = None
            g_status.set("已取消拾取")
          } else {
            let (ox, oy, dw, dh) = rect
            let inside = ev.x >= ox && ev.y >= oy && ev.x <= ox + dw && ev.y <= oy + dh
            if inside {
              let (nx, ny) = canvas_to_norm(rect, ev.x, ev.y)
              apply_drag(idx, anchor, nx, ny)
            }
            g_pick_pos.val = None
          }
          @widget.invalidate()
          true
        }
        _ => true
      }
    None => match ev.kind {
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
        None =>
          match hit_node(rect, ev.x, ev.y) {
            Some(idx) => {
              select_node(idx)
              g_drag.val = None
              @widget.invalidate()
              true
            }
            None => {
              // 空白处按下：取消选中
              g_map.val.selected = -1
              sync_panel()
              bump_form()
              @widget.invalidate()
              false
            }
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
let s_switch : @base.Store[String] = @base.Store::new("Tab")

///|
let s_view : @base.Store[String] = @base.Store::new("鼠标中键")

///|
let s_ovk : @base.Store[String] = @base.Store::new("F1")

///|
let s_edk : @base.Store[String] = @base.Store::new("F2")

///|
let s_x2 : @base.Store[String] = @base.Store::new("0.25")

///|
let s_y2 : @base.Store[String] = @base.Store::new("0.5")

///|
let s_off : @base.Store[String] = @base.Store::new("0.12")

///|
let s_dur : @base.Store[String] = @base.Store::new("100")

///|
let s_speedx : @base.Store[String] = @base.Store::new("3.25")

///|
let s_speedy : @base.Store[String] = @base.Store::new("1.25")

///|
let s_reset : @base.Store[String] = @base.Store::new("50")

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
  let old = m.selected
  m.selected = idx
  sync_panel()
  if old != idx {
    bump_form()
  }
}

///|
/// 两位小数的百分比文本（0.50 形态）。
pub fn fmt2(d : Double) -> String {
  let v = (d * 100.0).to_int()
  let i = v / 100
  let f = v % 100
  if f == 0 {
    i.to_string() + ".00"
  } else if f < 10 {
    i.to_string() + ".0" + f.to_string()
  } else {
    i.to_string() + "." + f.to_string()
  }
}

///|
/// 模型 → 面板 store（选中变化、拖动后调用）。
pub fn sync_panel() -> Unit {
  let m = g_map.val
  s_switch.set(keybind_text(m.switch_key))
  s_view.set(keybind_text(m.view_key))
  s_ovk.set(keybind_text(m.overlay_key))
  s_edk.set(keybind_text(m.editor_key))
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
  s_key.set(keybind_text(n.key))
  s_comment.set(n.comment)
  s_x.set(fmt2(n.x))
  s_y.set(fmt2(n.y))
  s_sx.set(fmt2(n.start_x))
  s_sy.set(fmt2(n.start_y))
  s_ex.set(fmt2(n.end_x))
  s_ey.set(fmt2(n.end_y))
  s_x2.set(fmt2(n.x2))
  s_y2.set(fmt2(n.y2))
  s_ol.set(fmt2(n.off_l))
  s_or.set(fmt2(n.off_r))
  s_ou.set(fmt2(n.off_u))
  s_od.set(fmt2(n.off_d))
  s_off.set(fmt2(n.off_l))
  s_dur.set(n.duration.to_string())
  s_speedx.set(fmt2(n.speed_x))
  s_speedy.set(fmt2(n.speed_y))
  s_reset.set(n.reset_delay.to_string())
  s_lk.set(keybind_text(n.left_key))
  s_rk.set(keybind_text(n.right_key))
  s_uk.set(keybind_text(n.up_key))
  s_dk.set(keybind_text(n.down_key))
}

///|
/// 面板 → 模型（任一输入变化时调用）。
pub fn apply_panel() -> Unit {
  let m = g_map.val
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
  n.x2 = pf(s_x2.get())
  n.y2 = pf(s_y2.get())
  n.off_l = pf(s_off.get())
  n.off_r = n.off_l
  n.off_u = n.off_l
  n.off_d = n.off_l
  let dv = @str.parse_int(s_dur.get()) catch { _ => 100 }
  n.duration = if dv > 0 { dv } else { 100 }
  n.speed_x = pf(s_speedx.get())
  n.speed_y = pf(s_speedy.get())
  let rv = @str.parse_int(s_reset.get()) catch { _ => 50 }
  n.reset_delay = if rv > 0 { rv } else { 50 }
}

// ---------- 节点增删 / 导入导出 ----------

///|
pub fn add_node() -> Unit {
  add_mapping(Click)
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
  bump_form()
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
              bump_form()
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

fn global_key_row(
  label : String,
  store : @base.Store[String],
  field : String,
) -> @widget.Node {
  form_row(
    label,
    @ui.row(
      [
        @ui.bind_label(store, fn(v) { v }, font_size=12.0),
        @ui.button(
          "拾取",
          variant=@ui.Text,
          font_size=11.0,
          min_width=44.0,
          handle=fn(w : @widget.Widget) {
            w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
              if ev.press && ev.keysym > 0 {
                set_global_key(field, KeyBind::key(ev.keysym))
                g_pick_global.val = None
                bump_form()
              }
              true
            })
          },
          on_click=fn() {
            g_pick_global.val = Some(field)
            g_status.set("按一个键或鼠标键…")
            @widget.invalidate()
          },
        ),
      ],
      column_gap=4.0,
      align_items=@yoga.AlignItems::Center,
    ),
  )
}

///|
/// 编辑工作台左栏：快捷键、类型库。
pub fn type_panel(w : DevWin) -> @widget.Node {
  let body = @ui.col(
    [
      @ui.text("快捷键", font_size=14.0, weight=@text.Bold),
      global_key_row("映射开关", s_switch, "switch"),
      global_key_row("鼠标视角", s_view, "view"),
      global_key_row("显示遮罩", s_ovk, "overlay"),
      global_key_row("打开编辑", s_edk, "editor"),
      @ui.checkbox("鼠标视角可用", s_mouse, font_size=12.0),
      @ui.divider(),
      @ui.text("映射类型", font_size=14.0, weight=@text.Bold),
      @ui.text(
        "点一下加到画面中心，映射图形可在画面里拖动",
        font_size=11.0,
        color="#8A93A6",
        wrap=true,
      ),
      type_item(w, "按键点击", Click),
      type_item(w, "滑动", Drag),
      type_item(w, "捏合", Pinch),
      type_item(w, "放大", Zoom),
      type_item(w, "方向轮盘", SteerWheel),
      type_item(w, "鼠标滑动", MouseMove),
    ],
    row_gap=4.0,
    padding=10.0,
  )
  @ui.col(
    [
      @ui.scroll_view(
        [body],
        @ui.ScrollState::new(),
        handle=fn(node) {
          node.node.set_flex_grow(1.0)
          node.node.set_min_height(@yoga.fixed(0.0))
          node.node.set_width(@yoga.percent(100.0))
        },
      ),
    ],
    width=176.0,
    background_color="#1B1F27",
    handle=fn(node) {
      node.node.set_flex_shrink(0.0)
      node.node.set_height(@yoga.percent(100.0))
    },
  )
}

fn type_item(w : DevWin, label : String, ktype : KType) -> @widget.Node {
  @ui.button(label, variant=@ui.Soft, handle=fn(btn : @widget.Widget) {
    btn.on_pointer = Some(fn(
      self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => {
          g_new_drag.val = Some((ktype, self.rect.x + ev.x, self.rect.y + ev.y))
          @widget.invalidate()
          true
        }
        @widget.PointerKind::Move =>
          match g_new_drag.val {
            Some(_) => {
              g_new_drag.val = Some(
                (ktype, self.rect.x + ev.x, self.rect.y + ev.y),
              )
              @widget.invalidate()
              true
            }
            None => false
          }
        _ =>
          match g_new_drag.val {
            Some((_, sx, sy)) => {
              g_new_drag.val = None
              let mut placed = false
              match w.edit_canvas_w.val {
                Some(c) => {
                  let inside = sx >= c.rect.x &&
                    sx <= c.rect.x + c.rect.w &&
                    sy >= c.rect.y &&
                    sy <= c.rect.y + c.rect.h
                  if inside {
                    let (ox, oy, dw, dh) = w.edit_rect.val
                    if dw > 0.0 && dh > 0.0 {
                      let nx = ((sx - (c.rect.x + ox)) / dw).clamp(
                        min=0.0,
                        max=1.0,
                      )
                      let ny = ((sy - (c.rect.y + oy)) / dh).clamp(
                        min=0.0,
                        max=1.0,
                      )
                      add_mapping_at(ktype, nx, ny)
                      placed = true
                    }
                  }
                }
                None => ()
              }
              if !placed {
                add_mapping(ktype)
              }
              @widget.invalidate()
              true
            }
            None => false
          }
      }
    })
  })
}

fn form_row(label : String, ctl : @widget.Node) -> @widget.Node {
  @ui.row(
    [
      @ui.text(label, font_size=12.0, wrap=false),
      ctl,
    ],
    column_gap=6.0,
    align_items=@yoga.AlignItems::Center,
  )
}

fn text_field(label : String, store : @base.Store[String]) -> @widget.Node {
  form_row(
    label,
    @ui.input(store, width=150.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
  )
}

fn key_field(
  label : String,
  store : @base.Store[String],
  idx : Int32,
  field : String,
) -> @widget.Node {
  form_row(
    label,
    @ui.row(
      [
        @ui.bind_label(store, fn(v) { v }, font_size=12.0),
        @ui.button(
          "拾取",
          variant=@ui.Text,
          font_size=11.0,
          min_width=44.0,
          handle=fn(w : @widget.Widget) {
            w.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
              if ev.press && ev.keysym > 0 {
                set_node_key(idx, field, KeyBind::key(ev.keysym))
                g_pick_key.val = None
                bump_form()
              }
              true
            })
          },
          on_click=fn() {
            g_pick_key.val = Some((idx, field))
            g_status.set("请按一个键，或点画面记录鼠标键")
            @widget.invalidate()
          },
        ),
      ],
      column_gap=4.0,
      align_items=@yoga.AlignItems::Center,
    ),
  )
}

fn coord_field(
  label : String,
  sx : @base.Store[String],
  sy : @base.Store[String],
  idx : Int32,
  anchor : Anchor,
) -> @widget.Node {
  form_row(
    label,
    @ui.row(
      [
        @ui.input(sx, width=54.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
        @ui.input(sy, width=54.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
        @ui.button("拾取", variant=@ui.Text, font_size=11.0, min_width=44.0, on_click=fn() {
          g_pick_pos.val = Some((idx, anchor))
          g_status.set("点画面取坐标，右键或点画面外取消")
          @widget.invalidate()
        }),
      ],
      column_gap=4.0,
      align_items=@yoga.AlignItems::Center,
    ),
  )
}

///|
/// 编辑工作台右栏：按选中节点类型显示参数表单。
pub fn node_form() -> @widget.Node {
  let idx = selected_index()
  if idx < 0 {
    return @ui.col(
      [
        @ui.text("键鼠映射", font_size=14.0, weight=@text.Bold),
        @ui.text(
          "左侧点类型添加映射，选中后可在这里改参数",
          font_size=12.0,
          color="#8A93A6",
          wrap=true,
        ),
      ],
      row_gap=8.0,
      padding=10.0,
      width=260.0,
      background_color="#1B1F27",
    )
  }
  let n = g_map.val.nodes[idx]
  let rows : Array[@widget.Node] = [
    @ui.text("\{idx + 1}. \{n.ktype.name()}", font_size=14.0, weight=@text.Bold),
    text_field("名称", s_comment),
  ]
  match n.ktype {
    Click => {
      rows.push(key_field("按键", s_key, idx, "key"))
      rows.push(coord_field("坐标", s_x, s_y, idx, APos))
    }
    Drag => {
      rows.push(key_field("按键", s_key, idx, "key"))
      rows.push(coord_field("起点", s_sx, s_sy, idx, AStart))
      rows.push(coord_field("终点", s_ex, s_ey, idx, AEnd))
    }
    Pinch | Zoom => {
      rows.push(key_field("按键", s_key, idx, "key"))
      rows.push(coord_field("点1", s_sx, s_sy, idx, AStart))
      rows.push(coord_field("点2", s_ex, s_ey, idx, AEnd))
      rows.push(
        @ui.text(
          match n.ktype {
            Pinch => "捏合：两点相向滑动"
            _ => "放大：两点反向滑动"
          },
          font_size=11.0,
          color="#8A93A6",
          wrap=true,
        ),
      )
    }
    SteerWheel => {
      rows.push(coord_field("中心", s_x, s_y, idx, APos))
      rows.push(key_field("上", s_uk, idx, "up"))
      rows.push(key_field("下", s_dk, idx, "down"))
      rows.push(key_field("左", s_lk, idx, "left"))
      rows.push(key_field("右", s_rk, idx, "right"))
      rows.push(
        form_row(
          "滑出距离",
          @ui.input(s_off, width=90.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
        ),
      )
      rows.push(
        form_row(
          "时长 ms",
          @ui.input(s_dur, width=90.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
        ),
      )
    }
    MouseMove => {
      rows.push(key_field("按键", s_key, idx, "key"))
      rows.push(coord_field("中心", s_x, s_y, idx, APos))
      rows.push(
        form_row(
          "灵敏度 x",
          @ui.input(s_speedx, width=90.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
        ),
      )
      rows.push(
        form_row(
          "灵敏度 y",
          @ui.input(s_speedy, width=90.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
        ),
      )
      rows.push(
        form_row(
          "重置 ms",
          @ui.input(s_reset, width=90.0, font_size=12.0, on_change=fn(_s) { on_edit() }),
        ),
      )
    }
    _ => {
      rows.push(key_field("按键", s_key, idx, "key"))
      rows.push(coord_field("坐标", s_x, s_y, idx, APos))
    }
  }
  rows.push(@ui.divider())
  rows.push(
    @ui.button("删除这个映射", variant=@ui.Danger, on_click=fn() {
      delete_selected()
      @widget.invalidate()
    }),
  )
  @ui.col(
    [
      @ui.scroll_view(
        [@ui.col(rows, row_gap=6.0, padding=10.0)],
        @ui.ScrollState::new(),
        handle=fn(node) {
          node.node.set_flex_grow(1.0)
          node.node.set_min_height(@yoga.fixed(0.0))
        },
      ),
    ],
    width=260.0,
    background_color="#1B1F27",
    handle=fn(node) {
      node.node.set_flex_shrink(0.0)
      node.node.set_height(@yoga.percent(100.0))
    },
  )
}
