### Fixed
- **Windows `WindowsApps` Python Execution-Alias Trap (`src/harness/config.nim`)**:
  - **Symptom**: `tests/test_harness.nim` failed `Persistent Python REPL retains state` on Windows prior to `.runtimes/` provisioning because `std/os.findExe("python3")` matched `C:\Users\<user>\AppData\Local\Microsoft\WindowsApps\python3.exe` (Microsoft Store redirector stub) ahead of the real `python.exe` interpreter.
  - **Root Cause**: Windows 10/11 registers zero-byte `AppExecutionAlias` stubs in `Microsoft\WindowsApps` on `PATH` for `python3.exe`, causing `startProcess` to exit immediately with a Store prompt instead of executing `-c <PythonReplWorkerScript>`.
  - **Resolution**: Updated `resolveRuntimeBinary` in `src/harness/config.nim` to reject `PATH` candidates containing `windowsapps` (case-insensitive) when falling back to system binaries, covered by the `Persistent Python REPL retains state, recovers from exceptions, and resets` unit test in `tests/test_harness.nim`.
