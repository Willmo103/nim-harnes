# Project Agent Guide (`AGENTS.md`)

This file is the always-on routing map for coding agents (`CLAUDE.md` and `GEMINI.md` may symlink here). Keep this file concise: detailed rules live in `.agents/rules/`, reusable capabilities in `.agents/skills/`, specialist personas in `.agents/agents/`, prompt templates in `.agents/prompts/`, and session outputs in `.artifacts/`.

## Required Reading (Auto-Imported Rules)

@.agents/rules/AG_01-artifact-isolation.md
@.agents/rules/DEV_01-core-engineering.md
@.agents/rules/DEV_02-self-documentation.md
@.agents/rules/DEV_03-git-and-pr-workflow.md

## Capabilities & Indexes

| Surface | Index / Location |
| :--- | :--- |
| **Rules Catalog** | [`.agents/rules/README.md`](.agents/rules/README.md) |
| **Skills Library** | [`.agents/skills/README.md`](.agents/skills/README.md) |
| **RFC Registry (`RFC_02`)** | [`docs/rfcs/README.md`](docs/rfcs/README.md) & [`docs/rfcs/0000-template.md`](docs/rfcs/0000-template.md) |
| **Developer & Test Docs (`RFC_03..04`)** | [`docs/dev/README.md`](docs/dev/README.md), [`docs/dev/invariants.md`](docs/dev/invariants.md), [`docs/dev/testing.md`](docs/dev/testing.md) |
| **Release Fragments (`RFC_03`)** | [`changelog.d/README.md`](changelog.d/README.md) |
| **Session Artifacts (`AG_01`)** | `.artifacts/<session-slug>/` |
