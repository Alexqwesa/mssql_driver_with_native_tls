# Changelog

## 0.7.0

### Security and compatibility

* Require TLS 1.2 or newer in the native helper and build release binaries
  against pinned OpenSSL 3.5.10. Server redirects require verified TLS.
* Reject `Encrypt=Strict`, ambiguous security options and embedded NULs.
  Use `Encrypt=true` with certificate verification for TDS 7.4.
* Verify cached and local native helpers. Windows verifies private copies
  and recovers missing debugger assets from the pinned build-hook cache.
  Custom builds require both an absolute `MSSQL_TLS_LIBRARY` and a trusted
  `MSSQL_TLS_LIBRARY_SHA256` digest. The hook accepts pinned local builds
  only when `local_only` is enabled.
* Bound buffered responses to a 128 MiB budget and one million rows by
  default. Limit error collections to 256 entries. Use `queryStream` for
  large results or configure `MssqlProtocolLimits`.
* Validate RPC names and OUTPUT type declarations, and quote table type
  identifiers. Bind values separately from SQL metadata.
* Omit raw server messages, rows and returned values from default
  diagnostics. Applications can still inspect the original typed fields.

### Testing and releases

* Restrict integration tests to labelled, disposable, loopback-only Docker
  instances. Test runners generate fresh credentials by default.
* Exclude development fixtures and binaries from pub archives. Verify the
  file list and require a native CycloneDX inventory before publication.
* Pin CI actions and check for OpenSSL maintenance releases.

## 0.5.13

* Query timeouts cover both sending the request and reading the response.
  Cancelling a SQL batch or RPC during transmission closes the connection.
  After transmission, the driver limits how long it waits to send Attention
  and receive SQL Server's DONE_ATTN acknowledgement. Both must complete
  before the connection can be reused.
* Encrypted row streams now pause socket reads when the consumer falls behind.
  Native TLS reads reuse scratch storage and avoid copying full output buffers.
* During encrypted Bulk Load, Attention follows the first accepted data packet.
  After SQL Server acknowledges cancellation, the connection can be reused.
* If a connection finishes opening or validating during pool shutdown,
  the pool closes it. Regression tests also cover shutdown during a
  database reset.
* Added a benchmark for encrypted Bulk Load and streaming, plus a 256 MiB
  test for slow consumers.
* Interrupted native releases can resume from the original build artifacts.
  The workflow checks existing assets before uploading missing files.

## 0.5.12

* Linux x64: build and test the native TLS helper on Debian 12 (glibc 2.36).
  Encrypted connections on that runtime can now load the bundled helper.
* Azure AD login now requires an active TLS transport before sending a bearer token.
* Native TLS writes wait for peer input when OpenSSL requests it. Encrypted
  connections can continue reading beyond 2 GiB of cumulative traffic.
* Streaming queries report timeouts even after delivering rows. The driver
  keeps the connection open if SQL Server acknowledges cancellation in time.
  Otherwise it closes the connection.
* If the pool shuts down during a session reset, it closes that connection.
* Added live SQL Server coverage for schema migrations, competing writes,
  deadlock recovery, and mixed transactions with savepoints.

## 0.5.11

* On Windows, concurrent `dart run` and `dart test` commands could fail with
  "Access is denied" because Windows locks loaded DLLs. The driver now loads
  a private copy of the TLS helper.
* Each isolate looks up the helper once. Concurrent isolates use separate
  temporary files when creating the shared private DLL copy.
* The "helper not found" error now points to the offline instructions and
  explains when the build hook downloads the helper. The hook runs during
  `dart run`, `dart test`, `dart build`, or `flutter run|build`. Running
  `dart pub get` alone doesn't download the helper.

## 0.5.10

* Added native OpenSSL helpers for macOS 12+ (arm64/x64) and iOS 15+
  (arm64 device, arm64/x64 Simulator). Apple builds use Security.framework
  and the system trust store to check chains and hostnames by default.
  You can still supply PEM CA roots.
* The release workflow now packages, pins SHA-256 hashes for, and attests
  macOS and iOS code assets alongside the Windows, Linux, and Android
  binaries. Flutter smoke tests check the downloaded assets.

## 0.5.9

* Skipped this release while setting up GitHub Actions.

## 0.5.8

* Updated the documentation.

## 0.5.7

