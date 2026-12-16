# Changelog

Every notable change to Playthrough. From 0.2.0 on, release-please writes each entry from the
commit titles (`type(scope): subject`); versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.4.0](https://github.com/BlockoutGames/playthrough/compare/v0.3.0...v0.4.0) (2026-12-16)


### Features

* **serve:** a clean terminal view of the plugin and its runs ([db27821](https://github.com/BlockoutGames/playthrough/commit/db278216a5c9528931d47fa181e9a90488c15263))
* **vscode:** one-click cli install, setup walkthrough, every command ([#56](https://github.com/BlockoutGames/playthrough/issues/56)) ([b3b90e3](https://github.com/BlockoutGames/playthrough/commit/b3b90e3816a9527ffe53b2002cddf56fa9731085))


### Bug Fixes

* **backstage:** a project file's position moves the part's cframe ([db27821](https://github.com/BlockoutGames/playthrough/commit/db278216a5c9528931d47fa181e9a90488c15263))
* **cli:** line up help's columns past their longest entry ([db27821](https://github.com/BlockoutGames/playthrough/commit/db278216a5c9528931d47fa181e9a90488c15263))
* **cli:** say how to fix a missing --config file or studio path ([db27821](https://github.com/BlockoutGames/playthrough/commit/db278216a5c9528931d47fa181e9a90488c15263))


### Performance

* **backstage:** a broad phase for spatial queries, up to 5 times faster ([db27821](https://github.com/BlockoutGames/playthrough/commit/db278216a5c9528931d47fa181e9a90488c15263))

## [0.3.0](https://github.com/BlockoutGames/playthrough/compare/v0.2.1...v0.3.0) (2026-12-16)


### Features

* **backstage:** a cloud's frameRate for cheaper long simulations ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a stage thread's error fires scriptcontext.error ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a stage's clock can start at a chosen date ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a stage's game is an unpublished place ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** batched set, writes by property, listener counts ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** datetime formats with roblox's tokens in english ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** overlapparams, and query params as roblox's ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** pivots and network ownership as Roblox computes them ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** random, usersettings, float curve keys, path2d points ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** stage:fire fires a signal the engine made ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** stage:physics moves a part as physics does ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** stage.task runs a spec's code in stage threads ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** stats count writes and instances made since a mark ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** teleportoptions' reservedserverid and teleport data ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** terrain voxels, and casts that hit terrain and water ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** textbox focus, one textbox at a time ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** tweens ease, delay, reverse and repeat frame by frame ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** wedges, cylinders and mesh pieces in spatial queries ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** workspace spatial queries and collision groups ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** yielding stores, clock jumps and template port fixes ([#46](https://github.com/BlockoutGames/playthrough/issues/46)) ([fab1c46](https://github.com/BlockoutGames/playthrough/commit/fab1c46dd3cdc60a2d05affed41e6e6fc52eeecc))
* **cli:** .swap.luau files stand in for game files in studio levels ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** [coverage] combine checks minimums on every level together ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** [studio] swap builds game files from test files ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a level folder inside another's takes its own specs ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a run of every level checks the combined coverage minimums ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a world's enums, references, tree order and run-time modules ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a world's plugin global, settings() and class-wide values ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** aliases, test.each, --grep-invert and sharded coverage ([#36](https://github.com/BlockoutGames/playthrough/issues/36)) ([70dcba0](https://github.com/BlockoutGames/playthrough/commit/70dcba01957134478d34862397d70e3ce99b7164))
* **cli:** clouds shared by worlds, with messaging and memory stores ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** init sets up ai agents, doctor reports it ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** init tells agents to generate tests before writing them ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** init writes a playthrough.toml that sets nothing ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** marketplace purchases in a world ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** mutation testing with playthrough mutate ([#35](https://github.com/BlockoutGames/playthrough/issues/35)) ([46569fe](https://github.com/BlockoutGames/playthrough/commit/46569fe78f603df8caba74b0a779d339557c8d0b))
* **cli:** players, client worlds and service stand-ins for world() ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** playthrough test --watch reruns what a save touches ([#25](https://github.com/BlockoutGames/playthrough/issues/25)) ([83a7c7f](https://github.com/BlockoutGames/playthrough/commit/83a7c7fac429c62fe19990335b62345c44a74f52))
* **cli:** playthrough: ignore comments leave lines out of coverage ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** playthrough.world, an engine for unit specs ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** plugin worlds give settings().Studio with its theme ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** remotes between a server world and its client worlds ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** survey's remote specs catch stat changes with fuzzServer ([#31](https://github.com/BlockoutGames/playthrough/issues/31)) ([94212c7](https://github.com/BlockoutGames/playthrough/commit/94212c7b6c9c18f8262b7d2fda510344d5f5314a))
* **cli:** world:output keeps what a world's code printed ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** world:stub also returns the built-in it stands in for ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** worlds that wait on the spec's thread and run Studio's harness ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** build a map argument with one entry under a string key ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** check changing values by type, try richer strings ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** give modules that read the clock fake timers ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** keep calls that catch mutants, name clashes by branch ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** mark survivors that are likely equivalent mutants ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** measure the specs before and after, and say what is left ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** pass a record of functions as a mock and check its calls ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** pass made values on, and keep only calls that differ ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** run modules that need the engine in a world per test ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** search for calls that reach new code ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** search tested functions for what their specs leave unrun ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** try lists and strings as long as the lengths compared ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** try strings patterns match and arguments equal to others ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** try the edge cases of a union's first member ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** try the numbers a module compares against first ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** try the values a module reads from modules it requires ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** try untyped values as numbers and text, lists as maps ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** vary learned calls and fields of no learned type ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** write tests by running the module, --static for the old way ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **mcp:** generate_tests and coverage_gaps answer in plain text ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **mcp:** plain-text answers with only what failed, deduped and capped ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **release:** stamp the windows exe with playthrough's version and icon ([#47](https://github.com/BlockoutGames/playthrough/issues/47)) ([f1d1265](https://github.com/BlockoutGames/playthrough/commit/f1d12658b9234fa4085a4b0c7a3f7f1a7c83f67e))
* **release:** windows and linux arm builds, as rojo and lune ship ([#50](https://github.com/BlockoutGames/playthrough/issues/50)) ([1814d42](https://github.com/BlockoutGames/playthrough/commit/1814d42bbca868d51ddc2e887ab41f707a343061))
* **runtime:** client:fuzzServer fires remotes with hostile arguments ([#27](https://github.com/BlockoutGames/playthrough/issues/27)) ([cba9e3d](https://github.com/BlockoutGames/playthrough/commit/cba9e3da306523736758b6959305e0f6658143c0))
* **runtime:** datastores keep versions, key info, listing and failures ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** fake timers move the clock of each world the test made ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** mock calls keep their argument count ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** mock modules and tables, stub by arguments, strict mocks ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** Playthrough.source counts specs' own loaders in coverage ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** property-based tests with Playthrough.check and gen ([#29](https://github.com/BlockoutGames/playthrough/issues/29)) ([b750d42](https://github.com/BlockoutGames/playthrough/commit/b750d42802478a53c109e3314e8c3b9b6ad39bba))
* **runtime:** session:expectNoLeaks finds instances left behind ([#28](https://github.com/BlockoutGames/playthrough/issues/28)) ([d0e0538](https://github.com/BlockoutGames/playthrough/commit/d0e0538481484f7b47c1aa2fdcfcfe10ff2a258c))
* **runtime:** stub a global for the modules a unit spec loads ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* test generation, mocking, backstage and agent setup ([#43](https://github.com/BlockoutGames/playthrough/issues/43)) ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** run tests continuously, again on each save ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** show what generation left on its line, with a quick fix ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** snippets for mocks, stubs and worlds ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** stop a run by closing its input, not by killing it ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** tag tests by level and name the flaky ones ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** the project's own item holds unit, integration and e2e ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))


### Bug Fixes

* **backstage:** a coroutine run inside a stage thread is the stage's ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a leaving player is out of players at once ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a project's tags and attributes, as rojo builds them ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a require inside a stage thread never yields ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a signal's unknown member errors as roblox's does ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a stage thread that waits on lune fails, not vanishes ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a stage's game takes the project file's properties ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** a stub calling its own method reaches the built-in ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** an attribute keeps a whole number whole ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** an engine event's table still gives the stage's enums ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** an inputobject reads roblox's defaults, class values too ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** datatypes take the instance behind a stage instance ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** joins and spawns copy the starter scripts and pack ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** jsonencode of a cyclic table errors as roblox's does ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** match studio on easing, dates, random and terrain casts ([#45](https://github.com/BlockoutGames/playthrough/issues/45)) ([4fb1c36](https://github.com/BlockoutGames/playthrough/commit/4fb1c3620a707638c9c35f69258b76d4162a848a))
* **backstage:** os.clock moves with every read ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** parent nil on a destroyed instance is no change ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** stage modules see the spec's stubGlobal stubs ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **backstage:** starter script copies run the same files ([#44](https://github.com/BlockoutGames/playthrough/issues/44)) ([f589b1d](https://github.com/BlockoutGames/playthrough/commit/f589b1dbfa00e13b627a8ed2e7c9a45a3710b207))
* **backstage:** the backpack contract reads the backpack after respawn ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a module that failed to compile is not left loading ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a server world's game says it is not loaded, as studio's does ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a world hands out the enum items its spec names ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a world's enum items keep their enum, through stand-ins ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a world's typeof does not index a strict class's metatable ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** a world's wait on the spec's thread stops past 600 seconds ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** free worlds a unit run no longer holds ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** give each run's boot files names no earlier run used ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** give each survey's boot file a name no earlier survey used ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** inspect reads a module returned through table.freeze ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** list sends what specs print while loading to stderr ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** mount a one-file runtime by its file, as Rojo needs ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** run a file again when its Studio quits before taking it ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** serve watches on its own thread, so stopping it stops it all ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** take the world's api from the live studio build ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** unit runs load rojo's init.server and init.client scripts ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** world DateTime ToIsoDate writes whole seconds, as Roblox ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** world JSONEncode writes null for what JSON cannot hold ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** world Remove unparents descendants, fromExisting no children ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **cli:** world reparent events and json match studio's ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **genbench:** exit when done instead of waiting on modules' threads ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** an arm on a line inside a statement is left when its function ran ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** change a long list without unpacking or copying it per item ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** keep what a learning call built when a round is full ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** no test for a mutant the specs were not seen to miss ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** pass each call's returned state on, not only the first's ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** players as arguments, no hang, v5 regressions back ([#51](https://github.com/BlockoutGames/playthrough/issues/51)) ([aaa9e8f](https://github.com/BlockoutGames/playthrough/commit/aaa9e8f9b2fa13360d2b91e987df2cfa516ea84d))
* **generate:** run at most 40 calls, and no huge ones, against a mutant ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** what is left names each part of a chain once ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **generate:** what is left names the newest part of an and-chain ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **mcp:** a game log line without a message reads empty, not nil ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **mcp:** take a path inside the project given as an absolute path ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **plugin:** connecting says so when the tests cannot be listed ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **plugin:** watch turns off when a failed connect drops serve ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** a failure's line is the test's own, without runner frames ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** a TestEZ context refuses a key it already holds ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** expect.any("Instance") matches a unit-spec world's Instance ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** fake timers do not keep a finished world alive ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** free mocks nothing holds ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **runtime:** let the game's server scripts start before specs run ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **selftest:** expect the demo's 55 integration tests ([#53](https://github.com/BlockoutGames/playthrough/issues/53)) ([2e700df](https://github.com/BlockoutGames/playthrough/commit/2e700df8010c329d82341fed88e380459aaab8c4))
* **unit:** each run builds its sourcemap in a file of its own ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **unit:** wally packages load in lune, and folders with no scripts exist ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** a rerun of failed tests leaves levels with none alone ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** expect generated tests for tested functions too ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** keep reopen closed editor's key and narrow the commands ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** leave the cli's own settings and history out of the package ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))
* **vscode:** the survey hint can be turned off for good ([619a11e](https://github.com/BlockoutGames/playthrough/commit/619a11e585fab96479a567788772892ddd898e34))


### Documentation

* add recipes and a questions page, fix stale limits ([#34](https://github.com/BlockoutGames/playthrough/issues/34)) ([6c64682](https://github.com/BlockoutGames/playthrough/commit/6c64682c6938e6bbf4a56621012856c0b9c5a5f1))
* an install page for new users, with rokit or a download ([#49](https://github.com/BlockoutGames/playthrough/issues/49)) ([b914faf](https://github.com/BlockoutGames/playthrough/commit/b914fafcfb47169bef4cca211d2b0470b9f70fa8))
* group the pages in folders and split the API reference ([#33](https://github.com/BlockoutGames/playthrough/issues/33)) ([8143084](https://github.com/BlockoutGames/playthrough/commit/8143084842f60ef594ea4a95bb35c971e0a6e76e))
* move the site's tooling out of docs/ into website/ ([#32](https://github.com/BlockoutGames/playthrough/issues/32)) ([fcc2233](https://github.com/BlockoutGames/playthrough/commit/fcc2233906cc5f72c3ebd3012317e80406d8b5be))
* point the skill, snippets and roadmap at the new features ([#30](https://github.com/BlockoutGames/playthrough/issues/30)) ([7baaa4e](https://github.com/BlockoutGames/playthrough/commit/7baaa4e976ea75378019d7a8b612ca95a5ca33bb))

## [0.2.1](https://github.com/BlockoutGames/playthrough/compare/v0.2.0...v0.2.1) (2026-12-13)


### Documentation

* **action:** orange branding and a clearer marketplace description ([#23](https://github.com/BlockoutGames/playthrough/issues/23)) ([779421f](https://github.com/BlockoutGames/playthrough/commit/779421f28cc6547240b0be57a814c244c61976df))

## [0.2.0](https://github.com/BlockoutGames/playthrough/compare/v0.1.1...v0.2.0) (2026-12-13)


### Features

* **ci:** release by pull request with release-please ([#19](https://github.com/BlockoutGames/playthrough/issues/19)) ([7eafd46](https://github.com/BlockoutGames/playthrough/commit/7eafd4630f1de7e4e1751bdf7f76f076e1af1e3e))


### Miscellaneous

* **runtime:** drop the Wally package ([#18](https://github.com/BlockoutGames/playthrough/issues/18)) ([510f28b](https://github.com/BlockoutGames/playthrough/commit/510f28bdf38090e7467153a69cd0199a246dd48c))

## [0.1.1] - 2026-12-13

The first release on every channel. 0.1.0 reached only GitHub Releases (and so Rokit): its
release run stopped partway, and published releases here cannot change.

### Fixed

- The release builds every platform: `bundle --target` passed its value along with `assert`'s message.
- A release whose major tag (`v0`) the tag rules refuse warns instead of failing, so the container
  image, Wally, the Visual Studio Marketplace and Open VSX still publish.

## [0.1.0] - 2026-12-13

The first release.


### Added

- Tests generated from the code, as IntelliJ does for JUnit: `playthrough inspect <module>`
  lists a module's exported functions, methods and constructor with their parameters, types and
  lines, its types, and which spec tests cover each; `playthrough generate <module>` writes a
  test for each untested function into its spec (`tests/unit/<path>.spec.luau`), with arguments
  built from the types, edge cases per parameter type (0, negative, huge and NaN numbers, empty
  and long strings, empty tables, nil for optional parameters, both booleans, zero Roblox
  datatypes) and checks that run, with a TODO for each exact value. An existing spec only gains
  tests. `--json` on both for agents and editors; `--level`, `--member`, `--dry-run`.
- VS Code: **Go to Test or Create Test** (Ctrl+Shift+T) between a module and its specs, a
  CodeLens over each exported function ("N tests" or "Generate test"), and completion of whole
  tests for the untested functions of the module a spec requires.
- Types for end-to-end specs: a test's `session`, `session:client(n)` and locators have real
  types (`Playthrough.Session`, `ClientHandle`, `Locator`, `RecordedEvent`), so luau-lsp
  completes them and strict mode marks a misspelled method.
- End-to-end specs from the survey: `playthrough survey --targets` (with `--json`) gives a locator
  per button and text box, each remote, prompt and click target as code, and whole tests; VS Code
  completes e2e specs from it, and the MCP tool `e2e_targets` hands it to agents. `survey --write`
  also writes `ClickDetectors.e2e.luau` (each part clicked, the server sees the click) and
  `Tools.e2e.luau` (each tool equipped), and the generated specs pass `--!strict`.
- The plugin's recorder saves to disk: **Save as spec** has `playthrough serve` write the
  recording as a new spec in the e2e folder (`POST /api/save-spec`), never over a file and never
  outside the project.

- The `playthrough` command: `run`, `test`, `init`, `doctor`, `help` and `--version`. `run` builds the
  test place with Rojo, runs each spec file in its own Studio session (`--workers` side by side),
  and reports to the terminal, JUnit XML (`--junit`) and JSON (`--json`).
- The runtime: `Playthrough.spec`, `test` (with `skip`, `only` and the four hooks), `describe`
  blocks (with their own hooks, `describe.only` and `describe.skip`), `expect` with value
  matchers, locator matchers that retry, and `expect.poll`.
- `playthrough test`: unit specs (`*.spec.luau`) in Lune with the same API and the same
  scheduler as end-to-end specs; requires resolve as Roblox's require-by-string does.
- The integration level and one command for every level: `[integration]` specs (Playthrough,
  Jest-Lua or TestEZ) run on a real server with no players, all of a worker's files in one Studio
  session (`isolate = true` for one each), with the game's modules and seeded in-memory
  DataStores. `playthrough test` runs unit, integration and end-to-end specs in turn (`--unit`,
  `--integration`, `--e2e` pick), into one report whose third kind is "integration". Specs live
  in `tests/unit`, `tests/integration` and `tests/e2e` by default, or anywhere as `*.unit.luau`,
  `*.integration.luau` and `*.e2e.luau`. Studio settings moved to `[studio]` (`path`, `workers`,
  `keepLogs`). Each Studio run's phases (launch, wait, start, join, tests, teardown) are in the
  JSON results as `timings`.
- `[coverage] enabled` and `--no-coverage`; each level's last coverage stays on the report, marked
  with the run it came from, when a run doesn't measure it.
- Line coverage with `--coverage` on `run` and `test`: a Luau instrumenter that keeps line
  numbers, counters gathered from the server and every client, a terminal table, `lcov.info`,
  an HTML report and `coverageThreshold`; function coverage (calls per function) and branch
  coverage (each arm of an `if`, the implied `else` included), in the table and `lcov.info`.
- An HTML report from every `run` and `test` (`.playthrough/index.html`, `playthrough show-report`):
  one self-contained page with a dashboard, each test's error, screen, steps, trace and logs (in
  a pane beside the list on a wide screen), failures grouped by error, flaky tests, performance,
  the history of the last 30 runs (tests per run, time per run, the flakiest and the slowest
  tests) and the coverage with each file's source. `playthrough merge-reports` joins the reports of CI shards,
  coverage included.
- Coverage on the report's Coverage tab, in the same `index.html`: an overview with each total,
  its change and meter, the minimums met or missed, the trend, a comparison with any earlier run,
  the spread of files and the biggest gaps; a folder tree and a sortable, filterable table of
  every file, coloured by `[coverage] watermarks`; and each file's highlighted source with branch
  arms and keys to step through the lines not run, beside the table from 1200px wide. Coverage
  history is kept with the test history. `cobertura.xml`, `coverage-summary.json` and
  `summary.md` sit beside `lcov.info` in `.playthrough/coverage/`, and a run removes the pages
  the earlier separate coverage site left there.
- Branch coverage of `and`, `or` and if-expressions, beside `if` statements.
- The HTML report shows what changed since the last run (new failures, still failing, fixed),
  failures grouped by error, pass-rate, test and duration trends, flaky and slowest tests, each
  test's history with when it first failed and how unstable it is, expected and received diffs
  with the source around the failing line, retry attempts, a steps waterfall, filterable logs, a
  copyable command to run a test again and Open in editor; a file tree, grouping, sorting and
  keyboard shortcuts; a comparison with any kept run, an environment panel, JSON download, and
  light and dark themes. It stays quick with thousands of tests.
- The HTML report is a new app (Preact and Tailwind, built from `packages/report-app` into
  `packages/cli/src/report/bundle.luau`, so the CLI still needs no Node): a sidebar with the
  levels, a search over pages, tests and files (`Ctrl K`), a folder tree-table of the covered
  files, the open test or file in a panel that scrolls on its own to its last line, and a calmer
  look in light and dark. Old report links still open the same view. `lune run check` and CI fail
  when the committed bundle is older than the app's source.
- `playthrough list` (every spec file and test with its line, as JSON), `--test` (one test by
  its full name) and `--last-failed`.
- `playthrough completions bash|zsh|fish|powershell`.
- `--only-changed[=<ref>]` on `test` and `run`: the spec files git says changed, and those whose
  requires name a changed module. `playthrough hooks install` adds a pre-commit hook that runs it
  and a pre-push hook that runs every unit spec.
- `playthrough.toml` in sections, with many more settings: `[run]` and `[unit]` (ignore globs,
  retries, maxFailures, random order with a seed), `[coverage]` (include and exclude globs, line,
  function, branch and per-file minimums, which files to write, expression branches, history,
  watermarks), `[report]` (open on failure, title), `[terminal]`, `[ci]` (forbidOnly fails a CI
  run that has `.only`) and `[serve]`. Every setting can come from a `PLAYTHROUGH_*` variable;
  `playthrough config` shows each one and where it came from; `playthrough init` writes them all,
  commented out; the VS Code schema and the docs' table are generated from the same list. An old
  flat key says where it moved.
- The VS Code extension (`packages/vscode`): spec files and tests in the Testing view, runs of a
  file, a test or the failures, errors at their line, coverage in the editor, a schema for
  `playthrough.toml`, and snippets.
- `packages/git/runner/setup.sh`: the runner kit for macOS; `doctor --runner` checks a Mac's desktop session.
- The runner kit sets up GitLab CI runners too: `setup.ps1 -Provider gitlab` and
  `setup.sh --provider gitlab` install GitLab Runner (checked against GitLab's SHA-256 list),
  register it with a `glrt-` token passed only through the environment, and run it in the
  signed-in session (a scheduled task or LaunchAgent, never a service).
  `packages/git/runner/gitlab/playthrough.gitlab-ci.yml` adds `playthrough:unit` and
  `playthrough:e2e` jobs to include, with JUnit results, Cobertura coverage in merge request
  diffs and the coverage total.
- The runner kit gains `update` and `remove` scripts and job hooks that close a Studio a crashed
  job left open and clear old work folders, plus CI files for GitHub Actions, Azure Pipelines,
  Bitbucket and Forgejo or Gitea. Git hooks (`packages/git/hooks`, and ids for the pre-commit
  framework) run the unit specs before each commit and push.
- GitHub Actions: failures annotated on their spec line, a job summary with results and
  coverage, and a composite action (`BlockoutGames/playthrough@v0`) that installs and runs the
  executable and, on a pull request, keeps one comment with the coverage summary up to date.
- `--shard i/n` to split spec files across machines, and `--retries n` (or `retries` in
  `playthrough.toml`) to run a failed file again and report tests that then pass as flaky.
- A runner kit for CI: `packages/git/runner/setup.ps1` turns a Windows machine into a self-hosted Studio
  runner (Rokit, the GitHub runner in the user's session at log on, no sleep or lock), and
  `playthrough doctor --runner` checks a runner from inside a job.
- Studio runs in the background on Windows: Studio and its player windows start on a desktop of
  their own, so they never show or take focus, and end with the run. `--headed`, `[studio] headed`
  or `PLAYTHROUGH_STUDIO_HEADED` shows them; a machine where the desktop cannot be made shows them
  with a note.
- The Studio plugin and `playthrough serve`: a Playthrough panel that runs spec files in the
  open Studio against the game as it is, showing each test's result there and in the terminal.
  Releases attach `Playthrough.rbxm`.
- The plugin's locator picker and recorder: select a GUI element (in the Explorer, or by a click
  in a play session) for the three best locators that find it alone, as code to copy with the
  reason for each; and record a play session (buttons clicked, text typed, prompts triggered,
  parts clicked, texts checked) as a spec file to copy or save as a ModuleScript.
- Jest-Lua compatibility: `playthrough test` runs specs written for Jest-Lua unchanged (`*.spec.lua`,
  `*.test.lua(u)`, files that return nothing, `JestGlobals` by instance or as globals,
  `it.each`, `it.todo`, `xit`/`fit`), and gives every file a `script` and `game` from the
  project's sourcemap so `require(script.Parent.Module)` works in Lune. Mocks (`jest.fn`,
  `jest.spyOn`) and Jest's matchers and asymmetric matchers are in `expect` for every spec.
- TestEZ compatibility: `playthrough test` runs TestEZ specs unchanged (a `.spec` file that
  returns a function): `describe`, `it`, the FOCUS/SKIP/FIXME variants, `FOCUS()`, `SKIP()`,
  `fail()`, the four hooks with TestEZ's context, and `expect(x).to.equal(y)` with `never`, `ok`,
  `a`, `near`, `throw` and `expect.extend`, failing with TestEZ's messages. A require of `TestEZ`
  gets the adapter, and `[ci] forbidOnly` sees `FOCUS` (docs/testez.md).
- Seeded saves: a spec's `dataStores` option starts players from given saves in an in-memory
  DataStoreService (`ReplicatedStorage.Playthrough.DataStores` in the test build), and
  `session:dataStore(name)` reads what the game saved.
- Argon as well as Rojo builds the test place: `builder = "argon"` in `playthrough.toml`.
- An agent skill (`skills/playthrough/SKILL.md`) that `init` installs for Claude Code, Codex and
  other agents ([AI agents](https://github.com/BlockoutGames/playthrough/blob/HEAD/docs/tools/ai.md)).
- No other install: `playthrough init` scaffolds `tests/unit`, `tests/integration` and
  `tests/e2e` with a passing example each, a minimal `default.project.json` in a folder with no
  Rojo project, and the runtime at `DevPackages/Playthrough` when no Wally install is there, so
  specs' requires and luau-lsp's strict types work without Wally. Runs use the copy built into the
  CLI; `init` updates the written copy when it differs and `doctor` says when it does. It never
  overwrites a file and says what it left. The Wally package keeps working as before.
- Fixed: the runtime built into the CLI kept its exported types (the bundler made them local), a
  project with no scripts yet builds (Rojo's sourcemap is `null`), and the runtime type-checks
  with luau-lsp outside a Rojo sourcemap.
- Network conditions: `network = "3G"` (or `{ latency, jitter, loss }`) in a spec runs it through
  Studio's network simulator; Studio's own settings are put back after, even after a timeout.
- Traces (`--trace`, or `trace = true` in a spec): each failed test's commands with the screen
  after each, in `.playthrough/trace.html` and the JSON results.
- `expect.soft`: a failure is recorded and the test goes on, then fails at its end with every
  one; in `playthrough test` and in Studio, locator assertions included.
- Interfaces in the world: `SurfaceGui` and `BillboardGui` elements take the usual locators,
  actions and assertions; clicks land where they show through the camera.
- The world: `client:moveTo`, `triggerPrompt` for `ProximityPrompt`s and `clickPart` for parts and
  `ClickDetector`s, with real input.
- Remote events: `session:remoteEvents` and `waitForRemoteEvent` for what clients sent,
  `client:remoteEvents` for what the server sent a player, and `client:fireServer` and
  `invokeServer` to play a modified client.
- Server-only sessions (`clients = 0`): a Studio Run session with no player windows.
- Sessions with 1 to 8 players, `addClients` for late joiners, `leave`, `waitFor`, `step`, and
  client functions that run on one player's client.
- Locators: `getByText`, `getByRole`, `getByTestId`, `getByName`, Roblox selectors, `nth`,
  `first`, `last` and `filter`.
- Actions through `VirtualInput`: `click`, `dblclick`, `rightClick`, `hover`, `fill`, `clear`,
  `type`, `press`, `focus`, `scrollIntoView` and `wheel`, each waiting until its element is
  visible, enabled, still and not covered.
- Failure reports with the spec line, the player's screen as text, and the game's errors.
- Roblox's chat window and bar are hidden during tests unless a spec sets `showChat`.
- Fixtures: `test.extend({ name = function(use, context) ... end })` makes a `test` whose tests
  receive values set up before each test (setup may wait) and torn down after it, even when it
  failed. Fixtures read each other, `extend` chains, and a failing fixture is named. In unit and
  end-to-end specs.
- Snapshots: `expect(value).toMatchSnapshot(hint?)` in Playthrough and Jest-Lua specs, kept
  beside each spec in `__snapshots__/<spec>.snap.luau` as readable text, with a line diff when a
  value changes. `--update-snapshots` on `test` and `run` rewrites them; in CI a missing snapshot
  fails.
- Screen snapshots: `expect(locator).toMatchScreenSnapshot(name?)` keeps the element's outline
  (sorted, GUIDs masked, no positions) in the spec's snapshot file, with the same diff,
  `--update-snapshots` and CI rules.
- Accessibility: `expect(locator).toBeAccessible(options?)` checks text contrast (WCAG ratios),
  text size (`TextScaled` included), cut-off text and touch targets, each issue with the
  element's path; thresholds are options.
- Perf budgets: `expect(fn).toFinishWithin(seconds)` at every level, and a spec's
  `budgets = { frameTime, memory, dataSent }` measured on every client through each test, a breach
  failing it with the value, the client and when.
- Ordered stores in the in-memory DataStoreService: `GetOrderedDataStore`, integer values,
  `GetSortedAsync` with Roblox's pages, seeded from `dataStores`.
- Remo's names (`"shop.buy"`) for `fireServer`, `invokeServer` and the remote event recordings.
- Fake timers in unit specs: `Playthrough.timers` (seconds) and Jest's `jest.useFakeTimers`,
  `advanceTimersByTime`, `runAllTimers`, `runOnlyPendingTimers`, `getTimerCount` and
  `setSystemTime` (milliseconds). `task.delay`, `task.wait`, `task.defer`, `os.clock` and
  `os.time` in the modules a spec requires follow the fake clock.
- Engine stand-ins in unit specs: `Vector3`, `Vector2`, `CFrame`, `Color3`, `UDim`, `UDim2`,
  `Enum`, `Instance.new` and the other datatypes from Lune's Roblox library, and `script`,
  `game` and `workspace` built as real instances from the sourcemap, so `Instance.new` trees with
  attributes can be parented into the game.

### Fixed

- `expect(fn).toThrow()` with no message, and `.never.toThrow()`, no longer error themselves
  when `fn` throws.

[0.1.1]: https://github.com/BlockoutGames/playthrough/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/BlockoutGames/playthrough/releases/tag/v0.1.0
