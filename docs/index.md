---
layout: home
title: Tests for Roblox games
description: Unit, integration and end-to-end tests for Roblox games. Real players, real clicks, a real server, in Roblox Studio, run from one command.

hero:
  name: Playthrough
  text: Tests for Roblox games
  tagline: Real players, real clicks, a real server, in Roblox Studio. Unit, integration and end-to-end, written like Playwright, run from one command.
  image:
    light: /logo-light.png
    dark: /logo.png
    alt: Playthrough
  actions:
    - theme: brand
      text: Install
      link: /guide/installation
    - theme: alt
      text: Get started
      link: /guide/getting-started
    - theme: alt
      text: See a live report
      link: https://blockoutgames.github.io/playthrough/report/
      target: _self
    - theme: alt
      text: GitHub
      link: https://github.com/BlockoutGames/playthrough

features:
  - title: Three levels, one runner
    details: Unit specs in Lune in seconds, integration specs on a Studio server, end-to-end specs with real players. The same expect and the same report.
    link: /guide/levels
  - title: Players that click
    details: Sessions, clients and locators find GUI by text or role, click, type and wait, the way a player would.
    link: /guide/writing-tests
  - title: Tests written for you
    details: inspect and generate read a module and write its specs; survey reads a whole game and writes a starting suite.
    link: /guide/generating-tests
  - title: Finds what exploiters and long sessions break
    details: fuzzServer fires every remote as a modified client would, expectNoLeaks repeats an action and catches what it leaves behind, and check tries a hundred generated inputs.
    link: /recipes/exploits
  - title: Built for AI agents
    details: An MCP server with tools to list, run, rerun and explain tests, so an agent spends its tokens on the game.
    link: /tools/ai
  - title: In your editor
    details: The VS Code extension puts every test in the Testing view, with failures and coverage in the editor. The Studio plugin runs specs in the Studio you have open.
    link: /tools/vscode
  - title: CI and a report
    details: A GitHub Action, annotations, coverage, a JUnit file and an HTML report with history, flaky tests and timings.
    link: /tools/ci
---

## Install

With [Rokit](https://github.com/rojo-rbx/rokit), from your game's folder:

```bash
rokit add BlockoutGames/playthrough
playthrough init
playthrough test
```

New to Rokit, or would rather download the program? **[Install](/guide/installation)** walks
through both, step by step, on Windows, macOS and Linux.
