# Frontmatter & Naming Rules (`agentskills.io` & `dot-agents`)

Every `SKILL.md` must begin with a valid YAML frontmatter block delimited by `---` on line 1.

## 1. Frontmatter Schema

```yaml
---
name: skill-name-in-kebab-case
description: >-
  Concise third-person summary of what the skill does and the exact user intents
  or file types that should trigger it.
license: MIT
compatibility: Requires Python 3.11+
metadata:
  version: "1.0.0"
  category: governance
---
```

## 2. Field Constraints

| Field | Required | Validation Rule |
| :--- | :--- | :--- |
| **`name`** | **Yes** | `1..64` characters. Must match `^[a-z0-9]+(-[a-z0-9]+)*$` (lowercase alphanumeric and single hyphens only; no leading, trailing, or consecutive `--` hyphens). **Must match the parent directory name character-for-character.** |
| **`description`** | **Yes** | `20..1024` characters. Non-empty string written in third-person. Must state both **what** the skill does and **when** to use it. Avoid unescaped colons in plain scalars (use `>-` folded block scalar if multiline). |
| **`license`** | No | SPDX license identifier (e.g., `MIT`, `Apache-2.0`) or path to license file. |
| **`compatibility`** | No | `<= 500` characters describing runtime, OS, or CLI tool prerequisites. |
| **`metadata`** | No | Key-value string map for `version`, `author`, `category`, or `tags`. |
| **`allowed-tools`** | No | Space-delimited list of pre-approved tool names for runtimes that enforce tool scoping. |

## 3. Writing High-Signal `description` Triggers

### Anti-Pattern (Too Vague)
```yaml
description: A skill for building skills.
```
*Why it fails*: Gives the agent zero guidance on progressive disclosure, refactoring, or plugin packaging.

### Gold Standard (Action + Trigger Conditions)
```yaml
description: Design, scaffold, refactor, and validate Agent Skills following the 3-tier Progressive Disclosure standard (agentskills.io). Use when the user asks to create a new skill, convert a monolithic prompt or bloated SKILL.md into a shallow progressive-exposure skill with references/examples/templates/scripts, or package skills into a plugin.
```
