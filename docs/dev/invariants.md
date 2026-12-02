# Standing Architectural Invariants (`docs/dev/invariants.md`)

1. **Single Ollama Endpoint (`http://192.168.0.116:11434`)**:
   - Defined in `config.OllamaHostUrl` and enforced prior to every socket call by `validateHarnessConfig`. Any attempt to point `HarnessConfig.ollamaHost` elsewhere raises `HarnessConfigError`.
2. **Single Permitted Model (`gemma4:e4b`)**:
   - Defined in `config.LockedModelName` and enforced by `validateHarnessConfig`. No fallback or alternative model identifier may be queried.
3. **Self-Contained Standalone Tool Binaries**:
   - Inside isolated Docker builds, neither `python3` nor `chromium` is installed from OS package repositories. All three tool binaries (`python3`, `chrome`, `chromedriver`) are fetched from official portable upstream archives (`python-build-standalone` and `Chrome for Testing`) by `scripts/provision_runtimes.nims` and wired via Nim `{.strdefine.}` flags.
4. **Inescapable Read-Only Directory Whitelist**:
   - `readonly_dir_search` and `tree_search` resolve symlinks and `..` segments via `expandFilename` on the deepest existing ancestor and check segment-exact prefixes (`normCand == normRoot or normCand.startsWith(normRoot & "/")`), blocking `..` escapes, symlink escapes, and prefix-collision sibling directories (`/repo` vs `/repo_secret`).
5. **Bounded Outputs & Subprocess Teardown**:
   - Every tool output is capped by `HarnessConfig.maxToolOutputBytes` (`12,000` bytes default), and every stateful subprocess (`python3`, `chromedriver`, fixture HTTP server) is cleaned up deterministically via `defer:`.
