// 映射模型：解析 / 序列化往返。

///|
let sample : String =
  "{\n" +
  "  \"switchKey\": \"Key_Tab\",\n" +
  "  \"mouseMoveMap\": {\"startPos\": {\"x\": 0.5, \"y\": 0.4}, \"speedRatioX\": 3.25, \"speedRatioY\": 1.25},\n" +
  "  \"keyMapNodes\": [\n" +
  "    {\"comment\": \"开火\", \"type\": \"KMT_CLICK\", \"pos\": {\"x\": 0.86, \"y\": 0.75}, \"key\": \"LeftButton\", \"switchMap\": false},\n" +
  "    {\"type\": \"KMT_DRAG\", \"key\": \"Key_Up\", \"startPos\": {\"x\": 0.5, \"y\": 0.7}, \"endPos\": {\"x\": 0.5, \"y\": 0.3}, \"dragSpeed\": 0.8},\n" +
  "    {\"type\": \"KMT_STEER_WHEEL\", \"centerPos\": {\"x\": 0.16, \"y\": 0.85}, \"leftOffset\": 0.08, \"rightOffset\": 0.08, \"upOffset\": 0.08, \"downOffset\": 0.08, \"leftKey\": \"Key_A\", \"rightKey\": \"Key_D\", \"upKey\": \"Key_W\", \"downKey\": \"Key_S\"}\n" +
  "  ]\n" +
  "}"

///|
test "keymap：解析三类型与鼠标视角" {
  let m = match KeyMap::parse(sample) {
    Some(m) => m
    None => {
      fail("解析失败")
      return
    }
  }
  assert_eq(keybind_text(m.switch_key), "Tab")
  assert_true(m.has_mouse)
  assert_eq(m.nodes.length(), 3)
  assert_eq(keybind_text(m.nodes[0].key), "鼠标左键")
  assert_eq(m.nodes[1].ktype.name(), "KMT_DRAG")
  assert_true((m.nodes[1].start_y - 0.7).abs() < 0.0001)
  assert_eq(keybind_text(m.nodes[2].up_key), "W")
  assert_true((m.nodes[2].off_l - 0.08).abs() < 0.0001)
}

///|
test "keymap：序列化再解析一致" {
  let m = match KeyMap::parse(sample) {
    Some(m) => m
    None => return
  }
  let text = m.to_json()
  let back = match KeyMap::parse(text) {
    Some(m) => m
    None => {
      fail("往返解析失败: \{text}")
      return
    }
  }
  assert_eq(back.nodes.length(), 3)
  assert_eq(back.nodes[2].ktype.name(), "KMT_STEER_WHEEL")
  assert_eq(keybind_text(back.nodes[2].down_key), "S")
  assert_eq(keybind_text(back.switch_key), "Tab")
  assert_true((back.speed_x - 3.25).abs() < 0.0001)
}
