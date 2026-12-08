import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../helper_methods.dart';

/// Hears CS2's Game State Integration posts (#27), on this computer only.
///
/// Every request is answered 200, or CS2 keeps sending the same state again;
/// only a post carrying the token the config file was written with is
/// passed on.
class Cs2Receiver {
  /// More than CS2 sends for the parts the config file asks for.
  static const int _maxBody = 64 * 1024;

  final int port;
  final String token;

  Cs2Receiver({required this.port, required this.token});

  final _posts = StreamController<Map<String, Object?>>.broadcast();
  HttpServer? _server;

  /// The posts that carried the right token.
  Stream<Map<String, Object?>> get posts => _posts.stream;

  /// Starts listening. A port another program holds is logged, not thrown:
  /// you are then simply never reported dead.
  Future<void> start() async {
    if (_server != null) return;
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      _server = server;
      server.listen(
        _answer,
        onError: (Object e) {
          HelperMethods.printDebug('Cs2Receiver: $e');
        },
      );
    } catch (e) {
      HelperMethods.printDebug('Cs2Receiver: could not listen on $port – $e');
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _answer(HttpRequest request) async {
    try {
      final bytes = <int>[];
      await for (final chunk in request) {
        bytes.addAll(chunk);
        if (bytes.length > _maxBody) break;
      }
      request.response.statusCode = HttpStatus.ok;
      await request.response.close();
      if (request.method != 'POST' || bytes.length > _maxBody) return;
      final post = accept(utf8.decode(bytes, allowMalformed: true), token);
      if (post != null && !_posts.isClosed) _posts.add(post);
    } catch (e) {
      HelperMethods.printDebug('Cs2Receiver: $e');
    }
  }

  /// [body] as a post, if it is a JSON object carrying [token].
  static Map<String, Object?>? accept(String body, String token) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, Object?>) return null;
    final auth = decoded['auth'];
    if (auth is! Map || auth['token'] != token) return null;
    return decoded;
  }
}
