# Repository Guidelines

This template bootstraps a Genshin-TS project. Maintain it with user workflow and compile outputs in mind.

## Memory (READ THESE FILES FIRST)

持久化记忆在 `D:\SourceCode\genshin\genshin-memo\`。**repo memory 不会自动注入上下文，必须主动读**：

- `doc-structure.md` —— 文档放哪、报错先读哪份、标题与来源标记规范
- `gsts-code-style.md` —— 注释与常量规范、容错与性能铁律
- `verify-workflow.md` —— 验证命令、产物路径、工具链坑
- `node-graph-pitfalls.md` —— 节点图语义坑（能编译但行为不对）
- `client-platform-pitfalls.md` —— 客户端平台坑（真机没反应 / 控件 / Lua）
- 协作规则在 `.github/agents/`（junction → memo `agents/`）：`plan.agent.md`（只出方案）、`coder.agent.md`（实现）、`reviewer.agent.md`（审查）
- 通用架构参考：`架构/` 与 `设计讨论/` 下的 `启动引导.md`、`任务栈.md`、`系统管理器.md`、`UI框架.md`、`表现层-渲染框架.md`、`表现层.md`

## Efficiency Rules (CRITICAL)

- **正常实现 / 讨论不查团队资料**（`D:\SourceCode\genshin\teamai-genshin`）。仅节点图报错或行为异常时查，先看 `docs\ek-ep-symptom-index\symptoms-zh.md`。
- **权威顺序：官方文档站（`https://act.mihoyo.com/ys/ugc/tutorial`，落地页，按需跳 `detail/<id>`）> `teamai-genshin` > GSTS 文档 + 本仓库文档**。GSTS 与团队 Lua 文档**都没写**时查官方站。
- **写代码前不做长查证链**：读当前文件 → 直接写 → `npm run typecheck` → `npx gsts --noinject`（不注入地图）→ 读 IR `.json` 确认。
- **探索多文件用 `Explore` subagent**，避免主对话里大量串行搜索。
- **并行发起独立调用**。

## Project Positioning

