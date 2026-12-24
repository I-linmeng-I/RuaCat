-- 状态表掩码派生（Lua 5.3 无需位运算符，用 2 的幂算术）。
local M = {}

function M.maskOf(state)
  local mask = 0
  local bit = 1
  for i = 1, #state do
    local entry = state[i]
    if entry ~= nil and entry.enabled ~= false then
      mask = mask + bit
    end
    bit = bit * 2
  end
  return mask
end

function M.hasBit(mask, index)
  local bit = 2 ^ (index - 1)
  return (mask % (bit * 2)) >= bit
end

return M
