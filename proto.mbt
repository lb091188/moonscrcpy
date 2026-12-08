// scrcpy 3.3.3 线上协议：帧头解析 + 控制消息序列化。
//
// 参考 server/src/main/java/com/genymobile/scrcpy/device/Streamer.java 与
// app/src/control_msg.c（v3.3.3）：视频每包 12 字节头（8 字节 pts/标志 +
// 4 字节长度，全部大端），触摸消息 32 字节定长。

///|
/// 视频流每包的 12 字节头。
pub(all) struct FrameHeader {
  /// 高 2 位是 config/keyframe 标志，其余是 pts。
  pts : Int64
  config : Bool
  keyframe : Bool
  size : Int32
}

///|
/// 解析 12 字节帧头（大端）。
pub fn parse_frame_header(h : Bytes) -> FrameHeader {
  let hi = be32(h, 0).to_int64()
  let lo = be32(h, 4).to_int64()
  let v = (hi << 32) | lo
  {
    pts: v & 0x3FFF_FFFF_FFFF_FFFFL,
    config: (v & 0x8000_0000_0000_0000L) != 0,
    keyframe: (v & 0x4000_0000_0000_0000L) != 0,
    size: be32(h, 8),
  }
}

///|
/// 大端读 u32。
pub fn be32(b : Bytes, off : Int32) -> Int32 {
  (b[off].to_int() << 24) | (b[off + 1].to_int() << 16) |
  (b[off + 2].to_int() << 8) | b[off + 3].to_int()
}

///|
/// 大端读 u16。
pub fn be16(b : Bytes, off : Int32) -> Int32 {
  (b[off].to_int() << 8) | b[off + 1].to_int()
}

fn put8(b : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  b[off] = (v & 0xFF).to_byte()
}

fn put16(b : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  b[off] = ((v >> 8) & 0xFF).to_byte()
  b[off + 1] = (v & 0xFF).to_byte()
}

fn put32(b : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  b[off] = ((v >> 24) & 0xFF).to_byte()
  b[off + 1] = ((v >> 16) & 0xFF).to_byte()
  b[off + 2] = ((v >> 8) & 0xFF).to_byte()
  b[off + 3] = (v & 0xFF).to_byte()
}

fn put64(b : FixedArray[Byte], off : Int32, v : Int64) -> Unit {
  put32(b, off, ((v >> 32) & 0xFFFF_FFFFL).to_int())
  put32(b, off + 4, (v & 0xFFFF_FFFFL).to_int())
}

///|
/// 触摸动作（Android MotionEvent）。
pub(all) enum TouchAction {
  Down
  Up
  Move
}

fn touch_action_of(a : TouchAction) -> Int32 {
  match a {
    Down => 0
    Up => 1
    Move => 2
  }
}

///|
/// 通用手指指针 id（与 scrcpy 的 SC_POINTER_ID_GENERIC_FINGER 一致）。
pub let pointer_generic_finger : Int64 = -2L

///|
/// 触摸注入消息（32 字节）。坐标与屏幕宽高都是视频帧像素坐标。
pub fn msg_touch(
  action : TouchAction,
  pointer_id : Int64,
  x : Int32,
  y : Int32,
  screen_w : Int32,
  screen_h : Int32,
  pressure : Double,
  buttons : Int32,
) -> Bytes {
  let b = FixedArray::make(32, b'\x00')
  put8(b, 0, 2) // TYPE_INJECT_TOUCH_EVENT
  put8(b, 1, touch_action_of(action))
  put64(b, 2, pointer_id)
  put32(b, 10, x)
  put32(b, 14, y)
  put16(b, 18, screen_w)
  put16(b, 20, screen_h)
  let p = (pressure * 65535.0).to_int()
  put16(b, 22, if p < 0 { 0 } else if p > 65535 { 65535 } else { p })
  put32(b, 24, if action is Down { 1 } else { 0 }) // action_button
  put32(b, 28, buttons)
  Bytes::from_array(b)
}

///|
/// 按键注入消息（14 字节）。keycode 是 Android keycode。
pub fn msg_key(action_down : Bool, keycode : Int32, repeat : Int32) -> Bytes {
  let b = FixedArray::make(14, b'\x00')
  put8(b, 0, 0) // TYPE_INJECT_KEYCODE
  put8(b, 1, if action_down { 0 } else { 1 })
  put32(b, 2, keycode)
  put32(b, 6, repeat)
  put32(b, 10, 0)
  Bytes::from_array(b)
}

///|
/// 返回键 / 亮屏（2 字节）。
pub fn msg_back_or_screen_on(down : Bool) -> Bytes {
  let b = FixedArray::make(2, b'\x00')
  put8(b, 0, 4)
  put8(b, 1, if down { 0 } else { 1 })
  Bytes::from_array(b)
}

///|
/// 滚轮注入（21 字节）。h/v 取值 [-16,16]，服务端归一到 [-1,1] 定点。
pub fn msg_scroll(
  x : Int32,
  y : Int32,
  screen_w : Int32,
  screen_h : Int32,
  hscroll : Double,
  vscroll : Double,
  buttons : Int32,
) -> Bytes {
  let b = FixedArray::make(21, b'\x00')
  put8(b, 0, 3)
  put32(b, 1, x)
  put32(b, 5, y)
  put16(b, 9, screen_w)
  put16(b, 11, screen_h)
  let h = ((hscroll / 16.0).clamp(min=-1.0, max=1.0) * 32767.0).to_int()
  let v = ((vscroll / 16.0).clamp(min=-1.0, max=1.0) * 32767.0).to_int()
  put16(b, 13, h)
  put16(b, 15, v)
  put32(b, 17, buttons)
  Bytes::from_array(b)
}

///|
/// Android keycode 常量（键鼠映射用得到的子集）。
pub fn android_keycode(name : String) -> Int32 {
  match name {
    "Key_A" => 29
    "Key_B" => 30
    "Key_C" => 31
    "Key_D" => 32
    "Key_E" => 33
    "Key_F" => 34
    "Key_G" => 35
    "Key_H" => 36
    "Key_I" => 37
    "Key_J" => 38
    "Key_K" => 39
    "Key_L" => 40
    "Key_M" => 41
    "Key_N" => 42
    "Key_O" => 43
    "Key_P" => 44
    "Key_Q" => 45
    "Key_R" => 46
    "Key_S" => 47
    "Key_T" => 48
    "Key_U" => 49
    "Key_V" => 50
    "Key_W" => 51
    "Key_X" => 52
    "Key_Y" => 53
    "Key_Z" => 54
    "Key_1" => 8
    "Key_2" => 9
    "Key_3" => 10
    "Key_4" => 11
    "Key_5" => 12
    "Key_6" => 13
    "Key_7" => 14
    "Key_8" => 15
    "Key_9" => 16
    "Key_0" => 7
    "Key_Space" => 62
    "Key_Return" | "Key_Enter" => 66
    "Key_Escape" => 111
    "Key_Backspace" => 67
    "Key_Shift" => 59
    "Key_Control" => 113
    "Key_Alt" => 57
    "Key_Tab" => 61
    "Key_Up" => 19
    "Key_Down" => 20
    "Key_Left" => 21
    "Key_Right" => 22
    _ => -1
  }
}
