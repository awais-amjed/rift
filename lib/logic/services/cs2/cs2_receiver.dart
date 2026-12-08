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
  Future<bool>? _starting;

  /// Counts [stop]s, so a start that finishes after one closes what it
  /// opened rather than keep the port for good.
  int _stops = 0;

  /// The posts that carried the right token.
  Stream<Map<String, Object?>> get posts => _posts.stream;

  /// Whether it is listening now.
  bool get listening => _server != null;

  /// Starts listening, and says whether it is. A port another program holds
  /// is logged, not thrown, and the start can be tried again later.
  Future<bool> start() {
    if (_server != null) return Future.value(true);
    return _starting ??= _bind().whenComplete(() => _starting = null);
  }

  Future<bool> _bind() async {
    final stops = _stops;
    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    } catch (e) {
      HelperMethods.printDebug('Cs2Receiver: could not listen on $port – $e');
      return false;
    }
    if (stops != _stops) {
      await server.close(force: true);
      return false;
    }
    _server = server;
    server.listen(
      _answer,
      onError: (Object e) {
        HelperMethods.printDebug('Cs2Receiver: $e');
      },
    );
    return true;
  }

  Future<void> stop() async {
    _stops++;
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