* `hook/build.dart` checks downloaded TLS helpers against the SHA-256 pins in
  `lib/src/native_tls/native_tls_pins.dart` and the archive's `SHA256SUMS`.
  Refresh the pins with `dart run tool/update_native_tls_pins.dart`
  (`--from-dir`, `--check`, `--require-all`).
* The manual **Release native assets** workflow builds the helpers, commits
  updated pins when needed, pushes `vX.Y.Z`, and uploads and attests the
  binaries. **Publish** checks the release ZIPs against the pins and
  publishes to pub.dev after environment approval. Only native changes
  require a new build. Package-only releases reuse the pinned native release.
* Added maintainer notes in `DEV_README.md`.

## 0.5.2

* Package: publish as `mssql_driver_with_native_tls`
  (`package:mssql_driver_with_native_tls/mssql_driver_with_native_tls.dart`).
* TLS: add `hook/build.dart` to download prebuilt OpenSSL helpers from GitHub
  Releases (linux/windows x64, Android ABIs) and load them via
  `DynamicLibrary.codeAsset`. Manual `native/bin` copies are no longer required
  for published versions; local `native/bin` / `dist/android` still preferred
  when present.
* Connection: close the session when a query or Bulk Load hits a dead
  transport (`StateError` / `SocketException`), a severity-20+ error, or
  error 596 (kill state). Unacknowledged Attention after a query timeout
  also force-closes, matching the reliability tests brought from `main`.
* Connection: destroy sockets after closing them so a process that closed
  every connection can exit.
* Pool: restore the transaction isolation level during session reset. SQL
  Server leaves it untouched across RESETCONNECTION, so a borrower that
  selected `SERIALIZABLE` used to hand that level to the next borrower.
* Tests: port offline fault injection, protocol/connection fuzzing, live
  fault injection, pooled session isolation, and sustained load coverage
  from `main`, plus three pooled isolation cases in `session_db_live_test`.
* Docs: document git install for branch `mssql_native`, prebuilt native TLS
  artifacts from Actions, package comparison guidance, and local
  `tool/build_native.ps1` / Linux / Android build dependencies.
* CI: build and upload Windows, Linux, and Android native TLS artifacts on
  pushes to branch `mssql_native` (in addition to `main` and tags).

## 0.5.1

* TLS: reschedule writes queued during the native transport runner's
  completion window, preventing large encrypted Bulk Loads from stalling.
* TLS: surface native certificate and handshake failures as public
  `MssqlException` errors with the OpenSSL diagnostic when available.
* Bulk Load: validate nullability, lengths, and value conversions before
  entering SQL Server's BCP protocol phase so local errors leave the
  connection reusable.
* Bulk Load: add `startBulkInsert` / `MssqlBulkOperation` for explicit,
  acknowledged cancellation over cleartext and native TLS. Packet emission
  stops between complete TDS packets and the connection is reusable when
  `cancel()` completes.
* Transport: serialize cleartext writes and prioritize queued Attention packets
  so cancellation cannot overlap `Socket.add` / `flush` during Bulk Load.
* Pool: replace dead or reset-failed borrowed sessions when callers are already
  queued instead of leaving those waiters to time out.
* Bulk Load: resolve unspecified `BulkColumn.nullable` values
  from destination metadata so BCP `fNullable` flags match both nullable and
  `NOT NULL` columns, avoiding SQL Server error 4816.
* Tests: add a category-based coverage guide plus real certificate validation,
  connection-failure, transaction-reset, Bulk Load scale/failure, Unicode,
  token-sequence, connection-churn, and forced-TLS concurrency suites.

## 0.5.0

* **Breaking change.** TLS now uses the native OpenSSL transport on Windows,
  Linux, and Android. Removed the `MSSQL_NATIVE_TLS` switch and the Dart
  `SecureSocket` TLS bridge.
* Android apps using TLS load the `libmssql_tls.so` packaged for their ABI
  (`arm64-v8a`, `armeabi-v7a`, or `x86_64`). Cleartext connections use Dart and
  TCP only.
* Build: cross-build, checksum, and release statically-linked Android helper
  archives from GitHub Actions; the local script verifies its pinned OpenSSL
  source before compiling.
* **Breaking:** replace `securityContext` with `trustedCertificateFile` and
  `trustedCertificateDirectory` PEM trust-root options.
* TLS: accept `TrustedCertificateFile` / `TrustedCertificateDirectory` (and
  `CAFile` / `CAPath`) in ADO.NET-style and `sqlserver://` connection strings.
