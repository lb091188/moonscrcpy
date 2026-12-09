// 映射运行时：键盘/鼠标事件 → scrcpy 触摸注入。
//
// 支持点击、滑动、捏合/放大、方向轮盘（多键组合 + 100ms 弧线滑动）、
// 鼠标滑动映射（按住键时鼠标位移实时拖动，停 50ms 后回到中心重新累计）。

fn touch_px(size : (Int32, Int32), nx : Double, ny : Double) -> (Int32, Int32) {
  let (w, h) = size
  (
    (nx.clamp(min=0.0, max=1.0) * w.to_double()).to_int(),
    (ny.clamp(min=0.0, max=1.0) * h.to_double()).to_int(),
  )
}

fn push_touch(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  action : TouchAction,
  nx : Double,
  ny : Double,
  pid : Int64,
) -> Unit {
  let (pw, ph) = size
  if pw <= 0 || ph <= 0 {
    return
  }
  let (x, y) = touch_px(size, nx, ny)
  let (pressure, buttons) = match action {
    Down => (1.0, 1)
    Move => (1.0, 1)
    Up => (0.0, 0)
  }
  q.val.push(
    msg_touch(action, pid, x, y, pw, ph, pressure, buttons),
  )
}

fn tap(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  nx : Double,
  ny : Double,
  pid : Int64,
) -> Unit {
  push_touch(q, size, Down, nx, ny, pid)
  push_touch(q, size, Move, nx, ny, pid)
  push_touch(q, size, Up, nx, ny, pid)
}

fn pid_of(idx : Int32) -> Int64 {
  (100000 + idx * 10).to_int64()
}

// ---------- 方向轮盘 ----------

///|
/// 一个轮盘的运行时状态：方向位、当前向量（角度 + 长度）、插值区间。
struct SteerRun {
  mut down : Bool
  mut dirs : Int32 // 1 左 / 2 右 / 4 上 / 8 下
  mut ang : Double // 当前角度（度）
  mut len : Double // 当前长度（0..1）
  mut from_ang : Double
  mut from_len : Double
  mut to_ang : Double
  mut to_len : Double
  mut start_ms : Int64
  mut animating : Bool
}

let g_steer : Ref[Array[SteerRun?]] = Ref([])

fn steer_slot(i : Int32) -> SteerRun {
  while g_steer.val.length() <= i {
    g_steer.val.push(None)
  }
  match g_steer.val[i] {
    Some(r) => r
    None => {
      let r : SteerRun = {
        down: false,
        dirs: 0,
        ang: 0.0,
        len: 0.0,
        from_ang: 0.0,
        from_len: 0.0,
        to_ang: 0.0,
        to_len: 0.0,
        start_ms: 0L,
        animating: false,
      }
      g_steer.val[i] = Some(r)
      r
    }
  }
}

fn dir_angle(dirs : Int32) -> Double {
  let l = (dirs & 1) != 0
  let r = (dirs & 2) != 0
  let u = (dirs & 4) != 0
  let d = (dirs & 8) != 0
  match (l, r, u, d) {
    (true, false, false, false) => 180.0
    (false, true, false, false) => 0.0
    (false, false, true, false) => 270.0
    (false, false, false, true) => 90.0
    (true, false, false, true) => 135.0
    (false, true, false, true) => 45.0
    (true, false, true, false) => 225.0
    (false, true, true, false) => 315.0
    _ => 0.0
  }
}

fn lerp_angle(a : Double, b : Double, t : Double) -> Double {
  let mut d = b - a
  while d > 180.0 {
    d = d - 360.0
  }
  while d < -180.0 {
    d = d + 360.0
  }
  a + d * t
}

fn steer_pos(n : KNode, ang : Double, len : Double) -> (Double, Double) {
  let rad = ang * 3.141592653589793 / 180.0
  let r = @math.cos(rad) * len * n.offset
  let s = @math.sin(rad) * len * n.offset
  ((n.x + r).clamp(min=0.0, max=1.0), (n.y + s).clamp(min=0.0, max=1.0))
}

fn steer_set_dir(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  i : Int32,
  n : KNode,
  dirs : Int32,
) -> Unit {
  let r = steer_slot(i)
  let was = r.down
  r.dirs = dirs
  if !was {
    r.down = true
    r.ang = 0.0
    r.len = 0.0
    push_touch(q, size, Down, n.x, n.y, pid_of(i))
  }
  r.from_ang = r.ang
  r.from_len = r.len
  r.to_ang = dir_angle(dirs)
  r.to_len = if dirs == 0 { 0.0 } else { 1.0 }
  r.start_ms = @win.now_ms()
  r.animating = true
}

