-- 按钮路由：先退订旧监听，再按当前状态表重新绑定并同步 raycastTarget。
local State = require('UIFramework/UIState')

local M = {}

local function findButton(screenObject, name, screenId)
  local ctl = screenObject:GetChild(name)
  if ctl == nil then
    error('UI 按钮缺失: ' .. tostring(name) .. ' @ ' .. tostring(screenId))
  end
  return ctl
end

function M.apply(screenRuntime, screenObject, state)
  M.clear(screenRuntime)
  local listeners = {}

  for i = 1, #state do
    local entry = state[i]
    local ctl = findButton(screenObject, entry.button, screenRuntime.id)
    local enabled = entry.enabled ~= false
    pcall(function() ctl.raycastTarget = enabled end)
    pcall(function() ctl:SetVisible(entry.visible ~= false) end)
    if enabled then
      local idx = i
      local fn = function()
        if screenRuntime.dispatchClick ~= nil then
          screenRuntime.dispatchClick(idx)
        end
      end
      ctl:AddCursorEventListener(Enum.CursorEventType.CursorDown, fn)
      listeners[#listeners + 1] = { ctl = ctl, fn = fn }
    end
  end

  screenRuntime.buttonListeners = listeners
  screenRuntime.buttonMask = State.maskOf(state)
end

function M.clear(screenRuntime)
  local old = screenRuntime.buttonListeners or {}
  for i = 1, #old do
    local item = old[i]
    if item.ctl ~= nil and item.fn ~= nil then
      pcall(function()
        item.ctl:RemoveCursorEventListener(Enum.CursorEventType.CursorDown, item.fn)
      end)
    end
  end
  screenRuntime.buttonListeners = {}
  screenRuntime.buttonMask = 0
end

return M
