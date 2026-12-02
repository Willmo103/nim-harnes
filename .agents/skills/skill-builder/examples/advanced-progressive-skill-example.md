# Advanced Multi-Tier Progressive Skill Example

When a domain involves complex SDK rules, multiple production patterns, and automated validation (such as `decision-models` or `skill-builder`), split the skill across all three progressive disclosure tiers.

## Directory Structure

```text
decision-models/
├── SKILL.md                               # Tier 1 & 2: < 220 lines (mental model, primitive table, quick-start)
├── references/                            # Tier 3: Deep reference docs loaded on demand
│   ├── design_principles_and_faq.md       # Confidence math, benchmarks, and architectural FAQ
│   └── production_patterns.md             # 64-question log grading, DB column derivation, multimodal triage, dynamic catch
└── scripts/                               # Tier 3: Out-of-context validator
    └── validate_decision_calls.py         # Static & payload validator with --self-test
```

## Why This Layout Works

1. **Startup (Tier 1)**: Only `name: decision-models` and the 45-word `description` are injected (`~75` tokens).
2. **Activation (Tier 2)**: When the user asks to write a `typesafe_sdk` classifier, the agent loads `SKILL.md` (`~180` lines) containing the `TypeSafeClient` setup, the `Choice` / `Score` / `Noul` comparison table, and a 30-line quick-start.
3. **Deep Dive (Tier 3)**: If the user specifically asks for a 64-question log grader or dynamic `try/except` handler, the agent follows the link to `references/production_patterns.md`. Before finishing, the agent runs `scripts/validate_decision_calls.py` without loading the validator's source code into context.
