# Lua Standards

Copy `.luacheckrc`, `.luarc.json`, `stylua.toml`, and
`Mise/conf.d/20-lua.toml` into a Lua project.

The baseline targets Lua 5.4 because Luacheck 1.2.0 does not run under Lua 5.5
in this toolchain. Relax global, complexity, or test-runner settings when they
do not fit the host environment.

The standards workflow is:

```sh
mise run lua:standards
mise run lua:fmt:check
mise run lua:lint
mise run lua:test
mise run lua:standards:check
```

`lua:install` installs pinned Luacheck into `.lua_modules` with the `luarocks`
that ships with the pinned Lua, plus pinned Busted when `.busted`, `spec/`,
`specs/`, `test/`, or `tests/` is present. `lua:lint` runs Luacheck and gates
LuaLS's JSON diagnostics. `lua:test` runs Busted when one of those test markers
is present, with `src/` on `LUA_PATH` so fixtures and copied projects can
require modules by their package name.
