---
name: artifact-isolation
description: Enforce strict per-session artifact creation, storage, and isolation inside the .artifacts/ directory for all coding projects.
trigger: always_on
---

# Rule AG_01: Session Artifact Isolation

- Every transient artifact, implementation plan, interactive feedback form, and walkthrough generated during an agent session must be stored inside the `.artifacts/` directory.
- Each user session or task must use its own isolated sub-folder under `.artifacts/` with a descriptive kebab-case slug (e.g., `.artifacts/update-project-rules/`). Transient scratch files belong in `.artifacts/scratch/` (or inside the session folder).
- Required session files inside `.artifacts/<session-slug>/`:
  - `user_prompt.txt`: Verbatim user input initiating the session.
  - `implementation-plan.md`: Initial technical roadmap and architecture plan.
  - `user-feedback_1.md`, `user-feedback_2.md`, etc.: Logged iterative feedback from the user.
  - `walkthrough.md`: Final summary and verification output of the implemented solution.
  - `after_action_breakdown.md`: Post-task debrief detailing all actions taken in pursuit of the goal, including:
    - A report of commands executed, files explored, setbacks encountered, and how errors were resolved from the agent's point of view. This is a play-by-play execution report from the view of the agent developer plugging away at the code.
    - A blog-style first-person engineering debrief ("DevBlog" entry) summarizing lessons learned during this stage of development.
