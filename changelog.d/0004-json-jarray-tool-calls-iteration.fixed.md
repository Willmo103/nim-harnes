### Fixed
- **`std/json` `pairs()` `JArray` AssertionDefect on Ollama `tool_calls` (`src/harness/ollama_client.nim`)**:
  - **Symptom**: On the first live `gemma4:e4b` tool call inside Docker (`B01`), `nim_harnes` crashed with `AssertionDefect: json.nim(847, 3) 'node.kind == JObject' : pairs() can not iterate a JsonNode of kind JArray`.
  - **Root Cause**: In Nim's `std/json`, a two-variable loop `for idx, item in jsonNode:` resolves to `json.pairs(JsonNode)` (which iterates `JObject` string keys and asserts `node.kind == JObject`), unlike `seq[T]` where `pairs()` yields `(int, T)`.
  - **Resolution**: Replaced `for idx, item in tcNode:` with indexed iteration `for idx in 0 ..< tcNode.len: let item = tcNode[idx]`, extracted `parseChatResponseJson`, and added a dedicated unit regression test in `tests/test_harness.nim`.