///|
/// 每帧推进轮盘动画；设备窗收到新帧时调用。
pub fn map_tick(q : Ref[Array[Bytes]], size : (Int32, Int32)) -> Unit {
  let now = @win.now_ms()
  let m = g_map.val
  for i in 0..<g_steer.val.length() {
    match g_steer.val[i] {
      Some(r) => {
        if r.down && r.animating {
          let idx = i
          if idx < m.nodes.length() {
            let n = m.nodes[idx]
            let dur = if n.duration > 0 { n.duration.to_double() } else { 100.0 }
            let t = ((now - r.start_ms).to_double() / dur).clamp(
              min=0.0,
              max=1.0,
            )
            r.ang = lerp_angle(r.from_ang, r.to_ang, t)
            r.len = r.from_len + (r.to_len - r.from_len) * t
            let (px, py) = steer_pos(n, r.ang, r.len)
            push_touch(q, size, Move, px, py, pid_of(i))
            if t >= 1.0 {
              if r.dirs == 0 {
                push_touch(q, size, Up, px, py, pid_of(i))
                r.down = false
                g_steer.val[i] = None
              } else {
                r.animating = false
              }
            }
          }
        }
      }
      None => ()
    }
  }
}

// ---------- 鼠标滑动映射 ----------

struct MouseRun {
  mut active : Bool
  mut accum_x : Double
  mut accum_y : Double
  mut last_ms : Int64
  mut px : Double
  mut py : Double
}

let g_mouse_runs : Ref[Array[MouseRun?]] = Ref([])

fn mouse_slot(i : Int32) -> MouseRun {
  while g_mouse_runs.val.length() <= i {
    g_mouse_runs.val.push(None)
  }
  match g_mouse_runs.val[i] {
    Some(r) => r
    None => {
      let r : MouseRun = {
        active: false,
        accum_x: 0.0,
        accum_y: 0.0,
        last_ms: 0L,
        px: 0.5,
        py: 0.5,
      }
      g_mouse_runs.val[i] = Some(r)
      r
    }
  }
}

fn mouse_activate(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  i : Int32,
  n : KNode,
) -> Unit {
  let r = mouse_slot(i)
  r.active = true
  r.accum_x = 0.0
  r.accum_y = 0.0
  r.last_ms = @win.now_ms()
  r.px = n.x
  r.py = n.y
  push_touch(q, size, Down, n.x, n.y, pid_of(i))
}

fn mouse_deactivate(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  i : Int32,
) -> Unit {
  let r = mouse_slot(i)
  if r.active {
    push_touch(q, size, Move, r.px, r.py, pid_of(i))
    push_touch(q, size, Up, r.px, r.py, pid_of(i))
    r.active = false
  }
}

///|
/// 是否有鼠标滑动映射处于激活态。
pub fn mouse_move_active() -> Bool {
  for r in g_mouse_runs.val {
    match r {
      Some(run) if run.active => return true
      _ => ()
    }
  }
  false
}

///|
/// 鼠标移动（归一化位移）：推进所有激活的鼠标滑动映射。
pub fn map_pointer_move(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  dx : Double,
  dy : Double,
) -> Bool {
  let m = g_map.val
  let now = @win.now_ms()
  let mut any = false
  for i in 0..<g_mouse_runs.val.length() {
    match g_mouse_runs.val[i] {
      Some(r) =>
        if r.active && i < m.nodes.length() {
          let n = m.nodes[i]
          // 停手超过 resetDelay：重新从中心累计
          if now - r.last_ms > n.reset_delay.to_int64() {
            r.accum_x = 0.0
            r.accum_y = 0.0
          }
          r.accum_x = r.accum_x + dx
          r.accum_y = r.accum_y + dy
          r.px = (n.x + r.accum_x * n.speed_x * 0.01).clamp(
            min=0.0,
            max=1.0,
          )
          r.py = (n.y + r.accum_y * n.speed_y * 0.01).clamp(
            min=0.0,
            max=1.0,
          )
          r.last_ms = now
          push_touch(q, size, Move, r.px, r.py, pid_of(i))
          any = true
        }
      None => ()
    }
  }
  any
}

// ---------- 捏合 / 放大 ----------

fn pinch_targets(n : KNode) -> ((Double, Double), (Double, Double)) {
  let mx = (n.start_x + n.end_x) / 2.0
  let my = (n.start_y + n.end_y) / 2.0
  let f = match n.ktype {
    Pinch => 0.45
    _ => 1.55
  }
  (
    (
      (mx + (n.start_x - mx) * f).clamp(min=0.0, max=1.0),
      (my + (n.start_y - my) * f).clamp(min=0.0, max=1.0),
    ),
    (
      (mx + (n.end_x - mx) * f).clamp(min=0.0, max=1.0),
      (my + (n.end_y - my) * f).clamp(min=0.0, max=1.0),
    ),
  )
}

