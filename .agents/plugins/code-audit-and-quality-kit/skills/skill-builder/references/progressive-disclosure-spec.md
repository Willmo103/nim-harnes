# Progressive Disclosure Specification for Agent Skills

The **Progressive Disclosure** (or **Progressive Exposure**) pattern is the foundational architectural standard of `agentskills.io` and `dot-agents`. It solves context-window degradation by partitioning skill knowledge into three strict loading tiers.

## Why Monolithic Skills Fail

When a single `SKILL.md` file exceeds 350–500 lines by embedding every possible code example, FAQ, and schema table inline:
1. **Activation Cost Explodes**: Activating two or three heavy skills consumes 15,000+ tokens before the agent reads a single source file.
2. **Instruction Dilution ("Lost in the Middle")**: Critical execution guardrails and gotchas get buried between 200-line copy-paste code blocks.
3. **Maintenance Drift**: Updating a script or HTML template requires editing fenced code blocks inside `SKILL.md` rather than a real testable file.

## The Three Tiers Explained

### Tier 1: Discovery (Startup Metadata)
- **What loads**: Only the `name` and `description` fields from `SKILL.md` YAML frontmatter.
- **Token cost**: `~60–120` tokens per installed skill.
- **Design rule**: Treat `description` as a deterministic routing classifier. If `description` is vague (`"Helps with databases"`), the agent will either miss activations or false-trigger on unrelated tasks.

### Tier 2: Activation (Shallow `SKILL.md` Body)
- **What loads**: The Markdown body of `SKILL.md`, injected only after the agent decides the skill matches the current user prompt.
- **Line budget**:
  - **Ideal target**: `60–180` lines.
  - **Warning threshold**: `250` lines.
  - **Hard ceiling**: `350` lines (enforced by `.agents/scripts/lint_standards.py`).
- **Design rule**: Include only the core workflow sequence, essential CLI invocations, top gotchas, and a clear table or list of relative links into Tier 3 files.

### Tier 3: Execution (On-Demand Subdirectories)
- **What loads**: Individual files under `references/`, `examples/`, `templates/`, or `scripts/` when the agent explicitly calls `read_file` or `run_command`.
- **Subdirectory responsibilities**:
  - `references/`: Reference manuals, compiler error code tables, protocol specs, and design FAQs.
  - `examples/`: Complete, runnable code patterns and domain recipes.
  - `templates/`: Boilerplate files that the agent copies or renders into the user's workspace.
  - `scripts/`: Standalone executable scripts that perform complex validation, parsing, or scaffolding outside the LLM context window.

## Refactoring Checklist: Converting a Bloated Skill to Progressive Exposure

1. **Extract Code Blocks > 40 Lines**: Move large multi-function examples out of `SKILL.md` into `examples/<use-case>.md` or `references/<topic>.md`, leaving a 10–15 line minimal quick-start in `SKILL.md`.
2. **Extract Static Boilerplate**: Move inline HTML, JSON schemas, or starter files into `templates/`.
3. **Extract Validation Logic**: Replace long prose checklists ("Manually verify that every JSON key matches...") with an executable script in `scripts/`.
4. **Verify Relative Links**: Confirm every extracted file is linked from `SKILL.md` using a clean relative path (e.g., `` `[Label](references/file.md)` ``).
