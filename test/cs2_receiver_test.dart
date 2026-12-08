import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/cs2/cs2_receiver.dart';

/// A port nothing holds now, on this computer.
Future<int> _freePort() async {
  final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = probe.port;
  await probe.close();
  return port;
}

void main() {
  test('a stop while it is still starting leaves the port free', () async {
    final port = await _freePort();
    final receiver = Cs2Receiver(port: port, token: 't');
    final starting = receiver.start();
    await receiver.stop();
    expect(await starting, isFalse);
    expect(receiver.listening, isFalse);
    final again = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    await again.close(force: true);
  });

  test('a port that was taken can be tried again', () async {
    final port = await _freePort();
    final holder = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final receiver = Cs2Receiver(port: port, token: 't');
    expect(await receiver.start(), isFalse);
    expect(receiver.listening, isFalse);
    await holder.close(force: true);
    expect(await receiver.start(), isTrue);
    expect(receiver.listening, isTrue);
    await receiver.stop();
  });
}
