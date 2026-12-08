// 设备窗：一台设备一扇窗，独占一条投屏会话与控制队列。

///|
/// 一扇设备窗的运行时状态。
pub(all) struct DevWin {
  serial : String
  port : Int32
  host : @widget.WindowHost
  mut mirror : Mirror?
  frame : Ref[@render.Image?]
  size : Ref[(Int32, Int32)]
  rect : Ref[(Double, Double, Double, Double)]
  status : @base.Store[String]
  q : Ref[Array[Bytes]]
  mut dead : Bool
}

///|
/// 已打开的设备窗（按序列号查）。
pub fn find_win(serial : String) -> DevWin? {
  for w in g_wins.val {
    if w.serial == serial {
      return Some(w)
    }
  }
  None
}

fn alloc_port() -> Int32 {
  for p = 27183; p < 28283; p = p + 1 {
    let mut used = false
    for w in g_wins.val {
      if w.port == p {
        used = true
      }
    }
    if !used {
      return p
    }
  }
  27183
}

///|
/// 关掉一扇设备窗的会话（用户关窗或连接出错时调用）。
pub fn finish_win(w : DevWin) -> Unit {
  if w.dead {
    return
  }
  w.dead = true
  match w.mirror {
    Some(m) => m.stop()
    None => ()
  }
  w.mirror = None
  let rest : Array[DevWin] = []
  for x in g_wins.val {
    if x.serial != w.serial {
      rest.push(x)
    }
  }
  g_wins.val = rest
}

///|
/// 打开（或唤起）某台设备的投屏窗。
pub fn connect_device(serial : String) -> Unit {
  match find_win(serial) {
    Some(w) => {
      // 已连接：不重复开窗，只把已有窗口提到前面
      w.host.window().show()
      w.host.schedule_paint()
      return
    }
    None => ()
  }
  let jar = match server_jar_path() {
    Some(p) => p
    None => {
      g_status.set("找不到 scrcpy-server（assets/scrcpy-server）")
      return
    }
  }
  let main_host = match g_host.val {
    Some(h) => h
    None => return
  }
  let port = alloc_port()
  let settings = load_settings(serial)
  g_status.set("正在启动 \{serial} 的服务…")
  let err = server_start(serial, jar, port, settings)
  if err != "" {
    g_status.set(err)
    return
  }
  match main_host.open_window(1100, 820, "MoonScrcpy - \{serial}") {
    None => {
      server_stop(serial, port)
      g_status.set("开窗失败（窗数上限或平台限制）")
    }
    Some(h) => {
      let w : DevWin = {
        serial,
        port,
        host: h,
        mirror: None,
        frame: Ref(None),
        size: Ref((0, 0)),
        rect: Ref((0.0, 0.0, 0.0, 0.0)),
        status: @base.Store::new("正在连接…"),
        q: Ref([]),
        dead: false,
      }
      g_wins.val.push(w)
      h.mount([device_view(w)])
      h.on_close(fn() { finish_win(w) })
      w.mirror = Some(Mirror::start(serial, port, settings.max_size))
      let _ = h.timer(16, fn() { poll_win(w) })
      g_status.set("已打开 \{serial}")
    }
  }
}

///|
/// 设备窗每 16ms：取帧、发队列、处理断线。
fn poll_win(w : DevWin) -> Unit {
  if w.dead {
    return
  }
  match w.mirror {
    Some(m) => {
      let st = m.state()
      if st == 1 {
        if w.status.get() != "\{m.device()} 投屏中" {
          w.status.set("\{m.device()} 投屏中")
        }
        match m.frame() {
          Some((bgra, lw, lh)) => {
            w.frame.val = Some(@render.Image::from_bitmap(bgra_to_bitmap(bgra, lw, lh)))
            w.size.val = (lw, lh)
            @widget.invalidate()
          }
          None => ()
        }
        let q = w.q.val
        if q.length() > 0 {
          w.q.val = []
          for msg in q {
            m.send(msg)
          }
        }
      } else if st == -1 {
        w.status.set("投屏出错：\{m.error()}")
        finish_win(w)
        return
      } else if st == 2 {
        w.status.set("连接已断开")
        finish_win(w)
        return
      } else {
        ()
      }
    }
    None => ()
  }
  let _ = w.host.timer(16, fn() { poll_win(w) })
}

// ---------- 设备窗界面 ----------

fn w_canvas_to_video(
  w : DevWin,
  x : Double,
  y : Double,
) -> (Int32, Int32)? {
  let (ox, oy, dw, dh) = w.rect.val
  let (vw, vh) = w.size.val
  if dw <= 0.0 || dh <= 0.0 || vw <= 0 || vh <= 0 {
    return None
  }
  if x < ox || y < oy || x > ox + dw || y > oy + dh {
    return None
  }
  let px = ((x - ox) / dw * vw.to_double()).to_int()
  let py = ((y - oy) / dh * vh.to_double()).to_int()
  Some((px, py))
}

fn push_touch_event(
  w : DevWin,
  action : TouchAction,
  x : Int32,
  y : Int32,
) -> Unit {
  let (vw, vh) = w.size.val
  let (pressure, buttons) = match action {
    Down => (1.0, 1)
    Move => (1.0, 1)
    Up => (0.0, 0)
  }
  w.q.val.push(
    msg_touch(action, pointer_generic_finger, x, y, vw, vh, pressure, buttons),
  )
}

