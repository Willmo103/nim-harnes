# Supported Conversation Log Formats (`mine_conversation.py`)

The `mine_conversation.py` script auto-detects and parses four common agent conversation log formats:

## 1. Antigravity / Brain JSONL Transcripts (`transcript.jsonl` / `transcript_full.jsonl`)
- Line-delimited JSON objects with keys: `step_index`, `type` (`USER_INPUT`, `PLANNER_RESPONSE`, `TOOL_RESPONSE`), `content`, `thinking`, and `tool_calls`.
- Extracts user prompts, tool names (`run_command`, `write_file`, `edit_file`), command lines, modified file paths, and error steps.

## 2. Claude Code / `.pi` Session JSONL Logs (`*.jsonl`)
- Line-delimited JSON events containing `role` (`user`, `assistant`, `tool`), `message`, `content` blocks (`tool_use`, `tool_result`, `text`), and bash execution records.

## 3. Structured JSON Conversation Exports (`*.json`)
- JSON arrays or objects with `messages`, `turns`, or `steps` arrays.

## 4. Markdown / Plain-Text Chat Exports (`*.md`, `*.txt`)
- Parses fenced code blocks (` ```bash `, ` ```powershell `, ` ```python `), file path mentions, heading boundaries, and error tracebacks (`Traceback`, `[ERROR]`, `FAIL`).
