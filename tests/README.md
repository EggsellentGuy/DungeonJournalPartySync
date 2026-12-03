# Local smoke tests
From the repository root, with Lua 5.4 installed:

```sh
lua tests/sim_test.lua
lua tests/ui_test.lua
```

The scripts use mock APIs. They do not prove compatibility with the actual WoW Forever client or visual layout. The UI test exercises mock widgets, not real rendering.
