### Added
- Implemented `nim_harnes` v0.1.0: a heavily commented pure-Nim (`>= 2.4.2`) Ollama LLM agent and benchmarking harness strictly locked to `gemma4:e4b` at `http://192.168.0.116:11434`.
- Added `scripts/provision_runtimes.nims` to download and wire standalone relocatable CPython (`python-build-standalone`) and version-matched headless Chrome + ChromeDriver (`Chrome for Testing`) into Nim compile-time `{.strdefine.}` binary constants.
- Implemented four live coding tools (`python_repl`, W3C WebDriver `chrome_browser`, canonical-path sandboxed `readonly_dir_search`, and symbol-aware `tree_search`), dual agent strategies (`runReActAgent` and `runTreeSearchAgent`), isolated non-root `Dockerfile`, and a 6-task live `gemma4:e4b` benchmark suite.
