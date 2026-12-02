# Developer Architecture Guide (`docs/dev/`)

`nim_harnes` is a pure-Nim (`>= 2.4.2`) LLM agent & benchmarking harness engineered around modular vertical slices (`src/harness/`) with zero external third-party Nimble dependencies.

## Module Map

| Module | Responsibility |
| :--- | :--- |
| [`scripts/provision_runtimes.nims`](../../scripts/provision_runtimes.nims) | Compile-time NimScript provisioner that downloads standalone `python-build-standalone` + Google `Chrome for Testing` (`chrome` + `chromedriver`) into `.runtimes/` and emits `src/nim.cfg` `{.strdefine.}` binary paths. |
| [`src/harness/config.nim`](../../src/harness/config.nim) | Central `HarnessConfig` schema, compile-time `OllamaHostUrl` (`http://192.168.0.116:11434`) & `LockedModelName` (`gemma4:e4b`) locks, zero-magic-number operational bounds, and standalone binary resolution. |
| [`src/harness/types.nim`](../../src/harness/types.nim) | Shared strongly-typed conversation messages, JSON-Schema tool descriptors, server nanosecond telemetry (`OllamaTurnMetrics`), and `TreeSearchNode` records. |
| [`src/harness/ollama_client.nim`](../../src/harness/ollama_client.nim) | Synchronous Ollama `/api/version`, `/api/tags`, `/api/show`, and `/api/chat` client with structured `tool_calls` parsing. |
| [`src/harness/tools/python_repl.nim`](../../src/harness/tools/python_repl.nim) | Persistent, stateful Python 3 REPL child-process worker using Base64-framed stdin/stdout JSON envelopes and AST trailing-expression evaluation. |
| [`src/harness/tools/chrome_browser.nim`](../../src/harness/tools/chrome_browser.nim) | Zero-wrapper native Nim W3C WebDriver HTTP client speaking directly to `chromedriver` + headless `chrome` (`--headless=new`). |
| [`src/harness/tools/readonly_search.nim`](../../src/harness/tools/readonly_search.nim) | Canonicalized (`expandFilename`) read-only directory `grep` and line-numbered file inspector confined to `allowedReadRoots`. |
| [`src/harness/tools/tree_search.nim`](../../src/harness/tools/tree_search.nim) | Bounded-depth ASCII directory & multi-language code-symbol tree explorer with Best-First keyword ranking. |
| [`src/harness/agent.nim`](../../src/harness/agent.nim) | Implements both iterative `runReActAgent` and multi-branch `runTreeSearchAgent` (Best-First Tree-of-Thoughts + branch state replay). |
| [`src/harness/benchmark.nim`](../../src/harness/benchmark.nim) | Self-contained 6-task live `gemma4:e4b` benchmark orchestrator, dynamic JS HTTP fixture server, and `uat/` report generator. |
| [`src/nim_harnes.nim`](../../src/nim_harnes.nim) | CLI entrypoint (`preflight`, `selftest`, `ask`, `benchmark`). |

## Further Reading
- [Architectural Invariants](invariants.md)
- [Testing & Docker Benchmark Protocol](testing.md)
