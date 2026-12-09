// 设备窗：一台设备一扇窗，独占一条投屏会话与控制队列。
//
// 窗口形态：无边框 + 透明底，窗口本身只包投屏画面（或编辑时的左右栏），
// 按钮条是另一扇小弹窗，贴在画面靠显示器中心的一侧。这样按钮不占画面窗口
// 尺寸，窗口贴到屏幕边缘时按钮仍能完整放在屏内。

///|
/// 一扇设备窗的运行时状态。
pub(all) struct DevWin {
  serial : String
  port : Int32
  host : @widget.WindowHost
  mut mirror : Mirror?
  rect : Ref[(Double, Double, Double, Double)]
  status : @base.Store[String]
  mut dead : Bool
  /// 拖动：指针相对设备窗原点的位移 + 按钮条相对设备窗的偏移。
  drag : Ref[(Double, Double, Int32, Int32)?]
  /// 侧边按钮条（独立小窗）。
  bar : Ref[@widget.WindowHost?]
  /// 按钮条当前摆放坐标（避免每帧重复 move_to）。
  bar_pos : Ref[(Int32, Int32)?]
  /// 独立映射编辑窗。
  editor : Ref[@widget.WindowHost?]
  /// 编辑窗里画面绘制区域（相对编辑窗画布）。
  edit_rect : Ref[(Double, Double, Double, Double)]
  /// 编辑窗画布控件（拖放落点判断）。
  edit_canvas_w : Ref[@widget.Widget?]
  /// 已经适配过的窗口像素尺寸，避免每帧重复 set_size。
  fitted : Ref[(Int32, Int32)]
  /// 是否已经做过首次摆位。
  placed : Ref[Bool]
  /// 画布控件（拖放时读绝对矩形）。
  canvas_w : Ref[@widget.Widget?]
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

// ---------- 显示器与窗口位置 ----------

///|
/// 显示器矩形缓存（pos_x, pos_y, width, height），首次探测后复用。
let g_monitors : Ref[Array[(Int32, Int32, Int32, Int32)]?] = Ref(None)

fn monitors() -> Array[(Int32, Int32, Int32, Int32)] {
  match g_monitors.val {
    Some(list) => list
    None => {
      let out : Array[(Int32, Int32, Int32, Int32)] = []
      match @sys.mon_list() {
        Ok(list) =>
          for m in list {
            if m.connected && m.width > 0 && m.height > 0 {
              out.push((m.pos_x, m.pos_y, m.width, m.height))
            }
          }
        Err(_) => ()
      }
      if out.length() == 0 {
        out.push((0, 0, 1920, 1080))
      }
      g_monitors.val = Some(out)
      out
    }
  }
}

///|
/// 点所在显示器的矩形；落空时用第一个（主屏）。
fn display_at(x : Int32, y : Int32) -> (Int32, Int32, Int32, Int32) {
  let list = monitors()
  for m in list {
    let (mx, my, mw, mh) = m
    if x >= mx && x < mx + mw && y >= my && y < my + mh {
      return m
    }
  }
  list[0]
}

///|
/// 新窗默认落在主窗所在显示器：取主窗中心作为锚点。
fn anchor_point() -> (Int32, Int32) {
  match g_host.val {
    Some(h) => {
      let (ox, oy) = h.window().origin()
      let (ww, wh) = h.window().size()
      (ox + ww / 2, oy + wh / 2)
    }
    None => (0, 0)
  }
}

///|
/// 按钮列宽（逻辑像素）。
let lane_width : Int32 = 56

///|
/// 按视频尺寸把窗口收成「画面 + 按钮列」；首次恢复上次位置，没有记录就
/// 居中到主窗所在显示器并让按钮列靠该显示器中心那侧。
fn fit_window(w : DevWin) -> Unit {
  let (vw, vh) = win_size(w)
  if vw <= 0 || vh <= 0 {
    return
  }
  let (ax, ay) = anchor_point()
  let (dx, dy, dw, dh) = display_at(ax, ay)
  let max_w = dw.to_double() * 0.9
  let max_h = dh.to_double() * 0.9
  let sx = max_w / vw.to_double()
  let sy = max_h / vh.to_double()
  let mut s = if sx < sy { sx } else { sy }
  if s > 1.0 {
    s = 1.0
  }
  let ww = (vw.to_double() * s).to_int()
  let wh = (vh.to_double() * s).to_int()
  if ww < 160 || wh < 160 {
    return
  }
  if ww != w.fitted.val.0 || wh != w.fitted.val.1 {
    w.fitted.val = (ww, wh)
    w.host.window().set_size_pixels(ww, wh)
  }
  if !w.placed.val {
    w.placed.val = true
    let mut px = 0
    let mut py = 0
    let mut restored = false
    match load_window_pos(w.serial) {
      Some((x, y)) => {
        // 记录位置的窗口中心必须还落在某台显示器上，否则当作失效
        let (mx, my, mw, mh) = display_at(x + ww / 2, y + wh / 2)
        let cx = x + ww / 2
        let cy = y + wh / 2
        if cx >= mx && cx < mx + mw && cy >= my && cy < my + mh {
          px = x
          py = y
          restored = true
        }
      }
      None => ()
    }
    if !restored {
      let mut n = 0
      for x in g_wins.val {
        if x.serial != w.serial {
          n = n + 1
        }
      }
      let mut x0 = dx + (dw - ww) / 2 + n * 36
      if x0 < dx {
        x0 = dx
      } else if x0 + ww > dx + dw {
        x0 = dx + dw - ww
      }
      if x0 < 0 {
        x0 = 0
      }
      px = x0
      let mut y0 = dy + (dh - wh) / 2
      if y0 < dy {
        y0 = dy
      } else if y0 + wh > dy + dh {
        y0 = dy + dh - wh
      }
      py = y0
    }
    w.host.window().move_to(px, py)
    save_window_pos(w.serial, px, py)
  }
  if w.drag.val is None {
    place_bar(w)
  }
}

// ---------- 窗口生命周期 ----------

///|
/// 关掉一扇设备窗的会话（用户关窗或连接出错时调用）。
pub fn finish_win(w : DevWin) -> Unit {
  if w.dead {
    return
  }
  w.dead = true
  let (ox, oy) = w.host.window().origin()
  if ox != 0 || oy != 0 {
    save_window_pos(w.serial, ox, oy)
  }
  match w.bar.val {
    Some(b) => b.close_window()
    None => ()
  }
  w.bar.val = None
  match w.editor.val {
    Some(e) => e.close_window()
    None => ()
  }
  w.editor.val = None
  g_edit.set(false)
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
  let group = match g_group.val {
    Some(g) => g
    None => {
      g_status.set("async 事件循环未就绪")
      return
    }
  }
  let port = alloc_port()
  let settings = load_settings(serial)
  g_status.set("正在启动 \{serial} 的服务…")
  let err = server_start(serial, jar, port, settings)
  if err != "" {
    g_status.set(err)
    return
  }
  match main_host.open_window(340, 720, "MoonScrcpy - \{serial}") {
    None => {
      server_stop(serial, port)
      g_status.set("开窗失败（窗数上限或平台限制）")
    }
    Some(h) => {
      // 无边框 + 透明底：画面与按钮之外不铺底，透明像素点击穿透
      h.window().set_borderless(true)
      h.set_transparent_bg(true)
      let w : DevWin = {
        serial,
        port,
        host: h,
        mirror: None,
        rect: Ref((0.0, 0.0, 0.0, 0.0)),
        status: @base.Store::new("正在连接…"),
        dead: false,
        drag: Ref(None),
        bar: Ref(None),
        bar_pos: Ref(None),
        editor: Ref(None),
        edit_rect: Ref((0.0, 0.0, 0.0, 0.0)),
        edit_canvas_w: Ref(None),
        fitted: Ref((0, 0)),
        placed: Ref(false),
        canvas_w: Ref(None),
      }
      let m = Mirror::new(
        serial,
        port,
        settings.max_size,
        settings.video_codec,
        w.status,
        fn() {
          fit_window(w)
          match w.mirror {
            Some(m) => map_tick(m.q, m.size.val)
            None => ()
          }
          @widget.invalidate()
        },
        fn() { finish_win(w) },
      )
      w.mirror = Some(m)
      g_wins.val.push(w)
      h.mount([device_view(w)])
      h.on_close(fn() { finish_win(w) })
      open_bar(w)
      m.start(group)
      g_status.set("已打开 \{serial}")
    }
  }
}

// ---------- 设备窗界面 ----------

fn win_size(w : DevWin) -> (Int32, Int32) {
  match w.mirror {
    Some(m) => m.size.val
    None => (0, 0)
  }
}

fn win_frame(w : DevWin) -> @render.Image? {
  match w.mirror {
    Some(m) => m.frame.val
    None => None
  }
}

fn win_send(w : DevWin, msg : Bytes) -> Unit {
  match w.mirror {
    Some(m) => m.send(msg)
    None => ()
  }
}

fn w_canvas_to_video(
  w : DevWin,
  x : Double,
  y : Double,
) -> (Int32, Int32)? {
  let (ox, oy, dw, dh) = w.rect.val
  let (vw, vh) = win_size(w)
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
  let (vw, vh) = win_size(w)
  let (pressure, buttons) = match action {
    Down => (1.0, 1)
    Move => (1.0, 1)
    Up => (0.0, 0)
  }
  win_send(w, msg_touch(action, pointer_generic_finger, x, y, vw, vh, pressure, buttons))
}

///|
/// 帮助卡片：画在画面中央，点任意处收起。
fn draw_help(p : @render.Painter, r : @base.Rect) -> Unit {
  let bw = 360.0
  let lines = [
    "左键拖动画面：滑动 / 点击",
    "右键拖动：鼠标视角（映射开启时）",
    "按钮列：眼睛=显示映射，铅笔=编辑",
    "编辑时拖动节点与锚点，属性在主窗口",
    "十字箭头=拖动窗口，×=关闭窗口",
  ]
  let bh = 44.0 + lines.length().to_double() * 22.0
  let x = (r.w - bw) / 2.0
  let y = (r.h - bh) / 2.0
  p.set_fill_color("#12151BEE")
  p.fill_round_rect(x, y, bw, bh, 10.0)
  p.set_stroke_color("#3A4150")
  p.set_line_width(1.0)
  p.stroke_round_rect(x + 0.5, y + 0.5, bw - 1.0, bh - 1.0, 10.0)
  let title = @text.Font::new("", 14.0)
  let font = @text.Font::new("", 12.0)
  let _ = @text.draw_box_at(
    p,
    x + 16.0,
    y + 10.0,
    bw - 32.0,
    20.0,
    "快捷键与操作",
    title,
    "#E8EBF0",
    align=@text.Start,
    valign=@text.Center,
    wrap=false,
  )
  for i in 0..<lines.length() {
    let _ = @text.draw_box_at(
      p,
      x + 16.0,
      y + 38.0 + i.to_double() * 22.0,
      bw - 32.0,
      20.0,
      lines[i],
      font,
      "#9AA3B2",
      align=@text.Start,
      valign=@text.Center,
      wrap=false,
    )
  }
}

fn device_canvas(w : DevWin) -> @widget.Node {
  @widget.node_of_new(fn(node : @widget.Widget) -> @widget.Widget {
    w.canvas_w.val = Some(node)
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
      match win_frame(w) {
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
      if g_overlay.get() {
        draw_map_overlay(p, w.rect.val)
      }
      match g_new_drag.val {
        Some((_, sx, sy)) =>
          match w.canvas_w.val {
            Some(c) => {
              let lx = sx - c.rect.x
              let ly = sy - c.rect.y
              if lx >= 0.0 && ly >= 0.0 && lx <= c.rect.w && ly <= c.rect.h {
                p.set_fill_color("#4B8BE8AA")
                p.arc(lx, ly, 14.0, 0.0, 6.28318)
                p.fill()
              }
            }
            None => ()
          }
        None => ()
      }
      if g_help.val {
        draw_help(p, r)
      }
      p.flush()
    })
    node.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      if g_help.val {
        match ev.kind {
          @widget.PointerKind::Down => {
            g_help.val = false
            @widget.invalidate()
          }
          _ => ()
        }
        return true
      }
      let size = win_size(w)
      if g_view_on.get() && g_map.val.has_mouse {
        match ev.kind {
          @widget.PointerKind::Down => {
            match w.mirror {
              Some(m) => view_drag_start(m.q, size)
              None => ()
            }
            g_view_pt.val = Some((ev.x, ev.y))
            return true
          }
          @widget.PointerKind::Move =>
            match g_view_pt.val {
              Some((lx, ly)) => {
                let (_, _, dw, dh) = w.rect.val
                if dw > 0.0 && dh > 0.0 {
                  match w.mirror {
                    Some(m) =>
                      view_drag_move(
                        m.q,
                        size,
                        (ev.x - lx) / dw,
                        (ev.y - ly) / dh,
                      )
                    None => ()
                  }
                }
                g_view_pt.val = Some((ev.x, ev.y))
                return true
              }
              None => ()
            }
          _ => {
            match g_view_pt.val {
              Some(_) => {
                match w.mirror {
                  Some(m) => view_drag_end(m.q, size)
                  None => ()
                }
                g_view_pt.val = None
              }
              None => ()
            }
            return true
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
      let km = g_map.val
      if ev.press {
        if km.switch_key.matches(ev.keysym) {
          g_map_on.val = !g_map_on.val
          g_status.set(if g_map_on.val { "映射已开启" } else { "映射已关闭" })
          @widget.invalidate()
          return true
        }
        if km.view_key.matches(ev.keysym) {
          g_view_on.set(!g_view_on.get())
          @widget.invalidate()
          return true
        }
        if km.overlay_key.matches(ev.keysym) {
          g_overlay.set(!g_overlay.get())
          @widget.invalidate()
          return true
        }
        if km.editor_key.matches(ev.keysym) {
          open_editor(w)
          return true
        }
      }
      if !ev.press {
        return false
      }
      let size = win_size(w)
      match w.mirror {
        Some(m) =>
          if map_key_event(m.q, size, ev) {
            return true
          }
        None => ()
      }
      let code = map_keysym_to_android(ev.keysym)
      if code > 0 {
        win_send(w, msg_key(true, code, 0))
        true
      } else {
        false
      }
    })
    node.on_key_release = Some(fn(ev : @widget.KeyEvent) -> Bool {
      let size = win_size(w)
      match w.mirror {
        Some(m) =>
          if map_key_event(m.q, size, ev) {
            return true
          }
        None => ()
      }
      let code = map_keysym_to_android(ev.keysym)
      if code > 0 {
        win_send(w, msg_key(false, code, 0))
        true
      } else {
        false
      }
    })
    node
  })
}

// ---------- 侧边按钮列 ----------

///|
/// 按钮列的按钮底色：整块方形不透明，保证贴边时也能点中（按钮默认只画
/// 图标，逐像素命中会让透明部分穿透）。
fn lane_btn_style() -> Array[@style.Style] {
  [
    @style.style(background_color="#20242CE6").hover(
      background_color="#2C323D",
    ),
  ]
}

///|
/// 拖动把手：按下记录指针位置，移动时按「当前窗口原点 + 指针位移」挪窗。
/// 窗口跟着指针走，指针在窗内的坐标又回到起点，下一帧继续按增量前进。
fn drag_handle(w : DevWin) -> @widget.Node {
  @ui.icon_button(@icons.IconKind::Move1, box_size=34.0, icon_size=18.0, class=lane_btn_style(), handle=fn(
    wd : @widget.Widget,
  ) {
    wd.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => {
          let (wx, wy) = w.host.window().origin()
          let (bx, by) = match w.bar.val {
            Some(b) => b.window().origin()
            None => (wx, wy)
          }
          w.drag.val = Some(
            (
              (bx - wx).to_double() + ev.x,
              (by - wy).to_double() + ev.y,
              bx - wx,
              by - wy,
            ),
          )
          true
        }
        @widget.PointerKind::Move =>
          match w.drag.val {
            Some((rel_x, rel_y, off_x, off_y)) =>
              match w.bar.val {
                Some(b) => {
                  let (bx, by) = match w.bar_pos.val {
                    Some(p) => p
                    None => b.window().origin()
                  }
                  let nx = (bx.to_double() + ev.x - rel_x).to_int()
                  let ny = (by.to_double() + ev.y - rel_y).to_int()
                  w.host.window().move_to(nx, ny)
                  b.window().move_to(nx + off_x, ny + off_y)
                  w.bar_pos.val = Some((nx + off_x, ny + off_y))
                  true
                }
                None => false
              }
            None => false
          }
        _ => {
          match w.drag.val {
            Some(_) => {
              let (ox, oy) = w.host.window().origin()
              save_window_pos(w.serial, ox, oy)
            }
            None => ()
          }
          w.drag.val = None
          // 鼠标松开后才重摆/换边，避免拖动过程中闪动
          w.bar_pos.val = None
          place_bar(w)
          true
        }
      }
    })
  })
}

