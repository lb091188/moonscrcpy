// 键鼠映射编辑窗：独立窗口，与投屏窗互不共用。
//
// 布局：左类型库 + 中间画面（实时投屏帧 + 映射遮罩）+ 右参数表单。
// 画面只做编辑，不注入触摸；坐标以画面相对 0~1 存。

///|
/// 打开（或唤起）某台设备的映射编辑窗。
pub fn open_editor(w : DevWin) -> Unit {
  match w.editor.val {
    Some(h) => {
      h.window().show()
      h.schedule_paint()
      return
    }
    None => ()
  }
  let main_host = match g_host.val {
    Some(h) => h
    None => return
  }
  match main_host.open_window(1180, 820, "MoonScrcpy 映射 - \{w.serial}") {
    None => g_status.set("打开映射编辑器失败（窗数上限或平台限制）")
    Some(h) => {
      w.editor.val = Some(h)
      g_edit.set(true)
      h.mount([editor_view(w)])
      h.on_close(fn() {
        w.editor.val = None
        g_edit.set(false)
        g_pick_pos.val = None
        g_pick_key.val = None
        g_new_drag.val = None
      })
    }
  }
}

///|
/// 从主窗打开当前选中设备的编辑器。
pub fn open_editor_for_selected() -> Unit {
  let serial = g_selected.get()
  match find_win(serial) {
    Some(w) => open_editor(w)
    None => g_status.set("先连接设备再编辑映射")
  }
}

fn editor_view(w : DevWin) -> @widget.Node {
  // 表单随选中/添加/删除重建，否则点节点后参数不出现
  let form = @widget.bind_node(g_form_gen.signal(), fn(_gen : Int32) {
    node_form()
  })
  @ui.row(
    [type_panel(w), editor_canvas(w), form],
    grow=1.0,
    align_items=@yoga.AlignItems::Stretch,
  )
}

fn editor_canvas(w : DevWin) -> @widget.Node {
  @widget.node_of_new(fn(node : @widget.Widget) -> @widget.Widget {
    w.edit_canvas_w.val = Some(node)
    node.node.set_flex_grow(1.0)
    node.node.set_height(@yoga.percent(100.0))
    node.focus_id = 3000 + w.port
    node.on_draw = Some(fn(
      _self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      p.set_fill_color("#16181C")
      p.fill_rect(0.0, 0.0, r.w, r.h)
      let (vw, vh) = win_size(w)
      if vw > 0 && vh > 0 {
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
              w.edit_rect.val = (ox, oy, dw, dh)
              p.draw_image(img, ox, oy, dw, dh)
            }
          }
          None => ()
        }
      } else {
        // 无画面时给 9:16 占位区，照样能摆映射
        let mut dh = r.h
        let mut dw = dh * 9.0 / 16.0
        if dw > r.w {
          dw = r.w
          dh = dw * 16.0 / 9.0
        }
        let ox = (r.w - dw) / 2.0
        let oy = (r.h - dh) / 2.0
        w.edit_rect.val = (ox, oy, dw, dh)
        p.set_fill_color("#101318")
        p.fill_rect(ox, oy, dw, dh)
        p.flush()
        let _ = @text.draw_box_at(
          p,
          0.0,
          r.h / 2.0 - 10.0,
          r.w,
          20.0,
          "等待投屏画面…",
          @text.Font::new("", 14.0),
          "#8A8F98",
          align=@text.Center,
          valign=@text.Center,
          wrap=false,
        )
      }
      p.flush()
      draw_map_overlay(p, w.edit_rect.val)
      match g_new_drag.val {
        Some((_, sx, sy)) =>
          match w.edit_canvas_w.val {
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
      p.flush()
    })
    node.on_pointer = Some(fn(
      _self : @widget.Widget,
      ev : @widget.PointerEvent,
    ) -> Bool {
      match g_pick_global.val {
        Some(field) =>
          match ev.kind {
            @widget.PointerKind::Down => {
              if ev.button >= 1 && ev.button <= 3 {
                set_global_key(field, KeyBind::mouse(ev.button))
                g_pick_global.val = None
                bump_form()
              }
              return true
            }
            _ => return true
          }
        None => ()
      }
      match g_pick_key.val {
        Some((idx, field)) =>
          match ev.kind {
            @widget.PointerKind::Down => {
              if ev.button >= 1 && ev.button <= 3 {
                set_node_key(idx, field, KeyBind::mouse(ev.button))
                g_pick_key.val = None
                bump_form()
              }
              return true
            }
            _ => return true
          }
        None => ()
      }
      let _ = editor_pointer(w.edit_rect.val, ev)
      true
    })
    node.on_key = Some(fn(ev : @widget.KeyEvent) -> Bool {
      match g_pick_global.val {
        Some(field) => {
          if ev.press && ev.keysym > 0 {
            set_global_key(field, KeyBind::key(ev.keysym))
            g_pick_global.val = None
            bump_form()
          }
          return true
        }
        None => ()
      }
      match g_pick_key.val {
        Some((idx, field)) => {
          if ev.press && ev.keysym > 0 {
            set_node_key(idx, field, KeyBind::key(ev.keysym))
            g_pick_key.val = None
            bump_form()
          }
          true
        }
        None => false
      }
    })
    node.on_key_release = Some(fn(_ev : @widget.KeyEvent) -> Bool { false })
    node
  })
}
