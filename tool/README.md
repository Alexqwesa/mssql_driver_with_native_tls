# Development tools

Run these `mssql_driver_with_native_tls` development tools from the repository
root so package imports and relative paths resolve correctly. They aren't
part of the public API. Avoid importing them in applications.

## Native TLS build scripts

The desktop scripts also run the helper's C++ tests before installing it.

| Script | Output |
| --- | --- |
| `tool/build_native.ps1` | `native/bin/windows-x64/mssql_tls.dll` |
| `tool/build_native.sh` | `native/bin/linux-x64/libmssql_tls.so` |
| `tool/build_android_native.sh` | `dist/android/<abi>/libmssql_tls.so` |
| `tool/build_apple_native.sh` | `dist/macos/...` and `dist/ios/...` dylibs |

### Windows dependencies

- Visual Studio 2022 with the **Desktop development with C++** workload
  (`C:\Program Files\Microsoft Visual Studio\2022\Community\Common7\Tools\VsDevCmd.bat`)
- CMake ≥ 3.24 on `PATH`
- Ninja on `PATH`
- Native Windows Perl. Build OpenSSL 3.5.10 in the x64 Visual Studio
  developer shell with `.\tool\build_openssl_windows.ps1`.

### Linux dependencies

- C++ compiler (`g++` / `clang++`)
- CMake ≥ 3.24, Ninja, OpenSSL 3.5.10 or newer development libraries
- On openSUSE, the script auto-detects `/usr/lib64/libcrypto.so` when needed.
  Override with `OPENSSL_ROOT_DIR`, `OPENSSL_CRYPTO_LIBRARY`, `OPENSSL_SSL_LIBRARY`.

### Run

```powershell
.\tool\build_native.ps1
# optional: .\tool\build_native.ps1 -Configuration Debug
```

```bash
bash tool/build_native.sh
# optional: bash tool/build_native.sh Debug
```

For Android, set `ANDROID_NDK_HOME` and run `tool/build_android_native.sh`.
On macOS with Xcode, `tool/build_apple_native.sh` builds macOS arm64 and x64
libraries plus iOS device and simulator libraries.

The hook defaults to the pinned release. Set `local_only` to use staged
files that match the pins. For a custom runtime build, supply an absolute
`MSSQL_TLS_LIBRARY` and the corresponding `MSSQL_TLS_LIBRARY_SHA256`.
The manual native-assets workflow builds the precompiled helpers for
every platform listed under *Native TLS helper* in the README. See
[DEV_README.md](../DEV_README.md) for pinning and publishing instructions.

## `full_tests.ps1` / `full_tests.sh`

Both scripts build the native helper, run offline Dart tests, start SQL Server
containers, and run `test/live`.

```powershell
.\tool\full_tests.ps1
```

```bash
bash tool/full_tests.sh           # live stack on 14334/14335
bash tool/full_tests.sh --matrix  # 2017/2019/2022/2025 matrix
```

Both scripts verify the local Docker target. They generate a disposable
SQL password by default and test the helper they just built. The debug
and benchmark tools require the same verified local test environment.

## `profile_bench.dart`

Use `profile_bench.dart` to time SQL Server round trips. It measures how long
it takes to open and close a connection, run queries with and without RPC
parameters, decode common SQL Server types, and buffer or stream multiple
rows. It also measures DML, transaction overhead, and sequential and concurrent
pool queries.

Most operations run a few times before timing begins. The tool reports the
average time in microseconds and the total elapsed time for each operation.

### Run directly

Start the [live test pair](../README_TESTS.md) and supply the same test-only credentials. The benchmark connects with
`encrypt: false`, so run it only against a trusted local development server.

#### PowerShell

```powershell
$env:MSSQL_LIVE_TESTS = '1'
$env:MSSQL_HOST = "127.0.0.1"
$env:MSSQL_PORT = "14334"
$env:MSSQL_USER = "sa"
$env:MSSQL_PASSWORD = $env:MSSQL_SA_PASSWORD
$env:MSSQL_DATABASE = "master"

dart pub get
dart run tool/profile_bench.dart
```

#### Bash

```bash
export MSSQL_LIVE_TESTS=1
export MSSQL_HOST=127.0.0.1
export MSSQL_PORT=14334
export MSSQL_USER=sa
export MSSQL_PASSWORD="${MSSQL_SA_PASSWORD:?Set the disposable test credential}"
export MSSQL_DATABASE=master

dart pub get
dart run tool/profile_bench.dart
```

A typical timing line includes the iteration count, average, and total.

```text
mssql driver profiling benchmark
host=127.0.0.1:14334  iterations=30  warmup=5

── 2. Simple query — SELECT 1 (no params) ─────────────
  30 × query SELECT 1: avg 850µs  (25ms total)
```

Timings depend on SQL Server load, network latency, Docker or VM overhead,
CPU power management, and whether you use JIT or a compiled executable.

### Run with the profiler

Each measured operation emits a `dart:developer` timeline event so you can
group CPU time by driver operation.

```bash
devtools-profiler run \
  --hide-sdk \
  --hide-runtime-helpers \
  --method-table \
  --cwd . \
  -- dart run tool/profile_bench.dart
```

In PowerShell, use backticks for line continuation.

```powershell
devtools-profiler run `
  --hide-sdk `
  --hide-runtime-helpers `
  --method-table `
  --cwd . `
  -- dart run tool/profile_bench.dart
```

Look for these labels in the timeline.

- Connections and simple queries use `connect+close` and `query SELECT 1`.
- RPC queries use `query w/ int param`, `query w/ string param`,
  `query w/ DateTime param`, and `query w/ 5 mixed params`.
- Decode labels identify the SQL type.
- Compare `query 100 rows buffered` with `queryStream 100 rows`.
- Writes and transactions use `execute INSERT`, `transaction callback`,
  and `begin+commit`.
- Pool queries use `pool sequential` and `pool concurrent`.

### Comparing changes

Keep the Dart SDK, SQL Server version, host, and database the same. Leave the
server otherwise idle and run each revision several times. Compare medians
or distributions across runs. If a slowdown repeats, use the profiler to
investigate.

To reduce startup and JIT effects, compile the tool before measuring.

```bash
dart compile exe tool/profile_bench.dart -o build/profile_bench
./build/profile_bench
```

On Windows, build and run the executable with PowerShell.

```powershell
dart compile exe tool/profile_bench.dart -o build/profile_bench.exe
.\build\profile_bench.exe
```

If you deploy both ways, compare `dart run` results separately from compiled
executable results.

### Benchmark limitations

The small sample sizes suit interactive profiling. They can't support general
performance claims. Each timing covers the full client/server round trip,
including network and server work. Both affect concurrent pool queries.

The DML and transaction tests create temporary tables that disappear when
the connection closes. The multi-row test reads `master.dbo.spt_values`,
which is common on SQL Server installations. Don't use it as application data.

Run the unit and live integration tests separately to check protocol
correctness.

## Adding another tool

Keep each tool self-contained and runnable from the repository root. Document
its command and required environment variables here. Make it clear whether the
tool changes data or only reads it.

Read credentials and endpoints from environment variables. Never hardcode
production hosts or secrets. Print the configuration without passwords or
tokens, and close connections and pools in `finally` blocks.
