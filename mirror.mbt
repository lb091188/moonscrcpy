// 投屏会话封装：C 线程收流解码（stub/mirror.c），MoonBit 侧定时轮询最新帧。

///|
#external
pub type MsSession

extern "c" fn ms_start(port : Int32, max_w : Int32) -> MsSession = "ms_start"

#borrow(s)
extern "c" fn ms_state(s : MsSession) -> Int32 = "ms_state"

#borrow(s)
extern "c" fn ms_width(s : MsSession) -> Int32 = "ms_width"

#borrow(s)
extern "c" fn ms_height(s : MsSession) -> Int32 = "ms_height"

#borrow(s, out)
extern "c" fn ms_err_copy(s : MsSession, out : Bytes, cap : Int32) -> Int32 = "ms_err_copy"

#borrow(s, out)
extern "c" fn ms_device_copy(
  s : MsSession,
  out : Bytes,
  cap : Int32,
) -> Int32 = "ms_device_copy"

#borrow(s, out)
extern "c" fn ms_latest(s : MsSession, out : Bytes, cap : Int32) -> Int32 = "ms_latest"

#borrow(s, data)
extern "c" fn ms_send(s : MsSession, data : Bytes, len : Int32) -> Int32 = "ms_send"

#borrow(s)
extern "c" fn ms_stop(s : MsSession) -> Unit = "ms_stop"

///|
/// 投屏会话（连接、控制消息发送、取帧）。
pub struct Mirror {
  h : MsSession
  serial : String
  port : Int32
  mut frame_w : Int32
  mut frame_h : Int32
}

///|
pub fn Mirror::start(serial : String, port : Int32, max_w : Int32) -> Mirror {
  {
    h: ms_start(port, max_w),
    serial,
    port,
    frame_w: 0,
    frame_h: 0,
  }
}

///|
/// 0 连接中 / 1 收流中 / -1 出错 / 2 已结束。
pub fn Mirror::state(self : Mirror) -> Int32 {
  ms_state(self.h)
}

///|
pub fn Mirror::device(self : Mirror) -> String {
  let buf = Bytes::make(64, b'\x00')
  let n = ms_device_copy(self.h, buf, buf.length())
  @utf8.decode_lossy(buf[0:n])
}

///|
pub fn Mirror::error(self : Mirror) -> String {
  let buf = Bytes::make(256, b'\x00')
  let n = ms_err_copy(self.h, buf, buf.length())
  @utf8.decode_lossy(buf[0:n])
}

///|
/// 取最新帧；没有新帧给 None。
pub fn Mirror::frame(self : Mirror) -> (Bytes, Int32, Int32)? {
  let w = ms_width(self.h)
  let h = ms_height(self.h)
  if w <= 0 || h <= 0 {
    return None
  }
  self.frame_w = w
  self.frame_h = h
  let buf = Bytes::make(w * h * 4, b'\x00')
  let n = ms_latest(self.h, buf, buf.length())
  if n <= 0 {
    return None
  }
  Some((buf, w, h))
}

///|
pub fn Mirror::send(self : Mirror, msg : Bytes) -> Unit {
  let _ = ms_send(self.h, msg, msg.length())
}

///|
pub fn Mirror::stop(self : Mirror) -> Unit {
  ms_stop(self.h)
  server_stop(self.serial, self.port)
}

///|
/// BGRA → 位图（Bitmap 内部就是 BGRA 预乘，alpha=255 时直接整块拷）。
pub fn bgra_to_bitmap(bgra : Bytes, w : Int32, h : Int32) -> @render.Bitmap {
  let bm = @render.Bitmap::new(w, h)
  let n = w * h * 4
  let have = if bgra.length() < n { bgra.length() } else { n }
  bm.data.blit_from_bytes(0, bgra, 0, have)
  bm
}
