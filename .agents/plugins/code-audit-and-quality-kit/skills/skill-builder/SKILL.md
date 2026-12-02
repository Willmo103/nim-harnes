---
name: skill-builder
description: Design, scaffold, refactor, and validate Agent Skills following the 3-tier Progressive Disclosure standard (agentskills.io). Use when the user asks to create a new skill, convert a monolithic prompt or bloated SKILL.md into a shallow progressive-exposure skill with references/examples/templates/scripts, or package skills into a plugin.
---

# Skill Builder (Progressive Exposure Standard)

Author modular, token-efficient Agent Skills (`skills/<skill-name>/`) where `SKILL.md` stays shallow (`< 200` lines target, `<= 350` lines max) and deep domain knowledge is loaded on demand from `references/`, `examples/`, `templates/`, and `scripts/`.

## 1. The 3-Tier Progressive Exposure Architecture

| Tier | Loaded When | Component | Token / Size Budget |
| :--- | :--- | :--- | :--- |
| **Tier 1: Discovery** | Agent startup | `SKILL.md` YAML frontmatter (`name`, `description`) | `~60–120` tokens (`description <= 1024` chars) |
| **Tier 2: Activation** | Task matches `description` | `SKILL.md` Markdown body (core workflow + links) | `< 200` lines target (`350` lines hard cap) |
| **Tier 3: Execution** | Agent follows a link or runs a tool | `references/`, `examples/`, `templates/`, `scripts/` | Unlimited (loaded strictly on demand) |

Read [`references/progressive-disclosure-spec.md`](references/progressive-disclosure-spec.md) for the complete architectural rationale and [`references/frontmatter-and-naming-rules.md`](references/frontmatter-and-naming-rules.md) for exact YAML constraints.

## 2. Standard Directory Layout

```text
<skill-name>/
├── SKILL.md              # Required: Shallow routing instructions + YAML frontmatter
├── scripts/              # Optional: Zero-dependency CLI helpers (--help, --json, shell=False)
├── references/           # Optional: Deep technical manuals, error catalogs, and FAQs
├── examples/             # Optional: Annotated end-to-end reference implementations
└── templates/            # Optional: Copy-ready boilerplate files (.html, .md, .py, .json)
```

## 3. Step-by-Step Workflow

### Step 1: Scaffold the Skill Directory
Run [`scripts/scaffold_skill.py`](scripts/scaffold_skill.py) to generate a compliant directory layout with pre-populated templates:

```bash
py .agents/skills/skill-builder/scripts/scaffold_skill.py \
  --name <kebab-case-name> \
  --description "Action-oriented summary of what the skill does. Use when the user asks to..." \
  --target-dir dot-agents/skills \
  --with-scripts --with-references --with-examples --with-templates
```

### Step 2: Author the Shallow `SKILL.md`
Follow [`templates/SKILL.template.md`](templates/SKILL.template.md):
1. Write a third-person `description` that pairs **capabilities** ("Write, lint, and explain...") with **explicit trigger phrases** ("Use when the user asks to...").
2. Keep the `SKILL.md` body focused on:
   - **When to Use** (3–5 bullet points)
   - **Quick-Start / Core Workflow** (numbered steps with concise commands)
   - **On-Demand Resource Map** (relative Markdown links to `references/`, `examples/`, `templates/`, and `scripts/`)
   - **Critical Gotchas** (top 3–5 high-impact pitfalls)

### Step 3: Populate On-Demand Subdirectories
- **Executable Scripts (`scripts/`)**: Follow [`references/script-and-template-patterns.md`](references/script-and-template-patterns.md) and [`templates/helper_script.template.py`](templates/helper_script.template.py). Every script must support `--help`, avoid `shell=True`, and exit non-zero on failure.
- **Deep Documentation (`references/`)**: Move exhaustive compiler error tables, schema specifications, and architectural deep dives into `references/<topic>.md`.
- **Code Walkthroughs (`examples/`)**: Place multi-screen production snippets in `examples/<pattern>.md` (compare [`examples/minimal-skill-example.md`](examples/minimal-skill-example.md) vs. [`examples/advanced-progressive-skill-example.md`](examples/advanced-progressive-skill-example.md)).
- **Boilerplate (`templates/`)**: Place reusable HTML forms, config manifests, or starter files in `templates/` (see [`templates/plugin.template.json`](templates/plugin.template.json)).

### Step 4: Lint & Register the Skill
1. Add the skill to the owning catalog (`.agents/skills/README.md` or `dot-agents/skills/README.md`).
2. Run the repository standards linter and adversarial auditor:
   ```bash
   py .agents/scripts/lint_standards.py
   py .agents/scripts/run_adversarial_audit.py
   ```

## 4. Reference & Asset Index

- **Specifications & Patterns**:
  - [Progressive Disclosure Specification](references/progressive-disclosure-spec.md)
  - [Frontmatter & Naming Rules](references/frontmatter-and-naming-rules.md)
  - [Script & Template Authoring Patterns](references/script-and-template-patterns.md)
- **Templates**:
  - [Starter `SKILL.md` Template](templates/SKILL.template.md)
  - [Safe Python Helper Script Template](templates/helper_script.template.py)
  - [Plugin Bundle Manifest Template](templates/plugin.template.json)
- **Examples**:
  - [Minimal Single-File Skill Example](examples/minimal-skill-example.md)
  - [Advanced Multi-Tier Progressive Skill Example](examples/advanced-progressive-skill-example.md)
