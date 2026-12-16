# fixtures

Small games Playthrough tests itself against.

`demo/` is a Rojo project with a few screens (a shop with a scrolling list, a name form, a
counter only the server changes) and the specs in `demo/e2e/` that drive them. `lune run
selftest` builds the executable and runs them in Studio. Rename
`demo/e2e/Failing.e2e.luau.example` to see what a failure report looks like. `demo/survey.json`
is what `playthrough survey` found in it; `lune run mcpsize` measures the MCP tools' answers on it.

`jest/` is a project written for Jest-Lua: specs in `__tests__` that require by instance and
return nothing. `tests/cli/unit/jest.spec.luau` runs it through `playthrough test`'s runner; run
`playthrough test` inside it to see the report.

Add a screen here when a new feature needs one, with a spec that uses the feature.
