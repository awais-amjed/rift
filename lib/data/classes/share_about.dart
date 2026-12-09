import 'dart:convert';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// What a share shows: the whole screen, an app's window, a game, or a
/// browser's tab. [fromString] reads any value it does not know as [window],
/// which names nothing it cannot back up; an app from before [tab] reads one
/// that way.
enum ShareAboutKind {
  screen,
  window,
  game,
  tab;

  static ShareAboutKind fromString(String value) => switch (value) {
    'screen' => ShareAboutKind.screen,
    'game' => ShareAboutKind.game,
    'tab' => ShareAboutKind.tab,
    _ => ShareAboutKind.window,
  };

  String toJson() => name;
}

/// What somebody's share says it shows, as the people who hold the channel's
/// key read it (CALLS.md, *What a share says it shows*).
///
/// There is deliberately no title here: a window's title can name what is
/// open in it ("passwords.txt – Notepad"), so only the app or the game is
/// ever said.
class ShareAbout extends Equatable {
  final ShareAboutKind kind;

  /// The app ("Google Chrome") or the game ("Counter-Strike 2"); null for a
  /// whole screen, and for a window whose app could not be named.
  final String? name;

  /// The app's or game's icon, a PNG of 48 px at most.
  final Uint8List? icon;

  /// Whether the share carries its sound.
  final bool sound;

  const ShareAbout({
    required this.kind,
    this.name,
    this.icon,
    required this.sound,
  });

  /// What it shows, as every place says it: "Entire Screen", "Playing
  /// Counter-Strike 2", "Google Chrome", or "A window" for one whose app
  /// could not be named.
  String get words => switch (kind) {
    ShareAboutKind.screen => 'Entire Screen',
    ShareAboutKind.game => 'Playing ${name ?? 'a game'}',
    ShareAboutKind.window => name ?? 'A window',
    ShareAboutKind.tab => 'A browser tab',
  };

  /// [words] without "Playing": where the share's own tile names it, beside
  /// nothing else that could make the game read as something else.
  String get title => switch (kind) {
    ShareAboutKind.game => name ?? 'A game',
    _ => words,
  };

  /// [who] is the identity of the connection the share goes out on, sealed
  /// in so the text cannot be copied onto somebody else's share.
  Map<String, dynamic> toJson(String who) => {
    'v': 1,
    'who': who,
    'kind': kind.toJson(),
    if (name != null) 'name': name,
    if (icon != null) 'icon': base64Encode(icon!),
    'sound': sound,
  };

  /// Null unless [json] is version 1 and was sealed for [who].
  static ShareAbout? fromJson(
    Map<String, dynamic> json, {
    required String who,
  }) {
    if (json['v'] != 1 || json['who'] != who) return null;
    final kind = json['kind'];
    final name = json['name'];
    final icon = json['icon'];
    final sound = json['sound'];
    if (kind is! String || sound is! bool) return null;
    if (name != null && name is! String) return null;
    if (icon != null && icon is! String) return null;
    Uint8List? iconBytes;
    if (icon is String) {
      try {
        iconBytes = base64Decode(icon);
      } on FormatException {
        iconBytes = null;
      }
    }
    final trimmed = (name as String?)?.trim();
    return ShareAbout(
      kind: ShareAboutKind.fromString(kind),
      name: trimmed == null || trimmed.isEmpty ? null : trimmed,
      icon: iconBytes,
      sound: sound,
    );
  }

  @override
  List<Object?> get props => [kind, name, icon, sound];
}
