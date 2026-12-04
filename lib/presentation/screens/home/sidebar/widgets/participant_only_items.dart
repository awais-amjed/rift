import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../common/context_menu/context_menu_item.dart';

/// "Mute all except {name}": the call goes quiet but for this one person,
/// on this device, until you take it back or the call ends — see
/// `LiveKitState.listeningOnlyTo`. Unmuting somebody else lets them through
/// too; choosing this on somebody held starts over with only them.
class ParticipantHearOnlyItem extends StatelessWidget {
  final String targetUserId;
  final String name;

  const ParticipantHearOnlyItem({
    super.key,
    required this.targetUserId,
    required this.name,
  });

  @override
  Widget build(BuildContext context) {
    final only = context.select(
      (LiveKitCubit c) =>
          c.state.listeningOnlyTo?.contains(targetUserId) ?? false,
    );
    return ContextMenuItem(
      icon: Icons.hearing_rounded,
      label: 'Mute all except $name',
      isOn: only,
      onTap: () =>
          context.read<LiveKitCubit>().setListeningOnlyTo(targetUserId, !only),
    );
  }
}

/// "Talk only to {name}": only this person receives your microphone, for
/// this call — see `LiveKitState.voiceOnlyFor`. The call server enforces it,
/// as it does "Hide voice from {name}". Turning that off on somebody else
/// lets them hear you too.
class ParticipantVoiceOnlyItem extends StatelessWidget {
  final String targetUserId;
  final String name;

  const ParticipantVoiceOnlyItem({
    super.key,
    required this.targetUserId,
    required this.name,
  });

  @override
  Widget build(BuildContext context) {
    final only = context.select(
      (LiveKitCubit c) => c.state.voiceOnlyFor?.contains(targetUserId) ?? false,
    );
    return ContextMenuItem(
      icon: Icons.record_voice_over_rounded,
      label: 'Talk only to $name',
      isOn: only,
      onTap: () =>
          context.read<LiveKitCubit>().setVoiceOnlyFor(targetUserId, !only),
    );
  }
}
