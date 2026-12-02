---
name: dev-01-core-engineering
description: Core engineering philosophy covering modular vertical-slice architecture, schema migrations, CLI/service patterns, zero error masking, and configuration transparency.
trigger: always_on
---

# Rule DEV_01: Core Development Rules & Engineering Philosophy

All code written in the repository must follow these foundational engineering rules.

## 1. Modular Vertical-Slice Architecture
- Design each package or service module as a clean, cohesive boundary owning its schemas, routes/handlers, CLI commands, and domain logic.
- Avoid tight circular dependencies across sibling modules; share cross-cutting types and settings exclusively through an explicit core/config schema module.

## 2. Database & Schema Migration Standards
- Pair database access layers with strict typed validation models (e.g., Pydantic, SQLModel, Prisma, or typed Rust/Go structs).
- Never perform silent or ad-hoc database column mutations without registering an explicit, idempotent schema migration step in the project's database module.

## 3. CLI + Service Launcher Pattern
- Expose service startup, configuration inspection, and maintenance tasks through the project's CLI entrypoint.
- Long-running server or worker processes must support clean background/daemon execution and graceful signal shutdown (`SIGINT` / `SIGTERM`).

## 4. No Symptom Patching & Zero Error Masking
- **Strict Prohibition**: NEVER swallow exceptions (`except Exception: pass`), comment out failing test assertions, or return dummy empty collections to hide underlying failures.
- When a route, external API call, parser, or database operation fails, trace the root cause back to the upstream contract or payload mismatch and fix it cleanly.

## 5. UI & Report Theme Consistency
- Follow the target repository's existing design system and CSS tokens when editing UI views.
- When generating standalone developer/UAT HTML forms or when a repository has no existing palette, default to the clean **Solarized Light** (`#fdf6e3` background, `#eee8d5` cards, `#586e75` text) and **Retro Dark** (`#002b36` background, `#073642` cards, `#93a1a1` text) palette with `#cb4b16` (orange) and `#2aa198` (turquoise) accents.

## 6. Configuration Transparency & Zero Magic Numbers
- **Rule**: *Whenever an operational limit or tunable parameter is introduced, expose it in the central configuration module/schema and document it for operators and agents.*
- Do not scatter arbitrary hardcoded constants (batch sizes, top-k cutoffs, crawl limits, pagination counts, timeouts, or retry thresholds) inside business logic. Centralize them in the project's configuration object with documented defaults and environment variable overrides.
