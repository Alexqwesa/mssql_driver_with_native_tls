# Maintainer notes

For help using `mssql_driver_with_native_tls` in an app, see [README.md](README.md).

## Testing

- [README_TESTS.md](README_TESTS.md) explains how to run the offline, native
  TLS, Docker matrix, and opt-in live SQL Server tests.
- [test/README.md](test/README.md) lists coverage by category.
- [tool/README.md](tool/README.md) covers `full_tests.sh`, `full_tests.ps1`,
  and related scripts.

```bash
dart test                          # offline; live tests skip without MSSQL_LIVE_TESTS=1
bash tool/full_tests.sh            # native helper + offline + live stack
bash tool/full_tests.sh --matrix   # SQL Server version matrix
```

## Install from the development branch

Use the Git dependency only to test changes that haven't reached pub.dev.

```yaml
dependencies:
  mssql_driver_with_native_tls:
    git:
      url: https://github.com/Alexqwesa/mssql-dart.git
      ref: mssql_driver_with_native_tls
```

```bash
dart pub get
```

Set build hook overrides in the application's `pubspec.yaml`.

```yaml
hooks:
  user_defines:
    mssql_driver_with_native_tls:
      local_only: true  # require a pinned file in native/bin, dist or the cache
```

Use `force_download: true` alone to refresh the cache. The hook rejects
`force_download` combined with `local_only`. Omit `release_tag` to use `nativeTlsPinnedReleaseTag` from the installed
package. The hook accepts an override only if the package contains matching
SHA-256 pins.

## Experimental pure-Dart TLS fork

