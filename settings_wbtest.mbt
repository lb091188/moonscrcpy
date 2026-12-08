// 设备设置：参数拼装与布尔解析的回归测试。

///|
test "server_args：默认值只带必要参数" {
  let a = DevSettings::new().server_args()
  assert_true(a.find("max_size=800") is Some(_))
  assert_true(a.find("video_bit_rate=8000000") is Some(_))
  assert_true(a.find("video_codec=h264") is Some(_))
  assert_true(a.find("max_fps=") is None)
  assert_true(a.find("show_touches") is None)
  assert_true(a.find("stay_awake") is None)
  assert_true(a.find("turn_screen_off") is None)
  assert_true(a.find("power_on") is None)
}

///|
test "server_args：开关项只在开启时出现" {
  let s = DevSettings::new()
  s.max_size = 1280
  s.max_fps = 60
  s.bit_rate_mbps = 16
  s.video_codec = "h265"
  s.show_touches = true
  s.stay_awake = true
  let a = s.server_args()
  assert_true(a.find("max_size=1280") is Some(_))
  assert_true(a.find("video_bit_rate=16000000") is Some(_))
  assert_true(a.find("max_fps=60") is Some(_))
  assert_true(a.find("video_codec=h265") is Some(_))
  assert_true(a.find("show_touches=true") is Some(_))
  assert_true(a.find("stay_awake=true") is Some(_))
  assert_true(a.find("turn_screen_off") is None)
  assert_true(a.find("power_on") is None)
}

///|
test "raw_bool：内置解析器分不出 true/false，这里按原文取" {
  let text = "{\n  \"a\": true,\n  \"b\": false,\n  \"c\": 1,\n  \"d\": 0\n}\n"
  match raw_bool(text, "a") {
    Some(v) => assert_true(v)
    None => fail("a 应该解析出 true")
  }
  match raw_bool(text, "b") {
    Some(v) => assert_false(v)
    None => fail("b 应该解析出 false")
  }
  match raw_bool(text, "c") {
    Some(v) => assert_true(v)
    None => fail("c 应该按 1 解析出 true")
  }
  match raw_bool(text, "d") {
    Some(v) => assert_false(v)
    None => fail("d 应该按 0 解析出 false")
  }
  assert_true(raw_bool(text, "missing") is None)
}
