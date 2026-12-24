# UI 架构（《画猫》UI 流程落地）

> 图形版：[UI架构.drawio](UI架构.drawio)（含「UI 层·架构」与「UI 流程·导航栈」两页）。
> 运行时详情：[运行时架构.md](运行时架构.md) & [运行时架构.drawio](运行时架构.drawio)。
> 复用来源：`SkiAdventure/LuaUI/UIFramework/`（掩码路由 + 屏幕栈 + 单遮罩 + 单写者服务表）。
> 本轮已定稿并落地：**主界面、选关页、`GameRoot` 运行时 UI、`ScreenHUD` 覆盖层、暂停弹窗、结算页（过关/失败）、共用换肤弹窗**；教程、商城、设置、退出确认后续接入。

## 〇、硬结论

1. **直接复用 SkiAdventure 框架**：`UIRoot` + `UINavigation` + `UIButtonRouter` + `UIState` + `UIGameBridge` + `UIConfig` + `GlobalEventBoard`。
2. **导航只有一个入口**：界面脚本只向 `UIRoot` 发 `Navigate(intent, params)` 或按钮序号，不直接动栈，不持有游戏句柄。
3. **单写者冻结门闩**：`UIGameBridge` 是 `frozen / paused` 的唯一写者；游戏侧只报状态与事件，不自行解冻。
4. **弹窗保留底层可见**：`modal` 类弹窗打开时，底层界面只挂起并停用交互/冻结游戏，**不隐藏底层画面**（新增 `hideUnderlying = false`）。
5. **换肤共用同一弹窗**：`ScreenSkin` 可从主界面或游玩中打开；若由游玩中打开，自动触发暂停，关闭后按来源恢复原进度；选中已拥有皮肤立即生效，未选关闭保留当前皮肤。
6. **稳态 0 写 / 帧**：按钮掩码由 `UIButtonRouter` 事件驱动；`OnUpdate` 仅栈顶执行，值变化才写控件。

## 一、容器与脚本层级

```text
客户端控件容器（服务器控件 · 画布）
└ UIRoot（UIRoot.lua · GlobalBlackboard.lua 唯一全局黑板）
   ├ UIMask（唯一遮罩 · 挡游戏输入，不负责变暗）
   ├ [primary 主界面宿主 · 切换销毁旧内容根]
   │ ├ ScreenHome        → ScreenHomeContainer
   │ ├ ScreenLevelSelect → ScreenLevelSelectContainer
   │ ├ GameRoot          → 关卡内容根（运行时本身就是一层 UI：Cat + 画板 + 关卡模板）
   │ └ ScreenResult      → ScreenResultContainer（过关/失败双状态）
   ├ [overlay 覆盖层 · 压在 GameRoot 之上，不挡画线]
   │ └ ScreenHUD         → ScreenHUDContainer
   └ [modal 弹窗宿主 · hideUnderlying = false · 保留底层可见]
     ├ ScreenPause       → ScreenPauseContainer
     └ ScreenSkin        → ScreenSkinContainer（主界面与游玩中共用）

（后续接入：ScreenShop / ScreenTutorial / ScreenSettings / ScreenExitConfirm）
```

- 每个界面宿主常驻并挂独立脚本（独立 Lua 沙箱），按钮不挂脚本。
- 子界面在 `OnInit` 里反向调用 `UIRoot:Invoke('RegisterScreen', name, script)` 完成登记。
- `UIConfig.lua` 集中维护模板索引、`kind`、`blocksGameInput`、`hideUnderlying`、按钮顺序表与非按钮 `Controls` 名表。

## 二、界面清单与生命周期

| 界面 ID | 类型 | 底层可见 | 挡游戏输入 | 主要控件与职责 |
| --- | --- | --- | --- | --- |
| `ScreenHome` | `primary` | — | 是 | 闯关、商城、教学、设置、退出游戏、更换皮肤 |
| `ScreenLevelSelect` | `primary` | — | 是 | 关卡列表（选择进入游玩）、返回主界面 |
| `ScreenHUD` | `primary` | — | 否 | 关卡内教学提示、暂停、更换皮肤 |
| `ScreenResult` | `primary` | — | 是 | 单内容根双状态：`win`（下一关/返回选关；**最后一关隐藏下一关**）/ `fail`（重试/返回选关） |
| `ScreenShop` | `primary` | — | 是 | 猫猫列表、详情（拥有状态）、返回主界面（后续接入） |
| `ScreenTutorial` | `primary` | — | 是 | 教程列表（随关卡段解锁）、选择已解锁教程触发回放、返回主界面（播完自动回本页） |
| `ScreenPause` | `modal` | **是** | 是 | 继续、重新开始、返回选关页 |
| `ScreenSettings` | `modal` | **是** | 是 | 音乐音量滑块、关闭（回主界面） |
| `ScreenExitConfirm` | `modal` | **是** | 是 | 取消（回主界面）、确认退出（触发 2 分钟倒计时后离开） |
| `ScreenSkin` | `modal` | **是** | 是 | 仅显示已拥有皮肤；点选立即换上并关闭回原界面；未选直接关闭保留原皮肤 |
| `ScreenLoader` | `overlay` | 覆盖 | 是 | 全局加载兜底（常规切关秒切，按需触发） |