* TLS: serialize native TLS input, output, and pending writes so Attention can
  be injected safely while a response is active. Multi-packet requests, Bulk
  Load, and TLS cancellation are supported by the same transport.
* TLS: retain encrypted bytes not yet accepted by the native memory BIO instead
  of treating partial BIO consumption as a transport failure.
* TLS: release partially initialized OpenSSL resources when native session
  creation fails and reject failed SNI or fragment-limit configuration.
* TLS: negotiate a 16,383-byte TDS packet size in encrypted LOGIN7 sessions,
  keeping SQL Server and the native TLS fragment boundary in agreement.
* TLS/NTLM: derive `tls-server-end-point` channel bindings from the native TLS
  peer certificate before sending NTLM authentication.
* TLS: remove the retired Dart `SecureSocket` ring-alignment and synthetic NOP
  implementation now that encrypted I/O exclusively uses the native transport.
* Tests: add `MSSQL_LIVE_IMAGE` for switching the Docker live-test pair among
  SQL Server 2019, 2022 (default), 2025, or another compatible Linux image.
* Tests: add `tool/full_tests.ps1` and a six-container Docker matrix to run
  native CTest, offline Dart tests, and the full live suite against SQL Server
  2017, 2019, 2022, and 2025 with optional and forced TLS.
* Tests: keep the matrix runner's offline phase out of `test/live`, so its
  output does not include expected live-test skips before containers start.
* Tests: make the SQL Server matrix image compatible with 2017 through 2025 by
  using the shared numeric SQL Server UID; rebuild only stale matrix images.
* CI: build, CTest, smoke-test, checksum, and publish Windows x64 and Linux
  x64 native TLS helper artifacts on GitHub Actions.
* Tests: replace the retired Dart TLS bridge/alignment unit suites with a
  native CTest that performs a complete in-memory client/server handshake,
  certificate DER retrieval, encrypted request write, and encrypted response
  read through the exported OpenSSL ABI.
* TLS: add an optional OpenSSL memory-BIO helper with a stable C ABI, CMake
  build, native CTest coverage, and Dart FFI smoke coverage.
* TLS: add native handshake and post-handshake transport components that keep
  SQL Server's PRELOGIN TLS wrapping in Dart while moving TLS records and
  packet encryption into the native helper. The connection path still uses the
  existing Dart transport until the `TdsBuffer` transport refactor lands.
* TLS: introduce the `TdsTransport` boundary with cleartext-socket and native
  TLS adapters, preparing TDS framing to stop writing directly to `Socket`.
* TLS: migrate `TdsBuffer` packet writes onto `TdsTransport`, including a
  transport replacement hook for the native TLS handoff.
* TLS: treat an empty OpenSSL memory-BIO output drain as a normal retry state
  rather than a TLS error.
* TLS: add an experimental native TLS handshake and transport, enabled with
  `MSSQL_NATIVE_TLS=1`. The stable default remains Dart's TLS bridge while
  native transport retry handling for Attention is completed.
* TLS: validate multi-packet SQL batch and Bulk Load on the experimental
  native transport. Bulk Load fixtures now match the encoder's nullable BCP
  column metadata.
* Tests: validate the native TLS path with forced-encryption connection, type,
  pooling, error-recovery, large-response, and multi-packet request coverage.
* Build: add a Windows MSVC/Ninja script for building and testing the native
  helper. Generated native binaries remain ignored by Git.

## 0.4.1

* The Dart VM's `SecureSocket` bridge can't reliably preserve TDS packet
  boundaries. The driver now throws UnsupportedError for encrypted SQL
  batches and RPCs that span multiple TDS packets and for `bulkInsert` over
  TLS. Use an unencrypted connection only on a trusted private network, or
  use a driver with production-ready support for Bulk Load over TLS.
* Replaced the TLS alignment crash tests with throwsUnsupportedError checks
  that verify local rejection leaves the connection usable.

## 0.4.0

* TLS: preflight complete TDS messages before encrypted writes so synthetic
  alignment traffic can run only before an independent SQL batch or RPC, never
  between packets of an active request or during login, Bulk Load, Attention,
  SSPI, or transaction-manager traffic.
* Tests: add deterministic TLS alignment packet coverage and opt-in live
  regressions for row-count semantics, multi-packet batches, Attention, and
  Bulk Load against the self-signed SQL Server containers.
* The `TdsTlsBridge` wraps the handshake in PRELOGIN packets and passes
  subsequent bytes through unchanged, following go-mssqldb.