///|
/// 有开关状态的图标按钮：随 Store 变化重画底色/图标色。
fn toggle_button(
  icon : @icons.IconKind,
  state : @base.Store[Bool],
  on_click : () -> Unit,
) -> @widget.Node {
  @widget.bind_node(state.signal(), fn(on : Bool) -> @widget.Node {
    @ui.icon_button(
      icon,
      box_size=34.0,
      icon_size=18.0,
      color=if on { @theme.theme_primary() } else { "" },
      class=lane_btn_style(),
      on_click=fn() { on_click() },
    )
  })
}

///|
/// 按钮条视图：只放窗口操作与映射显示/编辑。
fn bar_view(w : DevWin) -> @widget.Node {
  @widget.bind_node(g_form_gen.signal(), fn(_gen : Int32) -> @widget.Node {
    let items : Array[@widget.Node] = [drag_handle(w)]
    if g_map.val.nodes.length() > 0 || g_map.val.has_mouse {
      items.push(toggle_button(@icons.IconKind::Eye, g_overlay, fn() {
        g_overlay.set(!g_overlay.get())
        @widget.invalidate()
      }))
    }
    if g_map.val.has_mouse {
      items.push(toggle_button(@icons.IconKind::Mouse, g_view_on, fn() {
        g_view_on.set(!g_view_on.get())
        @widget.invalidate()
      }))
    }
    items.push(
      @ui.icon_button(@icons.IconKind::Edit1, box_size=34.0, icon_size=18.0, class=lane_btn_style(), on_click=fn() {
        open_editor(w)
      }),
    )
    items.push(
      @ui.icon_button(@icons.IconKind::SHelp, box_size=34.0, icon_size=18.0, class=lane_btn_style(), on_click=fn() {
        g_help.val = !g_help.val
        @widget.invalidate()
      }),
    )
    items.push(
      @ui.icon_button(@icons.IconKind::Close2, box_size=34.0, icon_size=18.0, class=lane_btn_style(), on_click=fn() {
        w.host.close_window()
      }),
    )
    @ui.col(
      items,
      width=lane_width.to_double(),
      row_gap=6.0,
      padding=8.0,
      align_items=@yoga.AlignItems::Center,
      handle=fn(node) {
        node.node.set_flex_shrink(0.0)
      },
    )
  })
}

