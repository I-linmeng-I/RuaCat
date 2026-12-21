# CLAUDE.md

This file guides AI to write/modify code and docs in this template. Focus on a compileable, injectable, and verifiable user workflow.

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

## 项目专用信息

入口 ↔ 节点图 ID 表、命令、编辑器侧待办、LuaUI 约定、`## Skills` 技能清单统一维护在 `AGENTS.md`（唯一来源，这里不重复）。

## Read First
- `README.md`: complete usage flow, constraints, and global function cheat sheet.
- `README_ZH.md`: Chinese template guide and terminology reference when working in Chinese.
- `docs/EDITOR_BOUNDARIES.md`: English decision rules for code-vs-editor responsibilities.
- `docs/EDITOR_BOUNDARIES_ZH.md`: Chinese decision rules and preferred editor terminology.

## Compilation Flow (Debugging)
1. TS -> `.gs.ts` (node function call form)
2. `.gs.ts` -> IR `.json` (nodes and connections)
3. IR -> `.gia` (injectable output)

If something is wrong, compare `.gs.ts` and `.json` first.

## Scope and Principles
- Focus on user-facing steps; explain why when needed.
- Provide alternatives for edge semantics (e.g., explicit conversions).
- Do not edit `dist/` outputs by hand.
- Prefer code for runtime logic, but explicitly list editor-authored prerequisites whenever a feature depends on them.
- Do not infer editor capabilities from API names alone when local editor references are available.

## Scope Rules (Critical)
- Top-level scope: OK to use npm/local files for precompute; do not call `g.server` or `gsts` runtime APIs here.
- Node graph scope (`g.server().on(...)` / `gstsServer*`): only a supported TS subset.
  - Common APIs have type hints (events, entities, Math/Vector3, etc).
  - If string concat/native objects fail, move to top-level precompute.

## gstsServer Constraints
- Only top-level `gstsServer*` functions are recognized.
- Params must be identifiers (no destructuring/default/rest).
- Only a single trailing `return <expr>` is allowed.
- Calls only inside `g.server().on(...)` or another `gstsServer*`.

## Syntax and Type Guidance
- Conditions must be `boolean`; use `bool(...)` if needed.
- `number` is float, `bigint` is int; use `bigint` for integer ops.
- Lists/dicts must be homogeneous; mixed types will fail.
- Empty arrays may not infer a type; add a typed placeholder.
- `dict(...)` is read-only; use graph variables for mutable dicts (`f.get` / `f.set`).
- `Object.*` / `JSON.*` are usually unsupported in graph scope; precompute or use `raw(...)` (compiler ignores, JS semantics).
- No Promise/async/await or recursion (errors or ESLint warnings).
- `while(true)` is capped; use timers or explicit counters.

## Timers
- Use `setTimeout` / `setInterval` (milliseconds).
- Compiler builds timer pools; override with `// @gsts:timerPool=4`.
- `setInterval` <= 100ms triggers a performance warning.
- Timer callbacks support by-value captures; dict captures are not supported.

## Global Function Preferences
- Logging: prefer `print(str(...))` or `console.log(x)` (single argument only).
- Type helpers: `int/float/str/bool/vec3/configId/prefabId/guid/faction/entity`.
- Collections: `list('int', [...])`, `dict(...)` (read-only).
- Unity-style APIs: `Math` / `Mathf` / `Vector3` / `Random` / `GameObject`.
- Global entities: `player(1)` / `stage` / `level` / `self`.

## Variables and Language Hints
- `g.server({ variables: { ... } })` declares graph variables with typed `f.get` / `f.set`.
- `g.server({ lang: 'zh' })` enables Chinese event names and function aliases.

## Hard Rules
- For any non-trivial feature, state:
  - what can be implemented in code now
  - what still requires manual editor setup
- Components are editor-authored unless verified otherwise.
- Normal timers can be created in node graphs; global timers must be defined in the editor first.
- Prefab creation uses existing authored prefab resources; it does not replace asset authoring.
- Shop, currency, backpack, UI layout/control groups, signal definitions, text bubbles, minimap markers, and ability units usually require editor setup first.
- When responding in Chinese, prefer the terminology used in `README_ZH.md` and `docs/EDITOR_BOUNDARIES_ZH.md`.

## Common Commands
- `npm run dev`: incremental compile (auto inject if configured)
- `npm run build`: full compile
- `npm run maps`: list maps

## Look Up Function/Event Notes
- Search `node_modules/genshin-ts/dist/src/definitions/` with keywords.
- Chinese and English alias keywords are supported.
- If local editor reference docs are available in the workspace, use them as the preferred source for editor-side behavior.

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
