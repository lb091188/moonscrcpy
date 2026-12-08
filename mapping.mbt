// 运行时映射：键盘事件 → 触摸注入（QtScrcpy keymap 语义的常用子集）。
// 队列与画面尺寸都由调用方（设备窗）传入，多窗各自独立。

///|
/// 方向盘每节点当前方向：0 无 / 1 左 / 2 右 / 3 上 / 4 下。
let g_steer_dir : Ref[Array[Int32]] = Ref([])

fn touch_px(size : (Int32, Int32), nx : Double, ny : Double) -> (Int32, Int32) {
  let (vw, vh) = size
  let x = (nx * vw.to_double()).to_int().clamp(
    min=0,
    max=if vw > 0 { vw - 1 } else { 0 },
  )
  let y = (ny * vh.to_double()).to_int().clamp(
    min=0,
    max=if vh > 0 { vh - 1 } else { 0 },
  )
  (x, y)
}

fn push_touch(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  action : TouchAction,
  nx : Double,
  ny : Double,
  pid : Int64,
) -> Unit {
  let (vw, vh) = size
  if vw <= 0 || vh <= 0 {
    return
  }
  let (x, y) = touch_px(size, nx, ny)
  let (pressure, buttons) = match action {
    Down => (1.0, 1)
    Move => (1.0, 1)
    Up => (0.0, 0)
  }
  q.val.push(msg_touch(action, pid, x, y, vw, vh, pressure, buttons))
}

fn tap(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  nx : Double,
  ny : Double,
  pid : Int64,
) -> Unit {
  push_touch(q, size, Down, nx, ny, pid)
  push_touch(q, size, Up, nx, ny, pid)
}

fn pid_of(idx : Int32) -> Int64 {
  -100L - idx.to_int64()
}

fn steer_dirs() -> Array[Int32] {
  let n = g_map.val.nodes.length()
  if g_steer_dir.val.length() != n {
    g_steer_dir.val = Array::make(n, 0)
  }
  g_steer_dir.val
}

fn steer_target(n : KNode, dir : Int32) -> (Double, Double) {
  match dir {
    1 => (n.x - n.off_l, n.y)
    2 => (n.x + n.off_r, n.y)
    3 => (n.x, n.y - n.off_u)
    _ => (n.x, n.y + n.off_d)
  }
}

fn steer_keys(n : KNode, dir : Int32) -> String {
  match dir {
    1 => n.left_key
    2 => n.right_key
    3 => n.up_key
    _ => n.down_key
  }
}

fn steer_press(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  idx : Int32,
  dir : Int32,
) -> Unit {
  let n = g_map.val.nodes[idx]
  let dirs = steer_dirs()
  let (tx, ty) = steer_target(n, dir)
  if dirs[idx] == 0 {
    push_touch(q, size, Down, n.x, n.y, pid_of(idx))
  }
  push_touch(q, size, Move, tx, ty, pid_of(idx))
  dirs[idx] = dir
}

fn steer_release(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  idx : Int32,
) -> Unit {
  let n = g_map.val.nodes[idx]
  let dirs = steer_dirs()
  if dirs[idx] == 0 {
    return
  }
  push_touch(q, size, Move, n.x, n.y, pid_of(idx))
  push_touch(q, size, Up, n.x, n.y, pid_of(idx))
  dirs[idx] = 0
}

///|
/// 键盘事件 → 映射动作。返回 true 表示已消费。
pub fn map_key_event(
  q : Ref[Array[Bytes]],
  size : (Int32, Int32),
  ev : @widget.KeyEvent,
) -> Bool {
  let m = g_map.val
  if keysym_matches(m.switch_key, ev.keysym) {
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
        if keysym_matches(n.key, ev.keysym) {
          if ev.press {
            push_touch(q, size, Down, n.x, n.y, pid)
          } else {
            push_touch(q, size, Up, n.x, n.y, pid)
          }
          handled = true
        }
      ClickTwice =>
        if keysym_matches(n.key, ev.keysym) {
          tap(q, size, n.x, n.y, pid)
          handled = true
        }
      ClickMulti =>
        if keysym_matches(n.key, ev.keysym) && ev.press {
          for c in n.clicks {
            let (_, cx, cy) = c
            tap(q, size, cx, cy, pid)
          }
          handled = true
        }
      Drag =>
        if keysym_matches(n.key, ev.keysym) {
          if ev.press {
            push_touch(q, size, Down, n.start_x, n.start_y, pid)
          } else {
            push_touch(q, size, Move, n.end_x, n.end_y, pid)
            push_touch(q, size, Up, n.end_x, n.end_y, pid)
          }
          handled = true
        }
      SteerWheel => {
        let mut dir = 0
        for d = 1; d <= 4; d = d + 1 {
          if keysym_matches(steer_keys(n, d), ev.keysym) {
            dir = d
          }
        }
        if dir > 0 {
          if ev.press {
            steer_press(q, size, i, dir)
          } else {
            steer_release(q, size, i)
          }
          handled = true
        }
      }
    }
  }
  handled
}

// ---------- 鼠标视角（mouseMoveMap） ----------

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
