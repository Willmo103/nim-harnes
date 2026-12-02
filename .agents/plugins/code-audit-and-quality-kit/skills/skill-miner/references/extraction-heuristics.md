# Conversation Skill Extraction Heuristics & Anonymization Rules

When mining a conversation log to produce a reusable Agent Skill, apply these four filtering and synthesis heuristics.

## 1. The 4 Signals of a High-Value Skill Candidate

1. **Error-Recovery Pivots ("Hard-Won Gotchas")**:
   - Whenever a command or tool call in the transcript fails (`returncode != 0` or `status: ERROR`) and a subsequent turn succeeds by adding a flag, changing ordering, or fixing a schema constraint, record that exact delta in the skill's `## Gotchas` section.
2. **Multi-Step Command Chains (`>= 3` coordinated steps)**:
   - Sequences such as `validate -> plan -> apply -> unlock -> verify` or `sweep -> generate HTML -> parse JSON -> create issue` are prime candidates for either a `SKILL.md` workflow or a bundled `scripts/` helper.
3. **Inline One-Liner Scripts Written During the Session**:
   - If the agent wrote a `python -c "..."` or scratch script during the session to parse, lint, or transform data, promote that logic into a clean, reusable script under `scripts/<name>.py` with `argparse` and `--self-test`.
4. **Domain-Specific File Extensions**:
   - Repeated edits to specialized extensions (`.pg`, `.gq`, `.policy.yaml`, `plugin.json`, `SKILL.md`, `.mdc`) indicate a domain skill boundary.

## 2. Generalization & De-Coupling Rules

| Raw Transcript Artifact | Generalized Skill Equivalent |
| :--- | :--- |
| `C:\Users\Will\Desktop\my-repo\src\app` | `<repo-root>/src/<package>` |
| `http://192.168.1.50:8080` | `${SERVER_URL:-http://localhost:8080}` |
| `Bearer sk-live-12345...` | `${API_KEY}` (never include real tokens) |
| Specific GitHub repo `org-name/project-repo` | Auto-detected via `git config --get remote.origin.url` |

## 3. Deciding Between `SKILL.md` Body vs. Tier-3 Files

- Put the **trigger conditions**, **ordered 3–5 step workflow**, and **top gotchas** in `SKILL.md`.
- Put **extracted helper scripts** in `scripts/`.
- Put **domain syntax tables or error catalogs** discovered during the session in `references/`.
- Put **reusable HTML/JSON/Markdown skeletons** created during the session in `templates/`.
