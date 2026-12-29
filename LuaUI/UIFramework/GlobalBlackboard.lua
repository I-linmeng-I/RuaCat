-- 单一全局黑板（实例化在 UIRoot 沙箱内，全项目唯一真值）。
-- 持有：皮肤、解锁进度、金币余额、首通记录、当前关卡 ID、局内冻结/暂停、事件订阅。
-- 注意：因为真机每个 Lua 脚本独立沙箱，其他脚本通过 rootHandle:Invoke('BBGet'/'BBSet'/...) 访问本黑板。
local M = {}

function M.new()
  local state = {
    ownedSkins = { orange = true, tuxedo = true, sakura = true },
    currentSkin = 'orange',
    unlockedLevels = { [1] = true, [2] = true },
    coins = 0,
    clearedLevels = {}, -- [关卡 ID] = true，与金币余额一起存取，独立于解锁状态
    unlockedTutorials = {},
    currentLevel = 1,
    timeScale = 1,
    paused = false,
    frozen = true,
    resultMode = 'win', -- 'win' | 'fail'
    isLastLevel = false,
  }

  local subscribers = {}

  local bb = {}

  function bb.get(key)
    return state[key]
  end

  function bb.getSnapshot()
    return state
  end

  function bb.set(key, value)
    state[key] = value
    if key == 'currentSkin' then
      bb.publish('skin_changed', { skinId = value })
    end
  end

  function bb.subscribe(handle, fnName)
    if handle == nil or fnName == nil then return end
    subscribers[#subscribers + 1] = { handle = handle, fnName = fnName }
  end

  function bb.publish(event, payload)
    for i = 1, #subscribers do
      local sub = subscribers[i]
      if sub.handle ~= nil and sub.handle.Invoke ~= nil then
        sub.handle:Invoke(sub.fnName, event, payload)
      end
    end
  end

  return bb
end

return M
