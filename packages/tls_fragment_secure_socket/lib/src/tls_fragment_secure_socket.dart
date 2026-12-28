import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// A [SecureSocket] that writes complete plaintext fragments to the TLS engine.
///
/// Use [writeTlsFragment] when a protocol needs one successful native write
/// to consume the entire fragment. The patched Dart VM retries `SSL_write()`
/// if it needs more input or output space before consuming any bytes. One
/// successful write can still produce several TLS records.
///
/// The socket uses this write path for its entire lifetime. All [IOSink]
/// operations, including [add], [write], [writeln], and [addStream], share a
/// queue with [writeTlsFragment]. Writes run in call order, so ordinary writes
/// can't interrupt a fragment. The socket splits ordinary writes larger than
/// [maximumTlsFragmentLength] across multiple calls to the TLS engine.
///
/// Reads work as on any [SecureSocket]. Queuing fragments can reduce write
/// throughput. Use [SecureSocket] if your protocol doesn't depend on native
/// write boundaries.
///
/// This class requires a Dart SDK whose [RawSecureSocket] exposes
/// `maximumTlsFragmentLength` and `writeTlsFragment`.
final class TlsFragmentSecureSocket extends Stream<Uint8List>
    implements SecureSocket {
  RawSecureSocket? _raw;
  final StreamController<Uint8List> _controller = StreamController<Uint8List>(
    sync: true,
  );
  late final _TlsFragmentStreamConsumer _consumer;
  late final IOSink _sink;
  StreamSubscription<RawSocketEvent>? _rawSubscription;
  bool _controllerClosed = false;

  final Set<_TlsFragmentWrite> _pendingFragmentWrites = <_TlsFragmentWrite>{};
  final Expando<_TlsFragmentWrite> _fragmentWriteTags =
      Expando<_TlsFragmentWrite>();

  TlsFragmentSecureSocket._(RawSecureSocket raw) : _raw = raw {
    _controller
      ..onListen = _onSubscriptionStateChange
      ..onCancel = _onSubscriptionStateChange
      ..onPause = _onPauseStateChange
      ..onResume = _onPauseStateChange;
    _consumer = _TlsFragmentStreamConsumer(this);
    _sink = IOSink(_consumer);

    raw.readEventsEnabled = false;
    raw.writeEventsEnabled = false;
  }

  /// Connects a TLS client with the same options as [SecureSocket.connect].
  static Future<TlsFragmentSecureSocket> connect(
    Object host,
    int port, {
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
    Duration? timeout,
  }) async {
    final raw = await RawSecureSocket.connect(
      host,
      port,
      context: context,
      onBadCertificate: onBadCertificate,
      keyLog: keyLog,
      supportedProtocols: supportedProtocols,
      timeout: timeout,
    );
    return TlsFragmentSecureSocket._(raw);
  }

  /// Starts a cancellable TLS connection.
  ///
  /// The task returns a [TlsFragmentSecureSocket], so the caller can use
  /// [writeTlsFragment] directly.
  static Future<ConnectionTask<TlsFragmentSecureSocket>> startConnect(
    Object host,
    int port, {
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) async {
    final rawTask = await RawSecureSocket.startConnect(
      host,
      port,
      context: context,
      onBadCertificate: onBadCertificate,
      keyLog: keyLog,
      supportedProtocols: supportedProtocols,
    );
    final socket = rawTask.socket.then(TlsFragmentSecureSocket._);
    return ConnectionTask.fromSocket(socket, rawTask.cancel);
  }

  /// Starts client-side TLS on an existing [RawSocket].
  ///
  /// If [socket] already has a subscription, pass it as [subscription] as
  /// required by [RawSecureSocket.secure].
  static Future<TlsFragmentSecureSocket> secure(
    RawSocket socket, {
    StreamSubscription<RawSocketEvent>? subscription,
    Object? host,
    SecurityContext? context,
    bool Function(X509Certificate certificate)? onBadCertificate,
    void Function(String line)? keyLog,
    List<String>? supportedProtocols,
  }) async {
    final raw = await RawSecureSocket.secure(
      socket,
      subscription: subscription,
      host: host,
      context: context,
      onBadCertificate: onBadCertificate,
      keyLog: keyLog,
      supportedProtocols: supportedProtocols,
    );
    return TlsFragmentSecureSocket._(raw);
  }

  /// Starts server-side TLS on an existing [RawSocket].
  static Future<TlsFragmentSecureSocket> secureServer(
    RawSocket socket,
    SecurityContext? context, {
    StreamSubscription<RawSocketEvent>? subscription,
    List<int>? bufferedData,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
    List<String>? supportedProtocols,
  }) async {
    final raw = await RawSecureSocket.secureServer(
      socket,
      context,
      subscription: subscription,
      bufferedData: bufferedData,
      requestClientCertificate: requestClientCertificate,
      requireClientCertificate: requireClientCertificate,
      supportedProtocols: supportedProtocols,
    );
    return TlsFragmentSecureSocket._(raw);
  }

  /// The largest plaintext fragment accepted by [writeTlsFragment].
  ///
  /// The SDK sets this limit independently of the TLS record size. The socket
  /// splits larger [IOSink] writes and rejects larger explicit fragments with
  /// an [ArgumentError].
  int get maximumTlsFragmentLength => _requireRaw.maximumTlsFragmentLength;

  /// Queues [data] for one successful plaintext write to the TLS engine.
  ///
  /// The socket copies [data] synchronously, so later changes can't affect
  /// the queued bytes. Fragment writes and inherited [IOSink] calls run in
  /// call order.
  ///
  /// The patched Dart VM can retry `SSL_write()` if it needs more input or
  /// output capacity and hasn't consumed any plaintext. One successful
  /// `SSL_write()` consumes the entire fragment and can produce several TLS
  /// records. Writing the encrypted bytes to the raw socket is a separate step.
  ///
  /// The future completes once the engine consumes the fragment and the
  /// ciphertext drains to the raw socket. The peer may still be waiting to
  /// receive or process the data.
  ///
  /// Empty [data] waits for earlier writes to drain without producing a TLS
  /// record. If [data] exceeds [maximumTlsFragmentLength], the future fails
  /// with an [ArgumentError] and the socket queues no bytes. Pending fragment
  /// writes fail if the socket closes, encounters an error, or is destroyed.
  Future<void> writeTlsFragment(List<int> data) {
    try {
      final maximumLength = maximumTlsFragmentLength;
      if (data.length > maximumLength) {
        return Future<void>.error(
          ArgumentError.value(
            data.length,
            'data',
            'TLS fragment exceeds the $maximumLength-byte plaintext limit',
          ),
        );
      }

      final command = _TlsFragmentWrite(Uint8List.fromList(data));
      _pendingFragmentWrites.add(command);
      _fragmentWriteTags[command.bytes] = command;
      try {
        _sink.add(command.bytes);
      } catch (error, stackTrace) {
        _pendingFragmentWrites.remove(command);
        return Future<void>.error(error, stackTrace);
      }
      return command.completer.future;
    } catch (error, stackTrace) {
      return Future<void>.error(error, stackTrace);
    }
  }

  RawSecureSocket get _requireRaw {
    final raw = _raw;
    if (raw == null) throw const SocketException.closed();
    return raw;
  }

  Future<void> _writeSinkData(List<int> data) async {
    final command = _fragmentWriteTags[data];
    if (command != null) {
      try {
        await _requireRaw.writeTlsFragment(command.bytes);
        command.completer.complete();
      } catch (error, stackTrace) {
        command.completer.completeError(error, stackTrace);
        rethrow;
      } finally {
        _pendingFragmentWrites.remove(command);
      }
      return;
    }

    if (data.isEmpty) return;
    final raw = _requireRaw;
    final maximumLength = raw.maximumTlsFragmentLength;
    for (var offset = 0; offset < data.length; offset += maximumLength) {
      final end = min(offset + maximumLength, data.length);
      await raw.writeTlsFragment(
        offset == 0 && end == data.length ? data : data.sublist(offset, end),
      );
    }
  }

  void _failPendingFragmentWrites(Object error, [StackTrace? stackTrace]) {
    final pending = _pendingFragmentWrites.toList(growable: false);
    _pendingFragmentWrites.clear();
    for (final command in pending) {
      if (!command.completer.isCompleted) {
        command.completer.completeError(error, stackTrace);
      }
    }
  }

  void _ensureRawSubscription() {
    final raw = _raw;
    if (_rawSubscription == null && raw != null) {
      _rawSubscription = raw.listen(
        _onRawEvent,
        onError: _onRawError,
        onDone: _onRawDone,
        cancelOnError: true,
      );
    }
  }

  void _onRawEvent(RawSocketEvent event) {
    switch (event) {
      case RawSocketEvent.read:
        final data = _raw?.read();
        if (data != null) _controller.add(data);
        break;
      case RawSocketEvent.readClosed:
        _closeController();
        break;
      case RawSocketEvent.write:
      case RawSocketEvent.closed:
        break;
    }
  }

  void _onRawError(Object error, StackTrace stackTrace) {
    if (!_controllerClosed) {
      _controllerClosed = true;
      _controller.addError(error, stackTrace);
      _controller.close();
    }
    _failPendingFragmentWrites(error, stackTrace);
    _consumer.done(error, stackTrace);
  }

  void _onRawDone() {
    _closeController();
    _consumer.done();
  }

  void _closeController() {
    if (_controllerClosed) return;
    _controllerClosed = true;
    _controller.close();
  }

  void _onSubscriptionStateChange() {
    final raw = _raw;
    if (_controller.hasListener) {
      _ensureRawSubscription();
      raw?.readEventsEnabled = true;
    } else {
      _controllerClosed = true;
      raw?.shutdown(SocketDirection.receive);
    }
  }

  void _onPauseStateChange() {
    _raw?.readEventsEnabled = !_controller.isPaused;
  }

  void _consumerDone() {
    final raw = _raw;
    if (raw != null) raw.shutdown(SocketDirection.send);
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  Encoding get encoding => _sink.encoding;

  @override
  set encoding(Encoding value) => _sink.encoding = value;

  /// Queues the bytes of [object] after [Object.toString] and [encoding].
  @override
  void write(Object? object) => _sink.write(object);

  /// Queues [object] followed by a line terminator.
  @override
  void writeln([Object? object = '']) => _sink.writeln(object);

  /// Encodes [charCode] with [encoding] and queues the bytes.
  @override
  void writeCharCode(int charCode) => _sink.writeCharCode(charCode);

  /// Queues [objects] with [separator] between them.
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _sink.writeAll(objects, separator);

  /// Queues [data], splitting oversized input automatically.
  ///
  /// Use [flush] to wait for this write and all earlier writes. To wait for a
  /// specific fragment, use [writeTlsFragment].
  @override
  void add(List<int> data) => _sink.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    throw UnsupportedError('Cannot send errors on sockets');
  }

  /// Queues each chunk from [stream] and applies backpressure while writing it.
  ///
  /// The socket splits chunks larger than [maximumTlsFragmentLength].
  @override
  Future<void> addStream(Stream<List<int>> stream) => _sink.addStream(stream);

  /// Completes after all previously queued plaintext and generated ciphertext
  /// have drained to the underlying raw socket.
  @override
  Future<void> flush() => _sink.flush();

  /// Finishes queued output and then closes the sending side of the socket.
  @override
  Future<void> close() => _sink.close();

  /// Completes when the output sink closes, or with its terminal error.
  @override
  Future<void> get done => _sink.done;

  /// Immediately closes the socket and fails pending fragment operations.
  @override
  void destroy() {
    final raw = _raw;
    if (raw == null) return;
    _raw = null;
    _consumer.stop();
    _failPendingFragmentWrites(const SocketException.closed());
    _rawSubscription?.cancel();
    raw.close();
    _closeController();
  }

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _requireRaw.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _requireRaw.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _requireRaw.setRawOption(option);

  @override
  int get port => _requireRaw.port;

  @override
  InternetAddress get address => _requireRaw.address;

  @override
  int get remotePort => _requireRaw.remotePort;

  @override
  InternetAddress get remoteAddress => _requireRaw.remoteAddress;

  @override
  X509Certificate? get peerCertificate => _requireRaw.peerCertificate;

  @override
  String? get selectedProtocol => _requireRaw.selectedProtocol;

  @override
  void renegotiate({
    bool useSessionCache = true,
    bool requestClientCertificate = false,
    bool requireClientCertificate = false,
  }) {
    // Keep this deprecated RawSecureSocket method for compatibility. The SDK
    // currently does nothing when called.
    // ignore: deprecated_member_use
    _requireRaw.renegotiate(
      useSessionCache: useSessionCache,
      requestClientCertificate: requestClientCertificate,
      requireClientCertificate: requireClientCertificate,
    );
  }
}

final class _TlsFragmentWrite {
  final Uint8List bytes;
  final Completer<void> completer = Completer<void>();

  _TlsFragmentWrite(this.bytes);
}

final class _TlsFragmentStreamConsumer implements StreamConsumer<List<int>> {
  final TlsFragmentSecureSocket socket;
  StreamSubscription<List<int>>? _subscription;
  Completer<TlsFragmentSecureSocket>? _streamCompleter;

  _TlsFragmentStreamConsumer(this.socket);

  @override
  Future<TlsFragmentSecureSocket> addStream(Stream<List<int>> stream) {
    socket._ensureRawSubscription();
    final completer = _streamCompleter = Completer<TlsFragmentSecureSocket>();
    if (socket._raw == null) {
      done();
      return completer.future;
    }

    _subscription = stream.listen(
      (data) {
        final subscription = _subscription!;
        subscription.pause();
        socket._writeSinkData(data).then(
          (_) => _subscription?.resume(),
          onError: (Object error, StackTrace stackTrace) {
            socket._failPendingFragmentWrites(error, stackTrace);
            socket.destroy();
            stop();
            done(error, stackTrace);
          },
        );
      },
      onError: (Object error, StackTrace stackTrace) {
        socket._failPendingFragmentWrites(error, stackTrace);
        socket.destroy();
        done(error, stackTrace);
      },
      onDone: done,
      cancelOnError: true,
    );
    return completer.future;
  }

  @override
  Future<TlsFragmentSecureSocket> close() {
    socket._consumerDone();
    return Future<TlsFragmentSecureSocket>.value(socket);
  }

  void done([Object? error, StackTrace? stackTrace]) {
    final completer = _streamCompleter;
    if (completer == null) return;
    _streamCompleter = null;
    _subscription = null;
    if (error == null) {
      completer.complete(socket);
    } else {
      completer.completeError(error, stackTrace);
    }
  }

  void stop() {
    _subscription?.cancel();
    _subscription = null;
    socket._failPendingFragmentWrites(const SocketException.closed());
  }
}