///|
/// 键盘事件 → 映射动作。返回 true 表示已消费。
pub fn map_key_event(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  ev : @widget.KeyEvent,
) -> Bool {
  let m = g_map.val
  if m.switch_key.matches(ev.keysym) {
    if ev.press {
      g_map_on.val = !g_map_on.val
      g_status.set(if g_map_on.val { "映射已开启" } else { "映射已关闭" })
      @widget.invalidate()
    }
    return true
  }
  if !g_map_on.val {
    return false
  }
  let mut handled = false
  for i = 0; i < m.nodes.length(); i = i + 1 {
    let n = m.nodes[i]
    let pid = pid_of(i)
    match n.ktype {
      Click =>
        if n.key.matches(ev.keysym) {
          if ev.press {
            push_touch(q, size, Down, n.x, n.y, pid)
          } else {
            push_touch(q, size, Up, n.x, n.y, pid)
          }
          handled = true
        }
      ClickTwice =>
        if n.key.matches(ev.keysym) {
          tap(q, size, n.x, n.y, pid)
          handled = true
        }
      ClickMulti =>
        if n.key.matches(ev.keysym) && ev.press {
          for c in n.clicks {
            let (_, cx, cy) = c
            tap(q, size, cx, cy, pid)
          }
          handled = true
        }
      Drag =>
        if n.key.matches(ev.keysym) {
          if ev.press {
            push_touch(q, size, Down, n.start_x, n.start_y, pid)
          } else {
            push_touch(q, size, Move, n.end_x, n.end_y, pid)
            push_touch(q, size, Up, n.end_x, n.end_y, pid)
          }
          handled = true
        }
      Pinch | Zoom =>
        if n.key.matches(ev.keysym) {
          let ((sx, sy), (ex, ey)) = pinch_targets(n)
          let pid2 = pid + 1L
          if ev.press {
            push_touch(q, size, Down, n.start_x, n.start_y, pid)
            push_touch(q, size, Down, n.end_x, n.end_y, pid2)
            push_touch(q, size, Move, sx, sy, pid)
            push_touch(q, size, Move, ex, ey, pid2)
          } else {
            push_touch(q, size, Move, sx, sy, pid)
            push_touch(q, size, Move, ex, ey, pid2)
            push_touch(q, size, Up, sx, sy, pid)
            push_touch(q, size, Up, ex, ey, pid2)
          }
          handled = true
        }
      MouseMove =>
        if n.key.matches(ev.keysym) {
          if ev.press {
            mouse_activate(q, size, i, n)
          } else {
            mouse_deactivate(q, size, i)
          }
          handled = true
        }
      SteerWheel => {
        let mut bit = 0
        if n.left_key.matches(ev.keysym) {
          bit = 1
        } else if n.right_key.matches(ev.keysym) {
          bit = 2
        } else if n.up_key.matches(ev.keysym) {
          bit = 4
        } else if n.down_key.matches(ev.keysym) {
          bit = 8
        }
        if bit > 0 {
          let r = steer_slot(i)
          let dirs = if ev.press { r.dirs | bit } else { r.dirs & (15 - bit) }
          steer_set_dir(q, size, i, n, dirs)
          handled = true
        }
      }
    }
  }
  handled
}

///|
/// 鼠标按键事件 → 鼠标滑动映射的按下/抬起（键名为 Mouse_Left 等）。
pub fn map_pointer_button(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  button : Int32,
  press : Bool,
) -> Bool {
  if !g_map_on.val {
    return false
  }
  let m = g_map.val
  let mut handled = false
  for i = 0; i < m.nodes.length(); i = i + 1 {
    let n = m.nodes[i]
    match n.ktype {
      MouseMove =>
        if n.key.matches_mouse(button) {
          if press {
            mouse_activate(q, size, i, n)
          } else {
            mouse_deactivate(q, size, i)
          }
          handled = true
        }
      _ => ()
    }
  }
  handled
}

// ---------- 鼠标视角（全局 mouseMoveMap） ----------

let g_view_last : Ref[(Double, Double)?] = Ref(None)

///|
pub fn view_drag_start(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
) -> Unit {
  let m = g_map.val
  if !m.has_mouse {
    return
  }
  g_view_last.val = Some((0.0, 0.0))
  push_touch(q, size, Down, m.mm_x, m.mm_y, -1L)
}

///|
pub fn view_drag_move(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  dx : Double,
  dy : Double,
) -> Unit {
  let m = g_map.val
  match g_view_last.val {
    Some((ax, ay)) => {
      let nx = (ax + dx).clamp(min=-0.4, max=0.4)
      let ny = (ay + dy).clamp(min=-0.4, max=0.4)
      g_view_last.val = Some((nx, ny))
      let px = (m.mm_x + nx * m.speed_x * 0.01).clamp(min=0.0, max=1.0)
      let py = (m.mm_y + ny * m.speed_y * 0.01).clamp(min=0.0, max=1.0)
      push_touch(q, size, Move, px, py, -1L)
    }
    None => ()
  }
}

///|
pub fn view_drag_end(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
) -> Unit {
  match g_view_last.val {
    Some((ax, ay)) => {
      let m = g_map.val
      let px = (m.mm_x + ax * m.speed_x * 0.01).clamp(min=0.0, max=1.0)
      let py = (m.mm_y + ay * m.speed_y * 0.01).clamp(min=0.0, max=1.0)
      push_touch(q, size, Up, px, py, -1L)
      g_view_last.val = None
    }
    None => ()
  }
}