* Align writes so `SecureSocket` doesn't split a TDS packet across two
  TLS records when its 8 KiB plaintext ring wraps. Send full-size non-EOM
  packets and fill the gap at the end of the ring with no-op SQL batches
  when needed.
* TLS: add optional `SecurityContext` and `hostNameInCertificate` on connect,
  pool, and connection strings (`HostNameInCertificate`).
* `docker-compose.live.yml` runs two containers. `mssql-dart-live` accepts
  optional TLS on 14334. `mssql-dart-live-force-tls` sets `forceencryption=1`
  on 14335, the fixed port for the forced-TLS stress tests in this release.
  One `dart test test/live` run covers both.
* Tests: move SQL Server integration coverage to opt-in `test/live`, add
  environment-backed configuration, driver-based readiness checks, disposable
  databases, Docker Compose setup, and CI live-test configuration.
* Tests: move the remaining Docker-dependent suites and diagnostic script out
  of the default test run; live connection-string coverage now uses the shared
  `MSSQL_*` configuration instead of the retired port `14330` and credentials.
* Tests: configure the live Docker SQL Server with a short-lived self-signed
  TLS certificate (`forceencryption=0` on 14334; sibling force-TLS on 14335).
* Security: deprecate Azure AD username/password (ROPC) token acquisition,
  reject blank bearer tokens, and expose bounded structured OAuth failures
  without including raw token endpoint response bodies in exception text.
* Tests: add deterministic malformed-input mutation coverage for truncated and
  length-corrupted TDS token streams and NTLM Type 2 messages.

## 0.3.0

* Security: harden `bulkInsert` identifier handling by bracket-quoting
  multipart table names, re-quoting existing bracketed identifiers, escaping
  closing brackets, and rejecting empty, control-character, or overlong
  identifier parts.
* Security: add `MssqlProtocolLimits` for server-controlled TDS sizes
  including token bytes, single value bytes, PLP chunk bytes, column counts, and
  result set counts. Protocol limit violations now throw
  `MssqlProtocolLimitException` and close the connection to avoid stream
  desynchronization and pool poisoning.
* Security: harden malformed TDS and NTLM response parsing by validating packet
  sizes, token body offsets, UTF-16LE byte lengths, `sql_variant` metadata
  lengths, and NTLM TargetInfo AV_PAIR bounds before decoding.
* Security: harden SQL Browser named-instance discovery by ignoring UDP
  responses whose source address or port does not match the queried browser
  endpoint; use the matching IPv4/IPv6 socket family, retry resolved addresses
  within one deadline, reject malformed responses, and reuse the answering IP
  for the ensuing TCP dial while retaining the hostname for TLS validation.
* Release: correct the Dart SDK lower bound to `>=3.4.0` to match direct
  dependency requirements.
* LAN typed binders: `MssqlNVarchar` / `MssqlNChar` / `MssqlBinary` /
  `MssqlRowVersion` for sized `nvarchar(n)` / `nchar(n)` / `binary(n)` and
  `rowversion`/`timestamp` compare params (bare `String` stays
  `nvarchar(4000|max)`).
* LAN exact numeric reads: `decimal` / `numeric` → `MssqlDecimal`; `money` →
  `MssqlMoney`; `smallmoney` → `MssqlSmallMoney` (exact `scaled` / `unscaled`,
  not IEEE `double`). Use `.toDouble()` when an approximate value is enough.
  **Breaking** for code that cast those columns to `double`.
* LAN pool observability: `MssqlPool.stats` / `size` / `available` /
  `borrowed` / `pending` (node-mssql / tarn style) plus lifetime counters
  (`created`, `destroyed`, `acquired`, `released`, `acquireTimeouts`,
  `validationFailures`, `resetFailures`); `onPoolEvent` / `MssqlPool.onEvent`
  lifecycle hooks.
* LAN typed binders: `MssqlXml` / `MssqlVarbinary` for `xml` and sized
  `varbinary(n)` / `varbinary(max)` params (bare `String` → nvarchar; bare
  `List<int>` stays `varbinary(max)`).
* LAN typed binders: `MssqlDateTime` / `MssqlSmallDateTime` for legacy
  `datetime` / `smalldatetime` params (go-mssqldb `DateTime1`; bare
  `DateTime` stays `datetime2`).
* LAN session resilience: TCP `keepAlive` (go-mssqldb default 30s;
  `KeepAlive=` in connection strings; `Duration.zero` disables) +
  `TCP_NODELAY`; `sessionInitSql` after login and after `resetSession`
  (go-mssqldb `SessionInitSQL`).
