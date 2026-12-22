# Draw Cat 物理参数与手感还原

> 来源：Poki 版 `https://poki.com/zh/g/draw-cat`（作者 usaya），Unity **6000.3.27f2** WebGL 构建。
> 数据提取方式：Addressables bundle 反序列化（UnityPy），见 `LuaUI/tools/drawcat-ref/`。
> 用途：还原原版「画线控制猫」的手感。参数是**真实序列化字段**，不是观察拟合。

## 1. 游戏架构（从 MonoScript 类名反推）

75 个 C# 类名可直接从 bundle 的 `MonoScript` 读出。核心类：

| 类 | 职责 |
| --- | --- |
| `Cat` | 猫的主控：移动/绘制/缩短/朝向回正/碰撞反馈 |
| `CatBody` | 猫的身体分段，共 4 段（`partType` 0,0,2,2） |
| `Wheel` | 轮子（猫的滚动） |
| `ProceduralZiplineRope` | 程序化绳索 |
| `FixedCenterOfMass` | 固定质心（物理稳定性） |
| `Stage` / `GoalLine` / `CheckPoint` | 关卡 |
| `GridSnap` | 网格对齐 |
| `Gimmick*` | 各类机关（`GimmickFan`、`GimmickPiston`、`GimmickBeltConveyor` 等） |

**结论：猫是分段刚体 + 关节，不是单刚体。** 这是「画线控制身体形状」的机制基础。

## 2. Cat 的序列化字段（全量数值）

```
defaultMoveSpeed              3.0       // 默认移动速度
drawMoveSpeed                 8.0       // 绘制时移动速度
longDrawNormalDuration        0.5       // 长按绘制常规时长
longDrawTimeCompression       1.1       // 长按绘制时间压缩
drawMoveEaseStrength          1.0       // 绘制移动缓动强度
drawMoveEaseDuration          0.3       // 绘制移动缓动时长
shortenMoveSpeed              20.0      // 缩短速度
angleReturnMagnification      2.0       // 朝向回正倍率
splineOffset                  0.1       // 样条偏移
centerOfMassOffsetY           0.0       // 质心 Y 偏移
goalJumpPower                 3.0       // 终点跳跃力度
goalJumpInterval              1.0       // 终点跳跃间隔
swimSpeed                     0.1       // 游泳速度
drawMoveVibrationInterval     0.1       // 绘制移动振动间隔
collisionSEInterval           5.0       // 碰撞音间隔
coyoteTime                    0.15      // 土狼时间
stallCheckDistance            0.6       // 卡住判定距离
stallProgressRatio            0.3       // 卡住判定进度比
stonePushGraceTime            0.4       // 推石宽容时间
stonePushProgressDistance     0.02      // 推石进度距离
stonePushProgressAngle        1.0       // 推石进度角度
dominoPushGraceTime           0.4       // 推多米诺宽容时间
dominoPushProgressAngle       1.0       // 推多米诺进度角度
stallKnockbackImpulse         2.0       // 卡住击退冲量
collideEffectLifetime         1.0       // 碰撞特效寿命
maxVelocityChangePerStep      5.0       // 每步最大速度变化 ← 限速步进
deadReleaseImpulse            1.5       // 死亡释放冲量
deadReleaseTorque             0.75      // 死亡释放扭矩
squashAmountX                 0.15      // 压扁 X
squashAmountY                 0.2       // 压扁 Y
squashDuration                0.35      // 压扁时长
squashFrequency               18.0      // 压扁频率
mergePopDuration              0.25      // 合并弹出时长
mergePopScale                 (1.25, 0.75) // 合并弹出缩放
waterSoundMinInterval         0.6
waterSoundStableDuration      0.1
```

### 引用关系

- `carBodies` → 4 个 `CatBody`（`partType`: 0, 0, 2, 2）
- `joint` → 一个 Joint2D（猫的分段连接）
- `wheels` → 2 个 `Wheel`
- `lineRenderer` / `splineRenderer` → 同一个 LineRenderer（绘制线）

## 3. 刚体与碰撞参数