## 三、相对 SkiAdventure 的 3 处增量改动

| # | 改动点 | SkiAdventure 现状 | RuaCat 做法 |
| --- | --- | --- | --- |
| 1 | 弹窗挂起底层 | `applyOpen` 挂起旧顶时 `SetActive(false)` | 配置增加 `hideUnderlying`（`modal` 默认 `false`）：挂起时只调 `OnSuspend` 停用交互与冻结游戏，保留底层画面可见（变暗由弹窗自身半透明底图负责） |
| 2 | 共用换肤弹窗 | 弹窗来源固定 | `UINavigation` 记录 `pausedByModal`：游玩中开 `ScreenSkin` 置 `true` 并调 `bridge.pause()`；关闭 `pop` 时仅当 `pausedByModal == true` 才调 `bridge.resume()` |
| 3 | 非按钮控件 | 只有按钮掩码路由 | `UIButtonRouter` 保持只管按钮；滑块（设置音量）、倒计时（退出确认 2 分钟）均收口在各自 `Screen*` 脚本内部 |

## 四、核心导航流转

| 触发来源 | 导航操作 | 目标 / 副作用 |
| --- | --- | --- |
| 主界面 → 闯关 | `replace` | `ScreenLevelSelect` |
| 选关页 → 选关 | `replace` | `bridge.startLevel(levelId)` → `ScreenHUD` |
| 选关页 → 返回 | `replace` | `ScreenHome` |
| 游玩中 → 暂停 | `push` | `bridge.pause()` → `ScreenPause` |
| 暂停 → 继续 | `pop` | `bridge.resume()` → 恢复 `ScreenHUD` |
| 暂停 → 重新开始 | `replace` | `bridge.restartLevel()` → `ScreenHUD` |
| 暂停 → 返回 | `replace` | `bridge.exitLevel()` → `ScreenLevelSelect` |
| 游玩中 → 过关 / 失败（黑板事件） | `replace` | `UIRoot` 优先置局终 → `ScreenResult(win / fail)` |
| 结算 → 下一关 / 重试 | `replace` | `bridge.startLevel(next / cur)` → `ScreenHUD` |
| 结算 → 返回 | `replace` | `ScreenLevelSelect` |
| 主界面 → 商城 / 教学 | `replace` | `ScreenShop` / `ScreenTutorial`（返回均 `replace ScreenHome`） |
| 教学页 → 选已解锁教程 | `play_tutorial` | 通知 `GameRoot` 回放固定轨迹；播完经黑板通知回 `ScreenTutorial` |
| 主界面 → 设置 / 退出游戏 | `push` | `ScreenSettings` / `ScreenExitConfirm`（关闭/取消 `pop` 回主界面） |
| 主界面 / 游玩中 → 更换皮肤 | `push` | 主界面仅 `push ScreenSkin`；游玩中先 `pause()` 再 `push ScreenSkin`（关闭 `pop`，必要时 `resume()`） |

## 五、反向事件（唯一例外：GlobalEventBoard）

- `level_won`（`{ levelId, isLast }`）：`UIRoot` 先置局终并冻结，再 `replace ScreenResult(win)`。
- `level_failed`（`{ levelId, reason }`）：`UIRoot` 先置局终并冻结，再 `replace ScreenResult(fail)`。
- `tutorial_finished`：同步通知 `UIRoot`，自动回到 `ScreenTutorial`。

## 六、待后续讨论

- **教程系统**：教学页解锁逻辑与固定轨迹回放。
- **商城 / 辅助入口**：`ScreenShop`、`ScreenSettings`、`ScreenExitConfirm`。
- **服务端存档**：皮肤、关卡/教程解锁的 GSTS 节点图与信号协议。
