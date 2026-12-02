---
name: skill-miner
description: Mine, extract, and synthesize reusable Agent Skills from past conversation logs, JSONL transcripts, Markdown chat exports, or .pi/.claude session files. Use when the user points at a conversation log file and asks to extract skills, discover recurring workflows, or convert a successful debugging/implementation session into a reusable progressive-disclosure skill.
---

# Skill Miner (Conversation-to-Skill Extractor)

Extract generalizable, repo-agnostic Agent Skills from raw conversation transcripts (`transcript.jsonl`, `.md`, `.json`, `.txt`, or `.pi` session logs) and package them into the 3-tier Progressive Disclosure structure (`SKILL.md` + `scripts/`, `references/`, `examples/`, `templates/`).

## When to Use

- The user points to a conversation transcript (`transcript.jsonl`, `transcript_full.jsonl`, `.md`, `.json`, or `.txt`) and asks to "mine skills" from it.
- You want to turn a multi-step debugging, deployment, migration, or UAT session into a reusable skill.
- You want to batch-scan multiple conversation logs to rank recurring command sequences and tool patterns.

## Step-by-Step Mining Workflow

### Step 1: Run the Conversation Miner Script
Invoke [`scripts/mine_conversation.py`](scripts/mine_conversation.py) against the target conversation log file (or directory of logs) to extract structured telemetry (user prompts, shell commands, edited file types, error-recovery loops, and candidate skill clusters):

```bash
py .agents/skills/skill-miner/scripts/mine_conversation.py \
  --input <path-to-conversation-log> \
  --output .artifacts/scratch/mined_candidates.json \
  --report .artifacts/scratch/mined_candidates.md
```

### Step 2: Filter & Anonymize Candidates
Apply the heuristics in [`references/extraction-heuristics.md`](references/extraction-heuristics.md):
1. **Separate Signal from Noise**: Discard one-off typo fixes, exploratory `ls`/`dir` checks, and project-specific variable names.
2. **Identify the Core Loop**: Look for **Trigger Intent -> Pre-flight Check -> Tool/Command Sequence -> Error Recovery / Gotcha -> Verification**.
3. **Generalize & Parameterize**: Replace hardcoded repo paths (`C:\Users\Will\Desktop\foo`), hostnames, and project slugs with `<repo-root>`, `<service-name>`, or CLI flags.

### Step 3: Draft & Review Candidate Skills
Render the candidate summary using [`templates/mined-skill-draft.template.md`](templates/mined-skill-draft.template.md), or auto-scaffold the top candidate directly with `--scaffold-into`:

```bash
py .agents/skills/skill-miner/scripts/mine_conversation.py \
  --input <path-to-conversation-log> \
  --scaffold-name <new-skill-slug> \
  --scaffold-dir dot-agents/skills
```

### Step 4: Refine & Validate
1. Refine the generated `SKILL.md` so the body stays `< 200` lines and move long reference outputs or extracted scripts into `references/` and `scripts/`.
2. Run `py .agents/scripts/lint_standards.py` to verify progressive disclosure compliance.

## On-Demand Resources

- **Extraction Heuristics & Anonymization Rules**: [references/extraction-heuristics.md](references/extraction-heuristics.md)
- **Supported Log Formats Guide**: [references/supported-log-formats.md](references/supported-log-formats.md)
- **Mined Skill Draft Template**: [templates/mined-skill-draft.template.md](templates/mined-skill-draft.template.md)
- **Conversation Miner CLI Script**: [scripts/mine_conversation.py](scripts/mine_conversation.py)

## Gotchas

- Never copy raw bearer tokens, API keys, or personal file paths from a conversation log into a distributable `SKILL.md`. The miner script automatically redacts common secret patterns, but always inspect the final Markdown before committing.
- Do not create a skill for trivial single-command tasks that the base LLM already knows (e.g., `git status`); focus on multi-step procedures, non-obvious CLI flags, and failure recovery patterns discovered the hard way during the conversation.

---

## Decision Tree: Choosing the Mining Workflow

| Input Artifact Type | Recommended Flag / Approach | Output Target |
| :--- | :--- | :--- |
| Antigravity / Claude / Pi `.jsonl` transcript | `py .../mine_conversation.py --input <file.jsonl> --report .artifacts/scratch/mined.md` | Candidate ranking table + `--scaffold-top N` |
| Markdown chat export or `.artifacts/<slug>/walkthrough.md` | `py .../mine_conversation.py --input <file.md> --report .artifacts/scratch/mined.md` | Candidate ranking table + manual or `--scaffold-top` |
| Immediately scaffold top candidate into `.agents/skills/` | Add `--scaffold-top 1 --output-dir .agents/skills` | Ready-to-edit Progressive Disclosure skill folder |

> **Black-Box Script Execution**: Always run `py .agents/skills/skill-miner/scripts/mine_conversation.py --help` first to inspect CLI options rather than reading the script source code into context.