RuaCat 是一个原神千星奇域项目，参考 [Draw Cat](https://poki.com/zh/g/draw-cat) 的益智玩法：玩家画线条把猫咪身体延长（或变成对应形状），让猫咪跳跃、爬行、躲避障碍并到达终点。

- 分工：用户只负责实现；关卡设计与美术资源不由用户负责。
- 玩法与架构细节在用户主导设计后写入 `技术文档/`。

## Workflow

协作角色来自 `.github/agents/`（junction → `genshin-memo\agents`），按顺序接力：

1. `plan` —— 只出方案、不改文件；先讨论并确认架构与取舍。
2. `coder` —— 按已确认的方案实现并做验证。
3. `reviewer` —— 审查改动。

用户主导设计；未确认的方案不抢先实现。

## Read First
- `README.md`: full usage flow, constraints, and global function cheat sheet.
- `README_ZH.md`: Chinese template guide and terminology reference when working in Chinese.
- `docs/EDITOR_BOUNDARIES.md`: English decision rules for code-vs-editor responsibilities.
- `docs/EDITOR_BOUNDARIES_ZH.md`: Chinese boundary rules and preferred editor terminology.

## Layout
- `src/graphs/main.ts`: server node graph; receives the `JumpPressed` signal sent from Lua
- `src/lua/hud.ts`: client control script (Lua entry) for the HUD container
- `src/lua/lib/`: ordinary TS modules used by Lua entries
- `src/lua/tsconfig.json`: Lua type environment (the root `tsconfig.json` excludes `src/lua`)
- `src/resources/signals.ts`: signal definitions shared by node graphs and Lua; regenerated from the map's signal manager when `inject` runs
- `gsts.config.ts`: compile config (entries/outDir/inject)
- `dist/`: build outputs (generated)
- `README.md`: user guide
- `CLAUDE.md`: AI rules

## Typical Workflow
1. Update the NodeGraph ID in `src/graphs/main.ts`
2. Add `inject` in `gsts.config.ts` when needed
3. Run `npm run dev` for incremental compile

## Hard Rules
- Prefer implementing gameplay logic in code, but do not assume editor-authored resources already exist.
- Separate every substantial feature into `code changes` and `editor setup required`.
- Call out blockers clearly when a requested feature needs editor work first.
- When responding in Chinese, prefer the wording and domain terms from `README_ZH.md` and `docs/EDITOR_BOUNDARIES_ZH.md`.
- Update `entries` when adding new entry files.
- Entry events use `g.server({ id }).on(...)`; same ID entries merge automatically.
- `gstsServer*` must be top-level and only allow a single trailing `return`.
- Avoid Promise/async/recursion/JSON/Object in graph scope.
- Conditions must be `boolean`; use `bool(...)` when needed.
- Use `bigint` for integer ops; avoid modulo/bitwise on `number`.
- `while(true)` is capped; use timers or explicit counters.
- Empty arrays must have inferable element types.
- Logging: use `print(str(...))` or `console.log(x)` (single argument).
- Use type helpers when needed: `int/float/str/bool/vec3/configId/prefabId/entity`.

## Node Graph Variables
- Declare with `g.server({ variables: { ... } })`.
- Read/write via `f.get` / `f.set`, keep types aligned.

## Debugging Outputs
- `.gs.ts`: verify compiled node calls
- `.json`: verify connections and types
- `.gia`: final injectable output

## Common Scripts
- `npm run dev`
- `npm run build`
- `npm run maps`
- `npm run backup`

## Reference Definitions
- Search function/event comments in `node_modules/genshin-ts/dist/src/definitions/`.

## Client Lua
- Lua code lives in `src/lua` with its own tsconfig; the root tsconfig excludes it and the default `full.mjs` ESLint selects the Lua rules there automatically. Never mix Lua code into node graph files.
- Keep `g` imported from `genshin-ts/runtime/core`. Entry code goes inside `g.clientControlScript(lua => { ...; return { onStart() {}, methods: {} } })`; listeners (`lua.onSignal`, `lua.onVariable`, `lua.onKey`, `lua.onCursor`) are written at the callback root.
- `self` is the mounted control in Lua (an entity in node graphs). Keep `self`, `send`, `console` and the timer functions as globals. Host APIs are under `lua.script`, `lua.game`, `lua.Enum`, `lua.Color`, `lua.helper`; find controls with `lua.helper.findControl` / `requireControl` and other mounts with `lua.helper.findScript<typeof Entry>(...)`.
- Signals come from `src/resources/signals.ts`, regenerated from the map's signal manager on injection; add new signals in the editor rather than only in that file. Send with `send(Signal.X, ...)`, receive in node graphs with `g.server(...).onSignal(Signal.X, ...)`. Signals sent by node graphs with `send` / `f.sendSignal` do not reach Lua; send to Lua scripts with `sendLua(player, Signal.X, ...)` or `sendLuaAll(Signal.X, ...)`.
- Modules imported by both node graphs and Lua hold neutral types, constants and pure functions only; write shared integer constants as numbers and use `int()` at the node graph call site.
- For native `.lua` modules, keep a matching `.d.ts`; use `this: void` for plain functions and `LuaMultiReturn` for multiple results.
- No browser/Node APIs, promises or bigint in Lua. Use explicit boolean conditions and `undefined`; prefer dense arrays. Follow the editor and build diagnostics instead of suppressing them.
- Editor setup the code depends on (the control, the signal, mounting `lua/hud`) is listed under "Before the first run" in `README.md`. Injection copies Lua files into `external_lua_file` but never mounts them.
- Check with `npm run typecheck` (includes `gsts lua check`) and `npm run lint`. Full guide: https://gsts.moe/doc/lua (Chinese: https://gsts.moe/zh/doc/lua).

## Project Entries (入口 ↔ 节点图 ID)

| 入口 | 类型 | ID / 挂载 |
| --- | --- | --- |
| `src/graphs/main.ts` | 服务器节点图 | `1073741825`（`g.server({ id: 1073741825 })`） |
| `src/lua/hud.ts` | 客户端控件脚本（TS → Lua） | 挂到 HUD 容器节点 |
| `src/resources/signals.ts` | 节点图与 Lua 共用信号定义 | 注入时按编辑器信号管理器重新生成 |

## Commands

| 命令 | 用途 |
| --- | --- |
| `npm run typecheck` | 类型检查 + `gsts lua check`（首选快速验证） |
| `npm run lint` | ESLint 检查 |
| `npx gsts --noinject` | 只编译不注入地图；读 `dist/` 的 `.gs.ts` / `.json` 验证 |
| `npm run dev` | 增量编译（配置 `inject` 后会注入地图） |
| `npm run build` | 全量编译（会注入，别随便跑） |

## 编辑器侧待办（代码注入造不出来）

首次运行前按 `README_ZH.md` 的「首次运行前」在编辑器里完成：

1. 新建服务器节点图（默认 ID `1073741825`，与 `src/graphs/main.ts` 对齐；保持为空或名称以 `_GSTS` 开头）。
2. 信号管理器添加信号 `JumpPressed`（整数参数 `count`），与 `src/resources/signals.ts` 一致。
3. 新建 HUD 容器，里面放名为 `Title` 的文本框。
4. 在 `gsts.config.ts` 配好 `inject`（`gameRegion` / `playerId` / `mapId`，需先有保存过的地图）；`npm run dev` 后把 Lua 输出文件夹添加为脚本映射，再把 `lua/hud` 挂到 HUD 容器。

客户端 Lua 只能由创作者提供、文档里查不到的 ID：控件模板索引、脚本映射 ID、图片资产 ID、容器节点索引（填到 `LuaUI/Constant.lua` 或对应业务脚本）。

## LuaUI（客户端 Lua 约定）

- `src/lua/` 是脚手架默认的 TS → Lua 客户端脚本入口；`.lua-defs/` 是 LuaLS 类型定义（IDE 补全 / 悬停签名，不参与编译上传，**不要搬进 `LuaUI/`**）。
- 直接手写的客户端 `.lua` 统一放 `LuaUI/`；`LuaUI/test/` 与 `LuaUI/tools/` 是固定工具目录，**不要放业务脚本，也不要给里面的文件建脚本映射**。
- 宿主控件用 `script.object` 取，不要用 `game.GetClientUIRoots()`。
- `.luarc.json` 改完需重载 VS Code 窗口才生效。
- 本地只验逻辑；帧率 / 承载上限以真机为准。

## 项目文档

- `技术文档/框架.md`：框架落地实现（协议、数据结构、约束、流程、数值）
- `技术文档/玩法.md`：项目专属玩法规则与内容设计
- `技术文档/设计讨论.md`：方案取舍与演进
- 通用机制与踩坑只写 memo，不在本项目重复。

## Skills

来源：`.agents/skills/`（Windows junction，指向 `D:\SourceCode\skills`，不复制文件）。**不要手改链接里的文件**，更新源仓库即可。

- 插件仓 `D:\SourceCode\skills\skills`（`.claude-plugin/plugin.json`）
  - `skills/engineering/*`：`ask-matt`、`code-review`、`codebase-design`、`diagnosing-bugs`、`domain-modeling`、`grill-with-docs`、`implement`、`implement-spec`、`improve-codebase-architecture`、`pr`、`prototype`、`research`、`retro`、`setup-matt-pocock-skills`、`tdd`、`to-spec`、`to-tickets`、`triage`、`wayfinder`、`wizard`
  - `skills/productivity/*`：`grill-me`、`grilling`、`handoff`、`teach`、`to-questionnaire`、`wait-what`、`writing-for-agents`
- 目录仓 `D:\SourceCode\skills\agent-skills-hub`（`skills/*`）：`typescript-expert`、`modern-javascript-patterns`、`systematic-debugging`、`verification-before-completion`、`lint-and-validate`、`clean-code`、`error-handling-patterns`
- 单技能仓 `D:\SourceCode\skills\simplify-codebase`：`simplify-codebase`