* LAN typed binders: `MssqlVarchar`, `MssqlDate`, `MssqlTime` for varchar /
  date / time params (bare `String`/`DateTime` stay nvarchar/datetime2).
* LAN Always On / HA: `ApplicationIntent=ReadOnly` (`readOnlyIntent` → LOGIN7
  `fReadOnlyIntent`); ENVCHANGE type 20 routing reconnect (one hop);
  `FailoverPartner` / `FailoverPort` on primary connect failure;
  `MultiSubnetFailover` parallel DNS dial; connection-string + pool knobs.
* LAN typed binders: `MssqlGuid`, `MssqlMoney`, `MssqlSmallMoney`,
  `MssqlDateTimeOffset`, `MssqlDecimal` for uniqueidentifier / money /
  datetimeoffset / decimal|numeric params.
* LAN transactions: `MssqlIsolationLevel`, `beginTransaction(isolation:)`,
  `savepoint` / `rollbackTo`, `transaction(isolation:)` on connection + pool.
* LAN diagnostics + resilience: parse full INFO/ERROR metadata (`state`,
  `severity`, `serverName`, `procName`, `lineNo`); `onInfoMessage` on
  connection/pool; `MssqlTransient.isTransient` / `retry`; pool/connect
  `connectRetries` (pool default 2).
* LAN RPC / stored procedures: `MssqlConnection.call` / `MssqlPool.call` with
  `MssqlOutput` parameters; capture `RETURNSTATUS` + `RETURNVALUE` into
  `MssqlProcedureResult` (go-mssqldb / ms-tds RETURNVALUE).

## 0.2.0

* Fixed data corruption when a multi-byte read crosses a TDS packet
  boundary. The buffer carries unread bytes into the next packet
  (upstream PR #3).
* Protocol offline unit coverage (buffer, PreLogin, Login7, tokens, types, RPC,
  Attention, FedAuth mock) inspired by microsoft/go-mssqldb / Tedious / ms-tds.
* Added `TdsBuffer.sendAttention` and `MssqlConnection.cancel` with
  `drainUntilAttentionAck`. Live tests cover cancellation over cleartext
  and TLS, pooled connections, multiple results, and RPCs.
* Added NTLM Type 1 through 3 messages with NTLMv2, MIC, KEY_EXCH, and TLS
  channel bindings. Use `connectNtlm` or the pool's `ntlm` and `ntlmDomain`.
* Added Azure AD FedAuth to pools through `azureAd` and `azureAdAuth`. It takes
  precedence over NTLM and SQL authentication.
* Login timeouts cover the full handshake. Added `queryTimeout`, per-call
  Attention, `appName`, and `packetSize`.
* Pools detect dead sockets with `validateOnAcquire` (on by default).
* Named instances support `HOST\INSTANCE`, SQL Browser on UDP port 1434,
  and PRELOGIN INSTOPT.
* Added `database`, `initialDatabase`, and `resetDatabase` to track session
  database changes. `resetSession` uses TDS RESETCONNECTION. Pools enable
  `resetOnRelease` by default.
* Added ADO.NET and `sqlserver://` connection strings through
  `connectFromString` and `MssqlPoolConfig.fromConnectionString`.
* Added BCP bulk inserts (`bulkInsert`) and table-valued parameters
  (`MssqlTvp`, type 0xF3).
* Added LAN and on-premises examples to the README. CI now runs unit tests
  before Docker integration tests.

## 0.1.1

* The example and benchmark now read all connection details from environment
  variables. Removed hardcoded credentials.
* Wrap connection and pool usage in `try/finally` to guarantee `close()` on error.

## 0.1.0

* Initial release.
* Pure-Dart TDS 7.4 driver without native extensions or FFI.
* `MssqlConnection` with SQL Server and Azure AD authentication (bearer token, ROPC, client credentials).
* `MssqlPool` with configurable min/max, idle reaping, and acquire timeouts.
* Full read support for all common SQL Server types including `sql_variant`.
* Named-parameter queries using `sp_executesql` (`@name` syntax).
* Streaming large result sets with `queryStream`.
* Multiple result sets via `queryMultiple`.
* Transactions with automatic commit or rollback in a callback, or manual
  `begin`, `commit`, and `rollback`.
* TLS encryption with optional self-signed certificate trust.
* `MssqlException` with `errorCode`, `severity`, and `precedingErrors` for multi-error batches.