///|
/// 按钮条尺寸：宽 56，高按 5 个 34px 按钮 + 间隙 + 内边距。
let bar_h : Int32 = 250

///|
/// 开按钮条小窗（不占设备窗尺寸），贴到画面靠显示器中心的一侧。
fn open_bar(w : DevWin) -> Unit {
  let host = match g_host.val {
    Some(h) => h
    None => return
  }
  match host.open_window(lane_width, bar_h, "MoonScrcpy 按钮") {
    None => ()
    Some(b) => {
      // 普通窗口层级（不用弹层），与投屏窗同级，不再压在其他窗口之上
      b.window().set_borderless(true)
      b.set_transparent_bg(true)
      b.mount([bar_view(w)])
      b.on_close(fn() { finish_win(w) })
      w.bar.val = Some(b)
      place_bar(w)
    }
  }
}

///|
/// 把按钮条摆到设备窗靠显示器中心的一侧；放不下就退回画面内侧。
fn place_bar(w : DevWin) -> Unit {
  let bar = match w.bar.val {
    Some(b) => b
    None => return
  }
  let (ox, oy) = w.host.window().origin()
  let (ww, wh) = w.host.window().size()
  let (dx, dy, dw, dh) = display_at(ox + ww / 2, oy + wh / 2)
  let right = ox + ww / 2 <= dx + dw / 2
  let mut bx = if right { ox + ww } else { ox - lane_width }
  if bx + lane_width > dx + dw {
    bx = ox + ww - lane_width - 6
  }
  if bx < dx {
    bx = ox + 6
  }
  let mut by = oy + 8
  if by + bar_h > dy + dh {
    by = dy + dh - bar_h
  }
  if by < dy {
    by = dy
  }
  let same = match w.bar_pos.val {
    Some((px, py)) => px == bx && py == by
    None => false
  }
  if !same {
    w.bar_pos.val = Some((bx, by))
    bar.window().move_to(bx, by)
  }
}

///|
/// 设备窗视图：画面，编辑时左右加类型库与参数表单。
pub fn device_view(w : DevWin) -> @widget.Node {
  @ui.row(
    [device_canvas(w)],
    grow=1.0,
    align_items=@yoga.AlignItems::Stretch,
  )
}