fn device_canvas(w : DevWin) -> @widget.Node {
  @widget.node_of_new(fn(node : @widget.Widget) -> @widget.Widget {
    node.node.set_height(@yoga.percent(100.0))
    node.node.set_flex_grow(1.0)
    node.focus_id = 1000 + w.port
    node.on_draw = Some(fn(
      _self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      p.set_fill_color("#16181C")
      p.fill_rect(0.0, 0.0, r.w, r.h)
      match w.frame.val {
        Some(img) => {
          let iw = img.get_width()
          let ih = img.get_height()
          if iw > 0.0 && ih > 0.0 {
            let s = if r.w / iw < r.h / ih { r.w / iw } else { r.h / ih }
            let dw = iw * s
            let dh = ih * s
            let ox = (r.w - dw) / 2.0
            let oy = (r.h - dh) / 2.0
            w.rect.val = (ox, oy, dw, dh)
            p.draw_image(img, ox, oy, dw, dh)
          }
        }
        None => {
          p.flush()
          let _ = @text.draw_box_at(
            p,
            0.0,
            r.h / 2.0 - 10.0,
            r.w,
            20.0,
            "等待画面…",
            @text.Font::new("", 14.0),
            "#8A8F98",
            align=@text.Center,
            valign=@text.Center,
            wrap=false,
          )
        }
      }
      p.flush()
      if g_edit.val || g_map_on.val {
        draw_map_overlay(p, w.rect.val)
      }
    })
    node.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      if g_edit.val {
        let _ = editor_pointer(w.rect.val, ev)
        return true
      }
      if g_map_on.val && g_map.val.has_mouse {
        match ev.kind {
          @widget.PointerKind::Down =>
            if ev.button == 3 {
              g_view_pt.val = Some((ev.x, ev.y))
              view_drag_start(w.q, w.size.val)
              return true
            }
          @widget.PointerKind::Move =>
            match g_view_pt.val {
              Some((lx, ly)) => {
                let (_, _, dw, dh) = w.rect.val
                if dw > 0.0 && dh > 0.0 {
                  view_drag_move(
                    w.q,
                    w.size.val,
                    (ev.x - lx) / dw,
                    (ev.y - ly) / dh,
                  )
                }
                g_view_pt.val = Some((ev.x, ev.y))
                return true
              }
              None => ()
            }
          _ =>
            match g_view_pt.val {
              Some(_) => {
                view_drag_end(w.q, w.size.val)
                g_view_pt.val = None
                return true
              }
              None => ()
            }
        }
      }
      match ev.kind {
        @widget.PointerKind::Down =>
          match w_canvas_to_video(w, ev.x, ev.y) {
            Some((x, y)) => {
              push_touch_event(w, Down, x, y)
              true
            }
            None => false
          }
        @widget.PointerKind::Move =>
          match w_canvas_to_video(w, ev.x, ev.y) {
            Some((x, y)) => {
              push_touch_event(w, Move, x, y)
              true
            }
            None => false
          }
        _ =>
          match w_canvas_to_video(w, ev.x, ev.y) {
            Some((x, y)) => {
              push_touch_event(w, Up, x, y)
              true
            }
            None => false
          }
      }
    })
    node.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if g_edit.val || !ev.press {
        return false
      }
      if map_key_event(w.q, w.size.val, ev) {
        return true
      }
      let code = map_keysym_to_android(ev.keysym)
      if code > 0 {
        w.q.val.push(msg_key(true, code, 0))
        true
      } else {
        false
      }
    })
    node.on_key_release = Some(fn(ev : @widget.KeyEvent) -> Bool {
      if g_edit.val {
        return false
      }
      if map_key_event(w.q, w.size.val, ev) {
        return true
      }
      let code = map_keysym_to_android(ev.keysym)
      if code > 0 {
        w.q.val.push(msg_key(false, code, 0))
        true
      } else {
        false
      }
    })
    node
  })
}

///|
/// 设备窗视图：工具栏 + 画布 + 映射面板。
pub fn device_view(w : DevWin) -> @widget.Node {
  @ui.col(
    [
      @ui.row(
        [
          @ui.button("切换编辑/投屏", variant=@ui.Soft, on_click=fn() {
            g_edit.val = !g_edit.val
            w.status.set(if g_edit.val { "编辑映射" } else { "投屏控制" })
            @widget.invalidate()
          }),
          @ui.button("导入映射", variant=@ui.Text, on_click=fn() { import_keymap() }),
          @ui.button("导出映射", variant=@ui.Text, on_click=fn() { export_keymap() }),
          @ui.button("添加节点", variant=@ui.Text, on_click=fn() {
            add_node()
            @widget.invalidate()
          }),
          @ui.button("关闭窗口", variant=@ui.Danger, on_click=fn() {
            w.host.close_window()
          }),
          @ui.bind_label(w.status, fn(s) { s }, color="#9AA3B2"),
        ],
        column_gap=8.0,
      ),
      @ui.row([device_canvas(w), map_panel()], column_gap=8.0),
    ],
    row_gap=6.0,
    padding=10.0,
  )
}
