// 主窗口：左侧 adb 设备管理，右侧选中设备的连接设置。

///|
/// 设备名区域：自绘选中态（浅色底 + 主题色边框），未选中灰底无边框。
/// 选中值在绘制时现读，不订阅 Store，避免列表每轮刷新时累积订阅。
fn device_name_box(serial : String) -> @widget.Node {
  @widget.node_of_new(fn(w : @widget.Widget) -> @widget.Widget {
    w.node.set_height(@yoga.fixed(34.0))
    w.node.set_flex_grow(1.0)
    w.node.set_min_width(@yoga.fixed(0.0))
    w.cursor_fn = Some(fn(_w : @widget.Widget) -> Int32 { @widget.CURSOR_HAND })
    w.on_pointer = Some(fn(_self : @widget.Widget, ev : @widget.PointerEvent) -> Bool {
      match ev.kind {
        @widget.PointerKind::Down => {
          g_selected.set(serial)
          @widget.invalidate()
          true
        }
        _ => false
      }
    })
    w.on_draw = Some(fn(
      _self : @widget.Widget,
      p : @render.Painter,
      r : @base.Rect,
    ) -> Unit {
      let current = g_selected.get() == serial
      if current {
        p.set_fill_color(@theme.theme_primary_light())
        p.fill_round_rect(0.0, 0.0, r.w, r.h, 6.0)
        p.set_stroke_color(@theme.theme_primary())
        p.set_line_width(1.0)
        p.stroke_round_rect(0.5, 0.5, r.w - 1.0, r.h - 1.0, 6.0)
      } else {
        p.set_fill_color(@theme.theme_fill_hover())
        p.fill_round_rect(0.0, 0.0, r.w, r.h, 6.0)
      }
      let label = if current { "● \{serial}" } else { "○ \{serial}" }
      let _ = @text.draw_box_at(
        p,
        10.0,
        0.0,
        (r.w - 20.0).max(1.0),
        r.h,
        label,
        @text.Font::new("", 13.0),
        if current {
          @theme.theme_primary()
        } else {
          @theme.theme_text_regular()
        },
        align=@text.Start,
        valign=@text.Center,
        wrap=false,
      )
      p.flush()
    })
    w
  })
}

///|
/// 一行设备：左侧名称区（负责选中效果），右侧连接/关闭按钮。
fn device_row(serial : String) -> @widget.Node {
  @ui.row(
    [
      device_name_box(serial),
      @ui.button("连接", variant=@ui.Soft, on_click=fn() {
        g_selected.set(serial)
        connect_device(serial)
        @widget.invalidate()
      }),
      @ui.button("关闭", variant=@ui.Text, on_click=fn() {
        match find_win(serial) {
          Some(w) => w.host.close_window()
          None => ()
        }
      }),
    ],
    column_gap=6.0,
    align_items=@yoga.AlignItems::Center,
  )
}

///|
/// 左侧：设备列表（纵向滚动）。
fn device_list_panel() -> @widget.Node {
  @ui.col(
    [
      @ui.text("设备列表", font_size=14.0, weight=@text.Bold),
      @ui.scroll_view(
        [
          @ui.col(
            [@ui.for_list_indexed(g_device_list, fn(serial, _i) { device_row(serial) })],
            row_gap=6.0,
          ),
        ],
        @ui.ScrollState::new(),
        handle=fn(w) {
          w.node.set_flex_grow(1.0)
          w.node.set_min_height(@yoga.fixed(0.0))
        },
      ),
    ],
    row_gap=6.0,
    padding=10.0,
  )
}

///|
/// 左侧整栏：工具栏 + 设备列表 + 固定状态栏。
fn left_pane() -> @widget.Node {
  @ui.col(
    [
      @ui.row(
        [
          @ui.button("刷新设备", variant=@ui.Soft, on_click=fn() {
            refresh_devices()
            @widget.invalidate()
          }),
          @ui.checkbox("自动刷新", g_auto_refresh, font_size=12.0),
        ],
        column_gap=8.0,
        padding=10.0,
        align_items=@yoga.AlignItems::Center,
      ),
      @ui.divider(),
      @ui.col([device_list_panel()], grow=1.0),
      @ui.divider(),
      @ui.row(
        [
          @ui.bind_label(
            g_status,
            fn(s) { s },
            font_size=12.0,
            color="#8A93A6",
          ),
        ],
        padding=8.0,
        align_items=@yoga.AlignItems::Center,
      ),
    ],
    grow=1.0,
    row_gap=0.0,
  )
}

///|
/// 主窗口视图：左右两栏各自占满窗高。
pub fn app_view() -> @widget.Node {
  @ui.row(
    [
      left_pane(),
      @ui.col(
        [settings_panel()],
        width=450.0,
        grow=0.0,
        handle=fn(w) { w.node.set_flex_shrink(0.0) },
      ),
    ],
    grow=1.0,
    align_items=@yoga.AlignItems::Stretch,
  )
}
