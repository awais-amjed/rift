part of 'share_about_cubit.dart';

/// What each member's share says it shows, as this device could open it.
class ShareAboutState extends Equatable {
  /// userId → their share's description. Somebody whose text this device
  /// cannot open (no key yet, tampered, sealed for somebody else) is simply
  /// not here, and their share is drawn as it was before #24.
  final Map<String, ShareAbout> byUser;

  const ShareAboutState({this.byUser = const {}});

  @override
  List<Object?> get props => [byUser];
}
