import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../common/context_menu/context_menu_item.dart';

/// "Hide voice from {name}": the one item on a participant's menu that is
/// about what *they* hear, not what you do. The call server stops sending
/// them your microphone, in every call, until you take it back — see
/// `VoicePrivacy`.
class ParticipantHideVoiceItem extends StatelessWidget {
  final String targetUserId;
  final String name;

  const ParticipantHideVoiceItem({
    super.key,
    required this.targetUserId,
    required this.name,
  });

  @override
  Widget build(BuildContext context) {
    // Kept from them by "Talk only to {name}" on somebody else is hidden
    // too, so turning this off is what lets them hear you. Both asked every
    // build: a select skipped by `||` would drop its listener.
    final hiddenEverywhere = context.select(
      (AppCubit c) => c.state.voiceHiddenFrom.contains(targetUserId),
    );
    final withheld = context.select(
      (LiveKitCubit c) => c.state.withholdsVoiceFrom(targetUserId),
    );
    final hidden = hiddenEverywhere || withheld;
    return ContextMenuItem(
      icon: Icons.voice_over_off_rounded,
      label: 'Hide voice from $name',
      isOn: hidden,
      onTap: () => context.read<LiveKitCubit>().setVoiceHiddenFrom(
        targetUserId,
        !hidden,
      ),
    );
  }
}
