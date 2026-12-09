// 平台键码（X11 keysym）→ Android keycode。

///|
pub fn map_keysym_to_android(ks : Int32) -> Int32 {
  // 字母
  if ks >= 97 && ks <= 122 {
    return 29 + (ks - 97) // A..Z → 29..54
  }
  if ks >= 65 && ks <= 90 {
    return 29 + (ks - 65)
  }
  // 数字 0-9：Android KEYCODE_0=7 … 9=16，1..9=8..16
  if ks == 48 {
    return 7
  }
  if ks >= 49 && ks <= 57 {
    return 8 + (ks - 49)
  }
  match ks {
    32 => 62 // Space
    65293 => 66 // Return
    65289 => 61 // Tab
    65307 => 111 // Escape
    65288 => 67 // Backspace
    65535 => 112 // Delete
    65361 => 21 // Left
    65362 => 19 // Up
    65363 => 22 // Right
    65364 => 20 // Down
    65505 | 65506 => 59 // Shift
    65507 | 65508 => 113 // Control
    65513 | 65514 => 57 // Alt
    _ => -1
  }
}

///|
/// Qt 键名（keymap json 的 "Key_W" 形态）→ 平台 keysym。
pub fn qt_key_to_keysym(name : String) -> Int32 {
  let n = name.length()
  if n == 5 && name[0:4] == "Key_" {
    let mut last = ' '
    for ch in name {
      last = ch
    }
    let c = last.to_int()
    if c >= 65 && c <= 90 {
      return c + 32 // 字母：小写 keysym
    }
    if c >= 48 && c <= 57 {
      return c
    }
  }
  match name {
    "Key_Space" => 32
    "Key_Return" | "Key_Enter" => 65293
    "Key_Tab" => 65289
    "Key_Escape" => 65307
    "Key_Backspace" => 65288
    "Key_Shift" => 65505
    "Key_Control" => 65507
    "Key_Alt" => 65513
    "Key_Up" => 65362
    "Key_Down" => 65364
    "Key_Left" => 65361
    "Key_Right" => 65363
    _ => -1
  }
}

///|
/// 事件 keysym 是否匹配 Qt 键名（字母大小写都认）。
pub fn keysym_matches(name : String, ks : Int32) -> Bool {
  let want = qt_key_to_keysym(name)
  if want < 0 {
    return false
  }
  if want >= 97 && want <= 122 {
    // 字母：大小写 keysym 差 32
    return ks == want || ks == want - 32
  }
  ks == want
}

///|
/// 平台 keysym → Qt 键名（keymap json 的 "Key_W" 形态）。
/// 字母统一大写，未收录的键返回空串。
pub fn keysym_to_qt(ks : Int32) -> String {
  let mut c = ks
  if c >= 97 && c <= 122 {
    c = c - 32 // 小写转大写
  }
  if c >= 65 && c <= 90 {
    let ch = c.to_char().unwrap_or('?')
    return "Key_" + ch.to_string()
  }
  if c >= 48 && c <= 57 {
    return "Key_" + c.to_char().unwrap_or('?').to_string()
  }
  match ks {
    32 => "Key_Space"
    65293 => "Key_Return"
    65289 => "Key_Tab"
    65307 => "Key_Escape"
    65288 => "Key_Backspace"
    65535 => "Key_Delete"
    65361 => "Key_Left"
    65362 => "Key_Up"
    65363 => "Key_Right"
    65364 => "Key_Down"
    65505 | 65506 => "Key_Shift"
    65507 | 65508 => "Key_Control"
    65513 | 65514 => "Key_Alt"
    _ => ""
  }
}

///|
/// 鼠标按钮号 → Qt 键名（1 左 / 2 中 / 3 右）。
pub fn mouse_button_qt(button : Int32) -> String {
  match button {
    1 => "Mouse_Left"
    2 => "Mouse_Middle"
    3 => "Mouse_Right"
    _ => ""
  }
}

///|
/// 键名是否匹配鼠标按钮。
pub fn mouse_name_matches(name : String, button : Int32) -> Bool {
  name == mouse_button_qt(button) && name != ""
}

///|
/// 键名是否是鼠标按钮（不含键盘键）。
pub fn mouse_name(name : String) -> Bool {
  name == "Mouse_Left" || name == "Mouse_Middle" || name == "Mouse_Right"
}

///|
/// 按键绑定的可读文本（表单与画面标签用）。
pub fn keybind_text(b : KeyBind) -> String {
  if b.mouse {
    return match b.code {
      1 => "鼠标左键"
      2 => "鼠标中键"
      3 => "鼠标右键"
      _ => "鼠标\{b.code}"
    }
  }
  let c = b.code
  if c >= 97 && c <= 122 {
    return (c - 32).to_char().unwrap_or('?').to_string()
  }
  if c >= 65 && c <= 90 {
    return c.to_char().unwrap_or('?').to_string()
  }
  if c >= 48 && c <= 57 {
    return c.to_char().unwrap_or('?').to_string()
  }
  match c {
    32 => "空格"
    65293 => "回车"
    65289 => "Tab"
    65307 => "Esc"
    65288 => "退格"
    65535 => "Delete"
    65361 => "左"
    65362 => "上"
    65363 => "右"
    65364 => "下"
    65505 | 65506 => "Shift"
    65507 | 65508 => "Ctrl"
    65513 | 65514 => "Alt"
    _ => "键\{c}"
  }
}

///|
/// 键盘 keysym 是否匹配（字母大小写都认）。
pub fn KeyBind::matches(self : KeyBind, ks : Int32) -> Bool {
  if self.mouse {
    return false
  }
  if self.code >= 97 && self.code <= 122 {
    return ks == self.code || ks == self.code - 32
  }
  if self.code >= 65 && self.code <= 90 {
    return ks == self.code || ks == self.code + 32
  }
  ks == self.code
}

///|
/// 鼠标按钮是否匹配。
pub fn KeyBind::matches_mouse(self : KeyBind, button : Int32) -> Bool {
  self.mouse && self.code == button
}
