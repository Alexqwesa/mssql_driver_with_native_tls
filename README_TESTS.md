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
- OpenSSL (`choco install openssl`, or set `OPENSSL_ROOT_DIR`)

```powershell
.\tool\build_native.ps1
```

The script builds the shared library, runs the C++ CTest suite, and copies
`mssql_tls.dll` to `native/bin/windows-x64/`.

### Linux

Install a C++ compiler, CMake, Ninja, and the OpenSSL development headers.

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
Perl, Make, and curl. The script downloads OpenSSL 3.5.7 and verifies its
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

When you're done, stop the matrix with the command for your shell.

```powershell
docker compose -f .\docker-compose.matrix.yml down
```

```bash
docker compose -f docker-compose.matrix.yml down
```

The matrix uses ports 14170/14171 (2017), 14190/14191 (2019), 14220/14221
(2022), and 14250/14251 (2025). You can run it alongside the smaller stack
on 14334/14335.

SQL Server 2012 through 2016 have no official Linux container images. To test
those versions, point the usual `MSSQL_*` environment variables at dedicated
Windows test instances.

## Live SQL Server tests

The live Compose stack starts two containers.

| Container | Host port | Used by |
| --- | --- | --- |
| `mssql-dart-live` | **14334** | Most of `test/live` (default `MSSQL_PORT` / `encrypt: false`) |
| `mssql-dart-live-force-tls` | **14335** | `tls_force_encrypt_stress_test.dart` (`encrypt: true` and a cleartext rejection check, port set by `MSSQL_FORCE_TLS_PORT`) |

```powershell
Copy-Item .env.example .env   # once
docker compose --env-file .env -f docker-compose.live.yml up -d --build

$env:MSSQL_LIVE_TESTS = '1'
$env:MSSQL_HOST = '127.0.0.1'
$env:MSSQL_USER = 'sa'
$env:MSSQL_PASSWORD = 'Strong_test_password_123!'
$env:MSSQL_TRUST_SERVER_CERTIFICATE = '1'
# Defaults: MSSQL_PORT=14334, MSSQL_ENCRYPT=0

dart test test/live --concurrency=1

docker compose --env-file .env -f docker-compose.live.yml down
```

Both containers use SQL Server 2022 by default. To test another release,
set `MSSQL_LIVE_IMAGE` in the shell or in `.env` before running Compose.

```powershell
$env:MSSQL_LIVE_IMAGE = 'mcr.microsoft.com/mssql/server:2019-latest'
docker compose --env-file .env -f docker-compose.live.yml up -d --build

$env:MSSQL_LIVE_IMAGE = 'mcr.microsoft.com/mssql/server:2025-latest'
docker compose --env-file .env -f docker-compose.live.yml up -d --build
```

The Linux image must use the standard `/var/opt/mssql` layout, run SQL Server
as the `mssql` user, and allow OpenSSL installation during the live-test build.

Set `MSSQL_PASSWORD` whenever you enable `MSSQL_LIVE_TESTS=1`. Never use
production credentials. The stack has no persistent volume, so
`docker compose down` deletes both containers and their data.

On Linux, the test script starts the stack and runs the suite.

```bash
bash tool/full_tests.sh
```

To run those steps manually, start Compose before enabling live tests.

```bash
cp -n .env.example .env
docker compose --env-file .env -f docker-compose.live.yml up -d --build
export MSSQL_LIVE_TESTS=1 MSSQL_HOST=127.0.0.1 \
  MSSQL_USER=sa MSSQL_PASSWORD='Strong_test_password_123!' \
  MSSQL_TRUST_SERVER_CERTIFICATE=1
dart test test/live --concurrency=1
```
