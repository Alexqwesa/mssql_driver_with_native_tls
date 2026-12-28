# Testing mssql_driver_with_native_tls

See [DEV_README.md](DEV_README.md) for builds, releases, and pins.
[`test/README.md`](test/README.md) lists what each suite covers and which
scenarios need infrastructure outside the Docker matrix.

## Offline tests

```powershell
dart test
```

Dart skips `test/live/**` unless you set `MSSQL_LIVE_TESTS=1`.

## Native TLS C++ tests

CTest runs an in-memory client and server against the native OpenSSL ABI.
It checks the handshake, extracts the peer certificate, and sends an
encrypted request and response.

The manual **Release native assets** workflow builds and tests self-contained
Windows x64 and Linux x64 helpers. It also cross-compiles Android `arm64-v8a`,
`armeabi-v7a`, and `x86_64` helpers and builds macOS arm64/x64 and iOS device
and simulator helpers. Each helper links OpenSSL statically.

Flutter smoke tests check that release bundles include the helper and can
initialize TLS on Windows, Linux, Android, macOS, and the iOS Simulator.
The workflow uploads `mssql-tls-*` artifacts, pins their hashes, and attaches
the ZIPs with `SHA256SUMS` to the GitHub release. Ordinary package tags reuse
the pinned assets.

### Windows (`tool/build_native.ps1`)

- Visual Studio 2022 with the C++ desktop workload (`VsDevCmd.bat`)
- CMake ≥ 3.24
- Ninja
- Native Windows Perl for the pinned OpenSSL 3.5.10 build

```powershell
# From an x64 Visual Studio developer shell
.\tool\build_openssl_windows.ps1
.\tool\build_native.ps1
```

The script builds the shared library, runs the C++ CTest suite, and copies
`mssql_tls.dll` to `native/bin/windows-x64/`.

### Linux

Install a C++ compiler, CMake, Ninja, and OpenSSL 3.5.10 or newer development libraries.

```bash
bash tool/build_native.sh
```

To run the same steps manually, use CMake and CTest directly.

```bash
cmake -S native -B build/native -G Ninja -DBUILD_TESTING=ON
cmake --build build/native
ctest --test-dir build/native --output-on-failure
mkdir -p native/bin/linux-x64
cp -f build/native/libmssql_tls.so native/bin/linux-x64/
```

## Android native TLS helper

Android loads `libmssql_tls.so` through the platform linker. For manual
packaging, copy each helper from the `mssql-tls-android` release asset to
the matching ABI directory in your Flutter or Android app.

```text
android/app/src/main/jniLibs/arm64-v8a/libmssql_tls.so
android/app/src/main/jniLibs/armeabi-v7a/libmssql_tls.so
android/app/src/main/jniLibs/x86_64/libmssql_tls.so
```

For a local build, install Android NDK r27 or a compatible NDK, CMake, Ninja,
Perl, Make, and curl. The script downloads OpenSSL 3.5.10 and verifies its
SHA-256 hash before compiling. It links OpenSSL and the C++ runtime statically.

```bash
export ANDROID_NDK_HOME=/path/to/android-ndk
bash tool/build_android_native.sh
```

The script writes the helpers to `dist/android/<abi>/`. OpenSSL doesn't use
Android's Java trust store. Set `trustedCertificateFile` or
`trustedCertificateDirectory` to PEM roots the app can read. Use
`trustServerCertificate: true` only for local development and controlled tests.

## Full SQL Server matrix

`tool/full_tests.ps1` on Windows and `tool/full_tests.sh --matrix` on Linux
build the native helper and run the offline Dart tests. For each SQL Server
version (2017, 2019, 2022, and 2025), they start two containers, one with
optional TLS and one with forced TLS, and run `test/live` once. The scripts
leave the containers running for reuse.

```powershell
.\tool\full_tests.ps1
```

```bash
bash tool/full_tests.sh --matrix
```

On Linux, omit the flag to run the smaller live stack.

```bash
bash tool/full_tests.sh
```

Each runner generates a fresh test password unless you supply a dedicated
`MSSQL_SA_PASSWORD` in its environment. For repeat runs with the same
containers, keep the same disposable credential in your local secret store.
Compose requires this variable even for teardown. Confirm the Docker
context and container identities before removing disposable resources.

The matrix uses ports 14170/14171 (2017), 14190/14191 (2019), 14220/14221
(2022), and 14250/14251 (2025). You can run it alongside the smaller stack
on 14334/14335.

The live test gate accepts only the local Docker socket or named pipe, the
expected loopback port mappings and labelled disposable containers without
database mounts. Remote hosts and unrelated SQL instances are rejected.

## Live SQL Server tests

The live Compose stack starts two containers.

| Container | Host port | Used by |
| --- | --- | --- |
| `mssql-dart-live` | **14334** | Most of `test/live` (default `MSSQL_PORT` / `encrypt: false`) |
| `mssql-dart-live-force-tls` | **14335** | `tls_force_encrypt_stress_test.dart` (`encrypt: true` and a cleartext rejection check, port set by `MSSQL_FORCE_TLS_PORT`) |

Use `bash tool/full_tests.sh` on Linux for this pair. The Windows runner
`.\tool\full_tests.ps1` starts the full matrix. To start only the two live containers manually, set
`MSSQL_SA_PASSWORD` to a fresh test-only secret through your local secret
manager. Pass the same secret to the Dart process through `MSSQL_PASSWORD`.
Keep it out of command arguments and IDE run profiles.

```powershell
dart tool/test_sql_target.dart live
if ($LASTEXITCODE) { throw 'Unsafe test target' }
docker compose -f docker-compose.live.yml up -d --build
```

Once both SQL Server instances are ready, run the suite in the same shell.

```powershell
$env:MSSQL_LIVE_TESTS = '1'
$env:MSSQL_HOST = '127.0.0.1'
$env:MSSQL_PORT = '14334'
$env:MSSQL_FORCE_TLS_PORT = '14335'
$env:MSSQL_DATABASE = 'master'
$env:MSSQL_USER = 'sa'
$env:MSSQL_PASSWORD = $env:MSSQL_SA_PASSWORD
$env:MSSQL_TRUST_SERVER_CERTIFICATE = '1'
dart test test/live --concurrency=1
```

Both services use SQL Server 2022 by default. `MSSQL_LIVE_IMAGE` selects a
different local test image. The checked-in TLS fixture is public test data.
Never trust it outside the disposable test stack. Removing these containers
deletes their data.
