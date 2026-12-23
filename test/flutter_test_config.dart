import 'dart:async';
import 'dart:io';

/// Runs around every test file: no test reaches another computer. A probe or
/// request that a test forgot to fake fails at once instead of knocking on
/// real PCs.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  IOOverrides.global = _OnlyThisComputer();
  await testMain();
}

final class _OnlyThisComputer extends IOOverrides {
  static bool _isHere(dynamic host) =>
      host is InternetAddress ? host.isLoopback : _names.contains('$host');
  static const _names = {'localhost', '127.0.0.1', '::1'};

  static SocketException _refused(dynamic host) =>
      SocketException('a test may only reach this computer, not $host');

  @override
  Future<Socket> socketConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => _isHere(host)
      ? super.socketConnect(
          host,
          port,
          sourceAddress: sourceAddress,
          sourcePort: sourcePort,
          timeout: timeout,
        )
      : Future.error(_refused(host));

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(
    dynamic host,
    int port, {
    dynamic sourceAddress,
    int sourcePort = 0,
  }) => _isHere(host)
      ? super.socketStartConnect(
          host,
          port,
          sourceAddress: sourceAddress,
          sourcePort: sourcePort,
        )
      : Future.error(_refused(host));
}
