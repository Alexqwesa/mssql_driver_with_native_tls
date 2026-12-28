# tls_fragment_secure_socket

Use `TlsFragmentSecureSocket` when your protocol needs the TLS engine to
consume a whole plaintext fragment in one successful write. The patched
Dart VM retries `SSL_write()` if it consumes no bytes. A successful call
can still produce multiple TLS records.

The package implements `SecureSocket` without changing its API. It requires
the companion Dart SDK patch based on `3.14.0-165.0.dev`, which adds two
members to the raw socket API.

```dart
int RawSecureSocket.maximumTlsFragmentLength;
Future<void> RawSecureSocket.writeTlsFragment(List<int> data);
```

Apply the patch and build the SDK before resolving package dependencies.

```powershell
git -C C:\path\to\dart-sdk checkout 3.14.0-165.0.dev
git -C C:\path\to\dart-sdk apply C:\path\to\secure_socket_tls_fragment.patch
python C:\path\to\dart-sdk\tools\build.py --mode release --arch x64 create_sdk
```

Use the resulting `dart` executable for `pub get`, analysis, and tests.
An unpatched SDK lacks the two raw socket members and rejects the package.

For a new connection, use the same arguments as `SecureSocket`.

```dart
final socket = await TlsFragmentSecureSocket.connect('localhost', 443);
await socket.writeTlsFragment(protocolPacket);
```

To upgrade an existing connection to TLS, pass a `RawSocket`.

```dart
final raw = await RawSocket.connect('localhost', 443);
final socket = await TlsFragmentSecureSocket.secure(raw);
```

Inherited `IOSink` writes and explicit fragments share one queue and run in
call order. The socket splits ordinary writes larger than
`maximumTlsFragmentLength` and rejects explicit fragments over that limit.
