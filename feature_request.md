# Preserve explicit TLS write boundaries in `SecureSocket`

## Summary

I ran into a TDS interoperability failure with Microsoft SQL Server. The
`dart:io` `SecureSocket` API gives me no way to submit one plaintext fragment
as a single native TLS write. Its 8 KiB circular buffer can merge separate
`Socket.add()` calls, then split the data at its 8191-byte capacity.

When I sent two 4096-byte TDS packets, BoringSSL received these calls.

```text
SSL_write(8191 bytes)
SSL_write(1 byte)
```

I propose two opt-in members on `RawSecureSocket`. The existing `SecureSocket`
API and write behavior would stay the same. A separate package could use the
new members to implement `SecureSocket` for protocols like TDS.

```dart
import 'package:tls_fragment_secure_socket/tls_fragment_secure_socket.dart';

final socket = await TlsFragmentSecureSocket.connect(host, port);
final limit = socket.maximumTlsFragmentLength;

for (final tdsPacket in packets) {
  if (tdsPacket.length > limit) throw StateError('TDS packet is too large');
  await socket.writeTlsFragment(tdsPacket);
}
```

## Proposed contract

```dart
abstract interface class RawSecureSocket implements RawSocket {
  int get maximumTlsFragmentLength;
  Future<void> writeTlsFragment(List<int> data);
}
```

`maximumTlsFragmentLength` reports the platform's plaintext capacity.
`RawSecureSocket.writeTlsFragment()` should reject larger fragments. For an
accepted fragment, the SDK should retain the bytes across retries, submit
them in one successful native TLS write, and complete the future once the
ciphertext has drained to the underlying socket. The TLS implementation may
split that write into multiple records. Callers using the raw API must
coordinate fragment writes with `RawSecureSocket.write()` themselves.

The companion package's `TlsFragmentSecureSocket` implements `SecureSocket`
without adding a subtype to `dart:io`. It mirrors `connect`, `startConnect`,
`secure`, and `secureServer`. Both upgrade factories take a `RawSocket`.

The wrapper copies mutable fragment input at call time and queues explicit
fragments alongside inherited `IOSink` writes in call order. It splits
oversized ordinary writes and rejects oversized explicit fragments. Sending
all writes through one queue may reduce throughput for users of the wrapper.

Ordinary `SecureSocket` and `RawSecureSocket` writes keep their existing
implementation and allocation behavior. The SDK prototype adds one nullable
field to `_RawSecureSocket`. The filter, error, and close hooks skip fragment
handling while that field is null. Only the first use of the API allocates
the private helper, so other connections never allocate fragment queues or
completers.

## Why the prototype accepts 8191 bytes

The prototype reports `8191` because Dart's 8192-byte plaintext ring reserves
one byte so equal cursors always mean "empty". Once the write side drains and
the native filter is idle, the prototype resets the empty ring to
`start = end = 0`. That leaves 8191 contiguous bytes without a scratch buffer
or changes to the native C++ filter.

TLS 1.2 and TLS 1.3 allow plaintext records up to 2^14 (16384) bytes. Both
permit smaller records, so an 8191-byte limit complies with the standards.
A future SDK could report 16384 through the same getter.

To support 16384 bytes, the plaintext ring would need at least 16385 bytes.
We would also need to enlarge the 10 KiB encrypted ring and internal BIO or
verify that they drain and retry correctly on `WANT_WRITE` for a full record.
The proposed API and this TDS use case work at the smaller capacity.

- [TLS 1.2 record fragmentation, RFC 5246 section 6.2.1](https://www.rfc-editor.org/rfc/rfc5246#section-6.2.1)
- [TLS 1.3 record layer, RFC 8446 section 5.1](https://www.rfc-editor.org/rfc/rfc8446#section-5.1)

## Reproduction and test results

I tested Dart SDK tag `3.14.0-165.0.dev` on Windows x64 against SQL Server
2022 after removing the driver's TLS alignment workaround.

The attached `secure_socket_tls_fragment.patch` contains the `RawSecureSocket`
members, the empty-ring reset, and a standalone SDK regression test. The
wrapper lives in `packages/tls_fragment_secure_socket`.

| SDK behavior | TLS alignment tests |
| --- | --- |
| Unmodified SDK | 0/4 passed |
| Attached wrapped-ring copy patch | 2/4 passed |
| Raw primitive + package wrapper with empty-ring rebasing | 3/4 passed |
| Prototype plus corrected BCP nullability metadata | 4/4 passed |

With explicit fragments, the multi-packet trace showed consistent 4096-byte
native writes across all 120 successful iterations. The Attention cancellation
test also passed. Bulk Load still returned SQL Server error 4816 until a
separate fix corrected the BCP nullability metadata.

The attached `dart-secure-socket-wrapped-plaintext.patch` fixes a split when
the ring wraps, but only two of the four tests passed with that change alone.
Resetting the empty ring removes the need for the copy.

A fifth regression test now checks packet capacity. With the raw API,
wrapper, and separate BCP fix, all 5 alignment tests and all 415 encrypted
live tests passed without skips. The package tests for direct connections,
`startConnect`, client upgrades, and server upgrades also passed.

## TDS context

Microsoft documents TDS framing and negotiated packet lengths. It doesn't
explicitly require one TDS packet per TLS record. This proposal addresses
the behavior I observed with SQL Server.

- [MS-TDS packet semantics](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-tds/e5ea8520-1ea3-4a75-a2a9-c17e63e9ee19)
- [MS-TDS packet length rules](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-tds/c1cddd03-b448-470a-946a-9b1b908f27a7)
- [MS-TDS TLS/PRELOGIN negotiation](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-tds/60f56408-0188-4cd5-8b90-25c6f2423868)
- [`mssql` 0.4.1 compatibility commit](https://github.com/Alexqwesa/mssql-dart/commit/fea2c6c95478f9c58e5886d2a8bf89466b969df3)

Version 0.4.1 rejects these operations locally. Its tests expect those
rejections, so they pass.

- [Multi-packet SQLBatch guard](https://github.com/Alexqwesa/mssql-dart/blob/fea2c6c95478f9c58e5886d2a8bf89466b969df3/test/live/tls_alignment_live_test.dart#L45-L60)
- [Bulk Load guard](https://github.com/Alexqwesa/mssql-dart/blob/fea2c6c95478f9c58e5886d2a8bf89466b969df3/test/live/tls_alignment_live_test.dart#L95-L122)
- [Offline TLS guards](https://github.com/Alexqwesa/mssql-dart/blob/fea2c6c95478f9c58e5886d2a8bf89466b969df3/test/tls_align_test.dart#L35-L88)

The Dart SDK handles these writes in the following files.

- [`secure_socket_filter.cc`](https://github.com/dart-lang/sdk/blob/main/runtime/bin/secure_socket_filter.cc)
- [`secure_socket.dart`](https://github.com/dart-lang/sdk/blob/main/sdk/lib/io/secure_socket.dart)
- [`secure_socket_patch.dart`](https://github.com/dart-lang/sdk/blob/main/sdk/lib/_internal/vm/bin/secure_socket_patch.dart)