The experimental
[`mssql` 0.6.x fork](https://github.com/Alexqwesa/mssql-dart/tree/v0.6.0)
shares this driver's Dart TDS implementation. It tests an explicit TLS
fragment API in place of the native OpenSSL helper, so encrypted connections
require a patched Dart SDK. The published pure-Dart
[`mssql`](https://pub.dev/packages/mssql) package runs on a standard SDK.

## Native TLS — local build

The build hook verifies every selected library against the package pin.
Only `local_only` opts in to files staged under `native/bin` or `dist`.
The runtime uses the verified code asset by default. For a development
build, set `MSSQL_TLS_LIBRARY` to the absolute library path and
`MSSQL_TLS_LIBRARY_SHA256` to its trusted 64-character SHA-256 digest.
This runtime override leaves build hook verification in place.
The full test scripts set both variables for the helper they just built.

On Windows, each `dart run` or `dart test` copies the DLL from the hook cache
into `.dart_tool\lib` without downloading it again. Windows can't replace a
loaded DLL, so a running server could block the next `dart run` or `dart test`.
The loader avoids that lock by opening a private copy in
`%TEMP%\mssql_driver_with_native_tls\<SHA-256>\`. This needs no configuration.

### Windows (`tool/build_native.ps1`)

- Visual Studio 2022 with the C++ desktop workload (needs `VsDevCmd.bat`)
- [CMake](https://cmake.org/) ≥ 3.24
- [Ninja](https://ninja-build.org/)
- Native Windows Perl and OpenSSL 3.5.10 or later

```powershell
# In the x64 Visual Studio developer shell, build the pinned OpenSSL once.
.\tool\build_openssl_windows.ps1
.\tool\build_native.ps1
```

The script copies `mssql_tls.dll` to `native/bin/windows-x64/`.

### Linux

Run the Docker build from the repository root to use the same glibc 2.36
baseline as CI for the Linux x64 release helper.

```bash
docker build --pull --platform linux/amd64 -f native/linux-x64.Dockerfile \
  --output type=local,dest=build/linux-glibc236 native
```

The build runs the native TLS tests on Debian 12 and exports
`build/linux-glibc236/libmssql_tls.so`. For an existing application bundle,
install it separately and configure both runtime override variables before
starting the service.
To ship a new baseline through pub.dev, run **Release native assets** for the
new package version. The build hook will use the new binary and hash.

For a local build, install a C++17 toolchain, CMake ≥ 3.24, Ninja, and the
OpenSSL 3.5.10 or newer development headers and libraries.

```bash
bash tool/build_native.sh
# or:
cmake -S native -B build/native -G Ninja -DBUILD_TESTING=ON -DCMAKE_BUILD_TYPE=Release
cmake --build build/native
ctest --test-dir build/native --output-on-failure
mkdir -p native/bin/linux-x64
cp build/native/libmssql_tls.so native/bin/linux-x64/
```

### Android

Install Android NDK r27 or a compatible version, CMake, Ninja, Perl, Make,
and curl. The script downloads the pinned OpenSSL version and links it
statically.

```bash
export ANDROID_NDK_HOME=/path/to/android-ndk
bash tool/build_android_native.sh
```

The script writes the helpers to `dist/android/<abi>/`.

### macOS and iOS

On macOS, install the Xcode command-line tools, CMake ≥ 3.24, Ninja, Perl,
Make, and curl. The script downloads the same pinned OpenSSL source as the
Android build and links it statically into a separate dylib for each target.

```bash
bash tool/build_apple_native.sh
```

- `dist/macos/{arm64,x86_64}/libmssql_tls.dylib`
- `dist/ios/iphoneos/arm64/libmssql_tls.dylib`
- `dist/ios/iphonesimulator/{arm64,x86_64}/libmssql_tls.dylib`

The default deployment targets are macOS 12 and iOS 15. Set `MSSQL_MACOS_MIN`
or `MSSQL_IOS_MIN` only to test another supported baseline.

Security.framework uses the system trust store by default. If you supply
PEM CA paths, OpenSSL validates the certificate.

## Prebuilt release artifacts

Only the manual **Release native assets** workflow builds the release binaries.
It records the tag and hashes in `native_tls_pins.dart` and attaches the ZIPs
with `SHA256SUMS` to [GitHub Releases](https://github.com/Alexqwesa/mssql-dart/releases).

The native release has its own version. For a Dart-only release,
[Publish](https://github.com/Alexqwesa/mssql-dart/actions/workflows/publish.yml)
and the app's build hook both verify and reuse the existing binaries.

## Releasing a package

On the release branch (for example, `mssql_driver_with_native_tls`), finish any
native TLS changes, set the version to `X.Y.Z` in `pubspec.yaml`, update
`CHANGELOG.md`, and push. Make sure the branch includes
`.github/workflows/release_native_assets.yml`.

### If the native code or toolchain changed

- In GitHub Actions, select **Release native assets**, then **Run workflow**.
  Under **Use workflow from**, choose `mssql_driver_with_native_tls` or your
  release branch. GitHub pins and tags the code on that branch. Select
  **Run workflow** again.
- From the CLI, specify the release branch with `--ref`.

     ```bash
     gh workflow run release_native_assets.yml --ref mssql_driver_with_native_tls
     ```

The workflow refuses to reuse an existing `vX.Y.Z` tag. It builds helpers
for Windows, Linux, Android, macOS, and iOS, then commits any changed pins
(`ci: pin native TLS SHA-256 for vX.Y.Z`). It pushes the annotated `vX.Y.Z`
tag, uploads and attests the same binaries, and starts **Publish** on the tag.

**0.7.0 requires a full native release.** The previous pins refer to the
earlier native build until this workflow replaces them. The workflow
checks the OpenSSL version in all ten helpers and attests `native.cdx.json`
alongside the archives. The publish job rebuilds the inventory from the
pinned archives and requires an exact match.

### If only Dart code or documentation changed

Leave `nativeTlsPinnedReleaseTag` unchanged and skip the native build.
Push the package tag to start **Publish**.

   ```bash
   git tag -a vX.Y.Z -m "Release vX.Y.Z"
   git push origin vX.Y.Z
   ```

### Verify and publish

**Publish** downloads the ZIPs from `nativeTlsPinnedReleaseTag`, checks
them against the committed hashes, runs the tests, then waits for approval
in the `pub.dev` environment. You can verify a downloaded asset's attestation
locally.

   ```bash
   gh attestation verify mssql-tls-linux-x64.zip --owner Alexqwesa
   ```

Approve the `pub.dev` deployment to publish the tagged package. The app's
build hook downloads the pinned native release, even if its tag is older.

### If the workflow is missing

If `gh workflow run` returns 404 or reports
`workflow release_native_assets.yml not found on the default branch`, copy
`.github/workflows/release_native_assets.yml`, `native-tls-build.yml` and `dependency-check.yml` to
`main` and push. This registers the workflow on the default branch. Keep
`--ref` or **Use workflow from** set to the release branch.

### If a release fails after tagging

Open the original Actions run and choose **Re-run failed jobs**, or run
`gh run rerun RUN_ID --failed`. The original build artifact must still be
available. The job reuses that artifact and the pinned commit, checks the
digests of existing assets, and uploads only the files missing from the
draft. A new run can't reuse the tag.

## Updating and checking pins locally

```bash
# write / refresh pins from CI artifact directory
dart --packages=.dart_tool/package_config.json tool/update_native_tls_pins.dart --from-dir path/to/mssql-tls-artifacts --require-all

# verify artifacts match the committed manifest (tags use --require-all)
dart --packages=.dart_tool/package_config.json tool/update_native_tls_pins.dart --from-dir path/to/mssql-tls-artifacts --check --require-all
```

## Encrypted transfer benchmark

Start the disposable local SQL Server pair and configure the live test
environment as described in [README_TESTS.md](README_TESTS.md). The
benchmark verifies the target before connecting.

Run `dart run tool/benchmark_tls_transfer.dart` to transfer 128 MiB in each
direction over TLS using a session-local table. Pass a row count to change
the workload.
