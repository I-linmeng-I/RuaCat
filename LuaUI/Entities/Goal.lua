-- Goal.lua：通关矩形实体。碰猫后经唯一全局黑板发布 level_won。
local rootHandle = nil
local finished = false

function OnEntityReady(root, _gameRoot, _levelDef, _ctl)
  rootHandle = root
  finished = false
end

function OnCollideEntity(otherKind, _info)
  if finished or otherKind ~= 'Cat' then return end
  finished = true
  if rootHandle ~= nil and rootHandle.Invoke ~= nil then
    rootHandle:Invoke('BBPublish', 'level_won', {})
  end
end
