// 进程级共享状态：主窗口（设备管理）与每台设备一扇投屏窗。

///|
pub let g_status : @base.Store[String] = @base.Store::new("未连接")

///|
/// adb 设备列表（界面随增删刷新）与当前选中设备。
pub let g_device_list : @base.ListStore[String] = @base.ListStore::new()
pub let g_selected : @base.Store[String] = @base.Store::new("")

///|
/// 自动刷新设备列表（默认开）。
pub let g_auto_refresh : @base.Store[Bool] = @base.Store::new(true)

///|
/// 当前打开的设备窗（一台设备最多一扇）。
pub let g_wins : Ref[Array[DevWin]] = Ref([])

///|
/// 当前映射表（编辑器与运行时共用）。
pub let g_map : Ref[KeyMap] = Ref(KeyMap::empty())

///|
/// 编辑模式：指针用于拖锚点，不做触摸注入。默认关，打开时同时显示覆盖层。
pub let g_edit : @base.Store[Bool] = @base.Store::new(false)

///|
/// 只显示映射覆盖层（不进入编辑）。默认关，设备窗默认只有投屏画面。
pub let g_overlay : @base.Store[Bool] = @base.Store::new(false)

///|
/// 设备窗帮助卡片是否展开（点任意处收起）。
pub let g_help : Ref[Bool] = Ref(false)

///|
/// 鼠标视角模式：开启后鼠标在画面上移动直接映射视角。
pub let g_view_on : @base.Store[Bool] = @base.Store::new(false)

///|
/// 映射是否处于生效态（switchKey 切换）。
pub let g_map_on : Ref[Bool] = Ref(false)

///|
/// 主窗口（文件对话框要父窗口 id）。
pub let g_host : Ref[@widget.WindowHost?] = Ref(None)

///|
/// 鼠标视角拖动的上一帧位置（画布本地坐标）。
pub let g_view_pt : Ref[(Double, Double)?] = Ref(None)

///|
/// async 主任务组：每台设备的收流/控制任务都挂在它下面，GUI 退出时统一收口。
pub let g_group : Ref[@async.TaskGroup?] = Ref(None)
