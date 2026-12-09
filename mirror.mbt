// 投屏会话：async TCP + ffmpeg-mbt 裸流解码。
//
// scrcpy 3.3.3 协议：video → control 两条 TCP；1B dummy + 64B 设备名 +
// 12B 编码信息；之后每包 12B 头（8B pts/标志 + 4B 长度）+ 数据。
// H.264/H.265/AV1 都是裸 access unit，交给 @ffmpeg.RawVideoDecoder。

///|
/// 一条投屏会话：socket、控制队列、解码器与最新一帧。
pub(all) struct Mirror {
  serial : String
  port : Int32
  max_w : Int32
  codec : String
  stop : Ref[Bool]
  /// 待发送的控制消息；GUI 线程 push，控制 task 每 4ms 抽干。
  q : Ref[Array[Bytes]]
  device : Ref[String]
  state : Ref[Int32] // 0 连接中 / 1 收流中 / -1 出错 / 2 已断开
  video : Ref[@socket.Tcp?]
  control : Ref[@socket.Tcp?]
  dec : Ref[@ffmpeg.RawVideoDecoder?]
  status : @base.Store[String]
  /// 最新一帧（BGRA 位图）与视频原始尺寸。
  frame : Ref[@render.Image?]
  size : Ref[(Int32, Int32)]
  on_frame : () -> Unit
  on_end : () -> Unit
}

///|
pub fn Mirror::new(
  serial : String,
  port : Int32,
  max_w : Int32,
  codec : String,
  status : @base.Store[String],
  on_frame : () -> Unit,
  on_end : () -> Unit,
) -> Mirror {
  {
    serial,
    port,
    max_w,
    codec,
    stop: Ref(false),
    q: Ref([]),
    device: Ref(""),
    state: Ref(0),
    video: Ref(None),
    control: Ref(None),
    dec: Ref(None),
    status,
    frame: Ref(None),
    size: Ref((0, 0)),
    on_frame,
    on_end,
  }
}

///|
/// 追加一条控制消息（GUI 线程调用，控制 task 会异步发出去）。
pub fn Mirror::send(self : Mirror, msg : Bytes) -> Unit {
  if !self.stop.val {
    self.q.val.push(msg)
  }
}

///|
fn close_io(self : Mirror) -> Unit {
  match self.video.val {
    Some(t) => t.close()
    None => ()
  }
  self.video.val = None
  match self.control.val {
    Some(t) => t.close()
    None => ()
  }
  self.control.val = None
}

///|
/// 主动停：关 socket、停设备端服务。
pub fn Mirror::stop(self : Mirror) -> Unit {
  if self.stop.val {
    return
  }
  self.stop.val = true
  close_io(self)
  match self.dec.val {
    Some(d) => d.close()
    None => ()
  }
  self.dec.val = None
  server_stop(self.serial, self.port)
}

///|
/// 启动收流与发送两条后台任务。
pub fn Mirror::start(self : Mirror, group : @async.TaskGroup) -> Unit {
  group.spawn_bg(no_wait=true, allow_failure=true, () => { self.main_loop() })
  group.spawn_bg(no_wait=true, allow_failure=true, () => { self.control_loop() })
}

///|
/// 握手读带 1 秒超时（服务端 JVM 没起来时本地监听会先接受连接再掉）。
async fn read_timeout(t : @socket.Tcp, n : Int32) -> Bytes? {
  @async.with_timeout_opt(1000, () => t.read_exactly(n)) catch { _ => None }
}

///|
/// 连 video + control 并读握手；成功写入 socket 引用。
async fn Mirror::try_open(self : Mirror) -> Bool {
  let mut vo : @socket.Tcp? = None
  try {
    vo = Some(
      @socket.Tcp::connect_to_host("127.0.0.1", port=self.port.to_uint16()),
    )
  } catch {
    _ => return false
  }
  let v = match vo {
    Some(v) => v
    None => return false
  }
  let mut co : @socket.Tcp? = None
  try {
    co = Some(
      @socket.Tcp::connect_to_host("127.0.0.1", port=self.port.to_uint16()),
    )
  } catch {
    _ => {
      v.close()
      return false
    }
  }
  let c = match co {
    Some(c) => c
    None => {
      v.close()
      return false
    }
  }
  let dummy = read_timeout(v, 1)
  let meta = read_timeout(v, 64)
  let codec = read_timeout(v, 12)
  match (dummy, meta, codec) {
    (Some(_), Some(m), Some(_)) => {
      let mut n = 0
      while n < 63 && n < m.length() && m[n] != b'\x00' {
        n = n + 1
      }
      self.device.val = @utf8.decode_lossy(m[:n])
      self.video.val = Some(v)
      self.control.val = Some(c)
      true
    }
    _ => {
      v.close()
      c.close()
      false
    }
  }
}

///|
/// 控制消息发送循环：队列非空就写，空闲 4ms 一拍。
async fn Mirror::control_loop(self : Mirror) -> Unit {
  while !self.stop.val {
    match self.control.val {
      Some(c) => {
        let msgs = self.q.val
        if msgs.length() > 0 {
          self.q.val = []
          let mut bad = false
          for m in msgs {
            if !bad {
              c.write(m) catch { _ => bad = true }
            }
          }
          if bad && !self.stop.val {
            self.state.val = 2
            self.status.set("控制连接已断开")
            self.stop.val = true
          }
        }
      }
      None => ()
    }
    @async.sleep(4)
  }
}

///|
/// 收流 + 解码主循环：握手重试 → 逐包解码 → 更新最新帧。
async fn Mirror::main_loop(self : Mirror) -> Unit {
  let mut opened = false
  for _ in 0..<40 {
    if self.stop.val {
      break
    }
    if self.try_open() {
      opened = true
      break
    }
    @async.sleep(150)
  }
  if !opened {
    if !self.stop.val {
      self.state.val = -1
      self.status.set("连接失败：等待服务端握手超时")
      close_io(self)
      (self.on_end)()
    } else {
      close_io(self)
    }
    return
  }
  self.state.val = 1
  let dev = self.device.val
  self.status.set(if dev == "" { "投屏中" } else { "\{dev} 投屏中" })
  let dec = match @ffmpeg.RawVideoDecoder::open(self.codec) {
    Ok(d) => d
    Err(e) => {
      self.state.val = -1
      self.status.set("解码器打开失败：\{e}")
      close_io(self)
      (self.on_end)()
      return
    }
  }
  self.dec.val = Some(dec)
  while !self.stop.val {
    let v = match self.video.val {
      Some(v) => v
      None => break
    }
    let hdr = v.read_exactly(12) catch { _ => break }
    let h = parse_frame_header(hdr)
    if h.size <= 0 || h.size > 8 * 1024 * 1024 {
      break
    }
    let data = v.read_exactly(h.size) catch { _ => break }
    dec.feed(data, h.pts)
    match dec.take_bgra(max_width=self.max_w) {
      Some(f) => {
        self.frame.val = Some(
          @render.Image::from_bitmap(bgra_to_bitmap(f.data, f.w, f.h)),
        )
        self.size.val = (f.w, f.h)
        (self.on_frame)()
      }
      None => ()
    }
  }
  close_io(self)
  if !self.stop.val {
    self.state.val = 2
    let msg = dec.last_error()
    self.status.set(if msg == "" { "连接已断开" } else { "投屏出错：\{msg}" })
    (self.on_end)()
  }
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
