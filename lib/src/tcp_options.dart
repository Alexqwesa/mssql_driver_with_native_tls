import 'dart:io';

/// Configures TCP options after connecting (go-mssqldb `keepAlive`).
///
/// The driver requests `TCP_NODELAY` to reduce TDS latency. A positive
/// [keepAlive] also enables `SO_KEEPALIVE` to help keep idle connections
/// open through firewalls. Linux uses [keepAlive] in seconds for
/// `TCP_KEEPIDLE`. Windows uses the system probe interval. Pass
/// `Duration.zero` to disable keepalive.
void applyMssqlTcpOptions(Socket socket, {required Duration keepAlive}) {
  try {
    socket.setOption(SocketOption.tcpNoDelay, true);
  } catch (_) {}

  if (keepAlive <= Duration.zero) return;

  try {
    socket.setRawOption(
      RawSocketOption.fromBool(
        RawSocketOption.levelSocket,
        _soKeepAlive,
        true,
      ),
    );
  } catch (_) {}

  // TCP_KEEPIDLE (Linux / Android / macOS). Windows has no portable set.
  if (!Platform.isWindows) {
    final idleSecs = keepAlive.inSeconds.clamp(1, 7200);
    try {
      socket.setRawOption(
        RawSocketOption.fromInt(
          RawSocketOption.levelTcp,
          _tcpKeepIdle,
          idleSecs,
        ),
      );
    } catch (_) {}
  }
}

/// SO_KEEPALIVE is `0x0008` on Windows and `9` on POSIX.
int get _soKeepAlive => Platform.isWindows ? 0x0008 : 9;

/// TCP_KEEPIDLE is `4` on Linux and often `0x10` on macOS and BSD.
int get _tcpKeepIdle {
  if (Platform.isMacOS || Platform.isIOS) return 0x10;
  return 4; // Linux / Android / others
}
