import full from 'genshin-ts/configs/eslint/full.mjs'

export default [
  // LuaUI 是客户端 Lua 侧：业务 lua 不受 ESLint 管辖，tools/ 下是 vendored 的模拟器（Node 工程）
  { ignores: ['LuaUI/**'] },

  ...full
]