- `Rigidbody2D` 40 个：常规 `mass=1.0, gravityScale=1.0`
- 轻量（猫身/轮子）：`mass 0.15~0.4, gravityScale 1.35~1.7`
- 重物/机关：`mass 40~150`（`SleepingMode=2` 不睡眠）
- 重力基准 Unity 默认 `Physics2D.gravity = (0, -9.81)`
  → 猫段重力量级 `-9.81 × 1.35~1.7 ≈ -13.2 ~ -16.7`
- `CircleCollider2D` 60 个：半径 0.67（触发区）/0.6/0.75/1.05/0.54/0.38/0.58
- `BoxCollider2D` 31 个、`PolygonCollider2D` 40 个、`CapsuleCollider2D` 1 个
- `HingeJoint2D` 7 个（`UseMotor` 用于门/摆）、`FixedJoint2D` 1 个（硬连接）
- `PhysicsMaterial2D` 2 个：`m_FrictionCombine=1`（Average）

## 4. 手感要点（可复现的规律）

1. **分段刚体 + 关节**：4 段 `CatBody`，靠关节维持链状。
2. **速度步进限幅**：`maxVelocityChangePerStep = 5.0`。
3. **土狼时间** `0.15`：离开地面后的宽容。
4. **绘制线用样条**，`splineOffset = 0.1`。
5. **重力倍率 1.0~1.7**，猫身 mass 0.15~0.4（很轻）。
6. **压扁/合并弹出是程序化动画**（非骨骼）。

## 5. 手感验证场景（模拟器）

`LuaUI/sim-workspace/` 下：

| 文件 | 说明 |
| --- | --- |
| `physics.lua` | 纯 Lua 2D 物理模拟（无引擎物理）：4 段刚体 + 距离约束 + 线段碰撞 |
| `drawcat-physics.json` | 模拟器存档（`qxqy-simulator-save` v4），含全屏 cursor + 模板 + 脚本 |
| `../../tools/drawcat-ref/gen_scene.py` | 存档生成器，改完 Lua 重跑即可同步 |

场景参数取自上表的数值：`GRAVITY 9.81 × CAT_GRAVITY_SCALE 1.7`、`BODY_COUNT 4`、
`SEGMENT_LENGTH 0.5`、`MAX_VELOCITY_CHANGE 5.0`、`COYOTE_TIME 0.15`、`ANGLE_RETURN 2.0`。

### 模拟器踩坑（实测）

1. **`InstantiateClientUIControl` 在 `OnInit` 阶段返回 nil** —— 必须在 `OnStart` 或之后调用。
   （源码：`if (phase === 'OnInit' || phase === 'OnDestroy') return null`）
2. **`script:EnableUpdate(true)` 必须在 `OnStart` 里显式调用** —— 默认 `updateEnabled = false`，
   不调 `OnUpdate` 根本不会派发。
3. **控件方法是冒号调用**（`c:SetVisible(true)`），用点号会报 `boolean expected, got no value`。
4. **Lua 5.3 没有 `math.atan2`** —— 用 `math.atan(y, x)`（两参数形式）。
5. **`/api/open` 的存档列表在启动时扫描一次**，新建/改名的存档要重启模拟器才会被发现。
6. **HTTP API**：`POST /api/open {path}`、`POST /api/play {action:start|get|stop}`，
   `get` 带 `args:{inspect:true}` 可拿运行树（含实例化控件坐标）。

### 验证方法

```bash
python LuaUI/tools/drawcat-ref/probe_play.py
```

脚本会：加载存档 → 启动试玩 → 读运行树里 4 段猫身的 `anchoredPositionX/Y` → 隔 0.5s 再读，
确认位置随物理推进而变化。

## 6. 还没拿到的（需要运行时/反编译）

- `StageData` 是 base64 加密（5720 字符），关卡布局解不开。
- 猫关节的 Joint2D 具体类型未在引用字段中指明。
- 绘制线的采样间距/最大长度应在 `Cat.Update` 里（wasm 内），不在序列化字段。

## 7. 参考

- 原始参数 JSON：`LuaUI/tools/drawcat-ref/mono_all/Cat_*.json`
- 物理组件汇总：`LuaUI/tools/drawcat-ref/drb.log`
- 参数文档：`LuaUI/tools/drawcat-ref/draw-cat-parameters.md`
- 参考项目（千星奇域已完成项目，用于确认模拟器用法）：
  `D:\SourceCode\genshin\SkiAdventure\LuaUI\`（`sim-workspace/build-demo-save.mjs`）
