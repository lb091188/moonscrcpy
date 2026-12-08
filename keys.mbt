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
