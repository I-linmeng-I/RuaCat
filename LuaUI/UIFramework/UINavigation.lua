-- 屏幕栈 + 原子转换 + 重入防护队列。
-- 相对 SkiAdventure 的增量：
--   1. hideUnderlying = false：弹窗（modal）挂起底层时不隐藏底层画面（保留半透明可见）。
--   2. pausedByModal：共用换肤弹窗从游玩中打开时自动暂停，关窗 pop 时自动恢复。
--   3. overlay（ScreenHUD）：与 primary（GameRoot）伴生显示，不进主栈冲突。
local M = {}

local function cloneStack(stack)
  local out = {}
  for i = 1, #stack do out[i] = { id = stack[i].id } end
  return out
end

local function cloneTargets(list)
  local out = {}
  for i = 1, #list do out[i] = { id = list[i] } end
  return out
end

function M.new(bb, getScreen, screenConfig)
  local nav = {
    bb = bb,
    getScreen = getScreen,
    config = screenConfig,
    stack = {},
    pending = {},
    transition = nil,
    blocker = nil,
    rootHandle = nil,
    activeOverlay = nil,
    pausedByModal = false,
  }

  local function invoke(handle, name, ...)
    if handle ~= nil and handle.Invoke ~= nil then
      return handle:Invoke(name, ...)
    end
  end

  local function createContent(id)
    local rt = nav.getScreen(id)
    local cfg = nav.config[id]
    if rt == nil or cfg == nil or rt.object == nil then return nil end
    if cfg.template == nil or cfg.template == 0 then
      error('UI 界面模板未配置: ' .. tostring(id))
    end
    local content = game.InstantiateClientUIControl(cfg.template, rt.object)
    rt.content = content
    content:SetActive(true)
    return content
  end

  local function destroyContent(id)
    local rt = nav.getScreen(id)
    if rt == nil or rt.content == nil then return end
    if rt.content.alive ~= false then
      game.DestroyClientUIControl(rt.content)
    end
    rt.content = nil
  end

  local function closeEntry(id, keepContent, keepVisible)
    local rt = nav.getScreen(id)
    if rt == nil then return end
    if keepContent then
      invoke(rt.handle, 'OnSuspend')
      if rt.content ~= nil and not keepVisible then
        rt.content:SetActive(false)
      end
    else
      invoke(rt.handle, 'OnClose')
      rt.open = false
      destroyContent(id)
    end
  end

  local function openEntry(id, params)
    local rt = nav.getScreen(id)
    if rt == nil then return end
    if rt.content == nil then createContent(id) end
    rt.content:SetActive(true)
    rt.open = true
    local p = {}
    if type(params) == 'table' then
      for k, v in pairs(params) do p[k] = v end
    end
    p.rootHandle = nav.rootHandle
    p.content = rt.content
    invoke(rt.handle, 'OnOpen', p)
  end

  local function resumeEntry(id)
    local rt = nav.getScreen(id)
    if rt == nil then return end
    if rt.content == nil then createContent(id) end
    rt.content:SetActive(true)
    invoke(rt.handle, 'OnResume', rt.content)
  end

  local function syncOverlay(baseScreenId)
    local cfg = baseScreenId and nav.config[baseScreenId] or nil
    local wantOverlay = cfg and cfg.overlay or nil
    if nav.activeOverlay == wantOverlay then return end
    if nav.activeOverlay ~= nil then
      closeEntry(nav.activeOverlay, false, false)
      nav.activeOverlay = nil
    end
    if wantOverlay ~= nil then
      nav.activeOverlay = wantOverlay
      openEntry(wantOverlay, {})
    end
  end

  local function setBlocker()
    local top = nav.stack[#nav.stack]
    local cfg = top and nav.config[top.id] or nil
    local blocked = cfg ~= nil and cfg.blocksGameInput == true
    if nav.blocker ~= nil then
      nav.blocker:SetActive(blocked)
      pcall(function() nav.blocker.raycastTarget = blocked end)
    end
  end

  local function applyFreeze(paused)
    nav.bb.set('paused', paused)
    local inGame = false
    for i = 1, #nav.stack do
      if nav.stack[i].id == 'GameRoot' then inGame = true break end
    end
    nav.bb.set('frozen', (not inGame) or paused)
  end

  local function applyStack(targets, params, mode)
    local old = nav.stack
    local oldTop = old[#old]
    local newStack

    if mode == 'push' then
      newStack = cloneStack(old)
      for i = 1, #targets do newStack[#newStack + 1] = { id = targets[i] } end
    elseif mode == 'pop' then
      newStack = cloneStack(old)
      if #newStack <= 1 then return end
      newStack[#newStack] = nil
    else
      newStack = cloneTargets(targets)
    end

    local newTop = newStack[#newStack]
    local newTopCfg = newTop and nav.config[newTop.id] or nil
    local keepUnderlyingVisible = (newTopCfg ~= nil and newTopCfg.hideUnderlying == false)

    local keep = {}
    for i = 1, #newStack do keep[newStack[i].id] = true end

    local handled = {}
    for i = #old, 1, -1 do
      local id = old[i].id
      if not handled[id] then
        handled[id] = true
        if not keep[id] then
          closeEntry(id, false, false)
        elseif oldTop ~= nil and id == oldTop.id and (newTop == nil or newTop.id ~= id) then
          closeEntry(id, true, keepUnderlyingVisible)
        end
      end
    end

    nav.stack = newStack

    -- 底层界面根据新栈顶的 hideUnderlying 决定是否保持可见
    for i = 1, #nav.stack do
      local rt = nav.getScreen(nav.stack[i].id)
      if rt ~= nil and rt.content ~= nil then
        local isTop = (i == #nav.stack)
        if isTop or keepUnderlyingVisible then
          rt.content:SetActive(true)
        else
          rt.content:SetActive(false)
        end
      end
    end

    -- 伴生覆盖层（GameRoot → ScreenHUD）始终跟着底层 primary 走
    syncOverlay(nav.stack[1] and nav.stack[1].id or nil)

    if newTop ~= nil then
      local rt = nav.getScreen(newTop.id)
      if rt ~= nil and not rt.open then
        openEntry(newTop.id, params)
      else
        resumeEntry(newTop.id)
      end
    end
    setBlocker()
  end

  local function isInGame()
    return nav.stack[1] ~= nil and nav.stack[1].id == 'GameRoot'
  end

  local function process(entry)
    local intent = entry.intent
    local params = entry.params or {}
    local action = intent.action

    if action == 'home' then
      nav.pausedByModal = false
      applyStack({ 'ScreenHome' }, params, 'replace')
      applyFreeze(false)
    elseif action == 'level_select' then
      nav.pausedByModal = false
      applyStack({ 'ScreenLevelSelect' }, params, 'replace')
      applyFreeze(false)
    elseif action == 'start_level' then
      local levelId = intent.levelId or nav.bb.get('currentLevel') or 1
      nav.bb.set('currentLevel', levelId)
      nav.pausedByModal = false
      applyStack({ 'GameRoot' }, { levelId = levelId }, 'replace')
      applyFreeze(false)
    elseif action == 'restart_level' then
      local levelId = nav.bb.get('currentLevel') or 1
      nav.pausedByModal = false
      -- 先切空/销毁旧 GameRoot，再重新实例化当前关卡模板
      applyStack({ 'GameRoot' }, { levelId = levelId, forceReload = true }, 'replace')
      local rt = nav.getScreen('GameRoot')
      if rt ~= nil and rt.open then
        closeEntry('GameRoot', false, false)
        openEntry('GameRoot', { levelId = levelId })
      end
      applyFreeze(false)
    elseif action == 'pause' then
      local top = nav.stack[#nav.stack]
      if top ~= nil and top.id == 'ScreenPause' then return end
      nav.pausedByModal = true
      applyFreeze(true)
      applyStack({ 'ScreenPause' }, params, 'push')
    elseif action == 'resume' then
      local top = nav.stack[#nav.stack]
      if top == nil or top.id ~= 'ScreenPause' then return end
      nav.pausedByModal = false
      applyStack({}, params, 'pop')
      applyFreeze(false)
    elseif action == 'open_skin' then
      local top = nav.stack[#nav.stack]
      if top ~= nil and top.id == 'ScreenSkin' then return end
      if isInGame() and not nav.bb.get('paused') then
        nav.pausedByModal = true
        applyFreeze(true)
      end
      applyStack({ 'ScreenSkin' }, params, 'push')
    elseif action == 'close_skin' then
      local top = nav.stack[#nav.stack]
      if top == nil or top.id ~= 'ScreenSkin' then return end
      local shouldResume = nav.pausedByModal and isInGame()
      nav.pausedByModal = false
      applyStack({}, params, 'pop')
      if shouldResume then
        applyFreeze(false)
      end
    elseif action == 'result' then
      nav.pausedByModal = false
      nav.bb.set('resultMode', intent.mode or 'win')
      nav.bb.set('isLastLevel', intent.isLast == true)
      applyFreeze(true)
      applyStack({ 'ScreenResult' }, intent, 'replace')
    else
      local mode = intent.mode or 'replace'
      applyStack(intent.target or {}, params, mode)
    end
  end

  local function drain()
    if nav.transition ~= nil then return end
    while #nav.pending > 0 do
      local e = table.remove(nav.pending, 1)
      nav.transition = e
      process(e)
      nav.transition = nil
    end
  end

  function nav.request(intent, params)
    nav.pending[#nav.pending + 1] = { intent = intent, params = params }
    drain()
  end

  function nav.getTop()
    return nav.stack[#nav.stack]
  end

  function nav.updateTop(dt)
    if nav.transition ~= nil then return end
    -- GameRoot 在 Playing 且未冻结时推进（即使 ScreenHUD 作为 overlay 在上层）
    if isInGame() and not nav.bb.get('frozen') then
      local gr = nav.getScreen('GameRoot')
      if gr ~= nil and gr.handle ~= nil then
        invoke(gr.handle, 'OnUpdateTick', dt)
      end
    end
    local top = nav.getTop()
    if top ~= nil and top.id ~= 'GameRoot' then
      local rt = nav.getScreen(top.id)
      if rt ~= nil and rt.handle ~= nil then
        invoke(rt.handle, 'OnUpdateTick', dt)
      end
    end
    if nav.activeOverlay ~= nil then
      local ov = nav.getScreen(nav.activeOverlay)
      if ov ~= nil and ov.handle ~= nil then
        invoke(ov.handle, 'OnUpdateTick', dt)
      end
    end
  end

  return nav
end

return M
