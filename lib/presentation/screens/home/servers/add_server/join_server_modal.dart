import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/apis/joining_api.dart';
import '../../../../../data/classes/resolved_invite.dart';
import '../../../../../data/constants.dart';
import '../../../../../data/invite_link.dart';
import '../../../../../data/repositories/session_repository.dart';
import '../../../../../logic/cubits/central_dm/central_dm_cubit.dart';
import '../../../../../logic/cubits/server/server_cubit.dart';
import '../../../../../logic/cubits/supabase_backup/supabase_backup_cubit.dart';
import '../../../../../logic/cubits/vault/vault_cubit.dart';
import '../../../../../logic/helper_methods.dart';
import '../../../../../logic/services/join_defaults.dart';
import '../../../../../logic/services/server_username.dart';
import '../../../../common/app_button.dart';
import '../../../../common/app_modal.dart';
import '../../../../common/app_text_field.dart';
import '../../../../common/hint_card.dart';
import '../../../../common/message_banner.dart';
import '../../../../common/no_central_account.dart';
import '../../../../common/server_icon.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';

/// Over the widget budget and one job: the second join step, how you will
/// appear on the server.
///
/// The second join step: how you will appear on a server that has already
/// answered to its invite.
///
/// Takes a [ResolvedInvite] rather than a link, so there is nothing here to
/// validate but two names — and both start filled in where they can be: the
/// username from the central handle, the display name from the last server
/// joined, or both as they were on a server being rejoined ([JoinDefaults]). Someone on their fifth server should be pressing
/// one button, not retyping who they are.
///
/// Also the last step of the browser. A listing is an address and an invite
/// code, which is exactly what a resolved invite holds — so arriving from the
/// directory lands here directly rather than on a second registration path.
class JoinServerModal extends StatefulWidget {
  final ResolvedInvite invite;

  /// Called once the join has landed.
  ///
  /// [joinedAsAdmin] is what lets the flow ask an admin the questions the
  /// create flow asks — description, tags, whether to list it. Somebody whose
  /// server was made for them by the self-hosted console joins their own
  /// server rather than creating it, and was never offered any of them.
  final void Function({required bool joinedAsAdmin}) onSuccess;
  final VoidCallback onCancel;

  const JoinServerModal({
    super.key,
    required this.invite,
    required this.onSuccess,
    required this.onCancel,
  });

  @override
  State<JoinServerModal> createState() => _JoinServerModalState();
}

class _JoinServerModalState extends State<JoinServerModal> {
  /// A dialog's header badge is this size (`IconTile.title`).
  static const double _iconSize = 36;

  final _usernameCtrl = TextEditingController();
  final _displayNameCtrl = TextEditingController();

  bool _isLoading = false;
  String? _error;

  /// Whether this link needs a Rift account. A link typed in has said so
  /// already; a listing has not, so it is asked once the form is open.
  late bool _needsAccount = widget.invite.needsAccount;

  /// The server's answer for this invite, which the join goes on with
  /// rather than asking again: a typed link's from the start, a listing's
  /// once [_askNeedsAccount] has it.
  late ResolvedInvite? _answered = widget.invite.asked ? widget.invite : null;

  /// The server is being asked. Join waits for it: pressed sooner, the join
  /// asked central for a pass before the note saying it would had shown.
  bool _askingAccount = false;

  bool get _canSubmit =>
      ServerUsername.isValid(_usernameCtrl.text) &&
      _displayNameCtrl.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    final defaults = JoinDefaults.of(
      centralHandle: context.read<CentralDmCubit>().state.myHandle,
      servers: context.read<ServerCubit>().state.servers,
      serverUrl: widget.invite.serverUrl,
      serverId: widget.invite.serverId,
    );
    _usernameCtrl.text = defaults.username;
    _displayNameCtrl.text = defaults.displayName;
    if (_answered == null) {
      _askingAccount = true;
      _askNeedsAccount();
    }
  }

  Future<void> _askNeedsAccount() async {
    final invite = widget.invite;
    final resolved = await JoiningApi(
      context.read<SessionRepository>(),
    ).resolveInvite(InviteLink.build(invite.serverUrl, invite.inviteCode));
    if (!mounted) return;
    // A failed ask lets Join go on: the join resolves the link again, and a
    // server that cannot answer here will not let anybody in there either.
    final answered = resolved.invite;
    setState(() {
      _askingAccount = false;
      if (answered?.needsAccount == true) _needsAccount = true;
      if (answered?.serverId == invite.serverId) _answered = answered;
    });
  }

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _displayNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final invite = widget.invite;
    // Read before the wait: the server is joined whether or not this dialog
    // is still open when the answer comes.
    final servers = context.read<ServerCubit>();
    final result = await context.read<VaultCubit>().registerOnServer(
      supabaseUrl: invite.serverUrl,
      inviteCode: invite.inviteCode,
      username: _usernameCtrl.text.trim(),
      displayName: _displayNameCtrl.text.trim(),
      invite: _answered,
    );

    if (!result.success) {
      if (!mounted) return;
      setState(() {
        _error = result.error;
        _isLoading = false;
      });
      return;
    }

    // The join brings the server's details — add directly. Even with the
    // dialog gone: the server has the member and the invite is spent, so a
    // join left off the list could not be made again.
    final data = result.data!;
    final token = data['token'] as String;
    // Kept under the address joined, which for a link that needs a Rift
    // account is the server's own (`joinAddress`).
    final added = servers.addServer(
      result.serverUrl!,
      token,
      data,
      detailsRead: result.detailsRead,
    );
    if (!mounted) return;
    if (added == null) {
      // Refused, and the notice says why.
      setState(() => _isLoading = false);
      return;
    }

    setState(() => _isLoading = false);
    // Somebody who left and came back is still the member they were — the
    // server kept the row, and the names typed above were not applied — so
    // say which account they are in as rather than let the old name surprise
    // them.
    final rejoinedAs = data['rejoined'] == true
        ? ((data['user'] as Map?)?['display_name'] as String?)
        : null;
    HelperMethods.showSuccess(
      message: rejoinedAs == null
          ? 'Joined ${invite.serverName}'
          : 'Welcome back to ${invite.serverName} — you are $rejoinedAs again',
    );

    // Read off the join's answer rather than the roster, which has not
    // been fetched yet at this point.
    final permissions =
        (data['user'] as Map?)?['permissions'] as Map<String, dynamic>?;
    widget.onSuccess(joinedAsAdmin: permissions?['is_server_admin'] == true);
  }

  @override
  Widget build(BuildContext context) {
    final invite = widget.invite;
    final signedIn = context.select<SupabaseBackupCubit, bool>(
      (c) => c.state.isSignedIn,
    );
    // Shown, not enforced: somebody who left this server in privacy mode is
    // still a member and gets back in; anybody new hears the server say no.
    final blocked = _needsAccount && !signedIn;
    // Escape and a click outside close a dialog: held while the join is in
    // flight, as Back and the X are ([AppModal.closable]).
    return PopScope(canPop: !_isLoading, child: _modal(invite, blocked));
  }

  Widget _modal(ResolvedInvite invite, bool blocked) {
    return AppModal(
      pageOnPhone: true,
      onBack: widget.onCancel,
      closable: !_isLoading,
      title: 'Join ${invite.serverName}',
      titleIcon: ServerIcon(
        supabaseUrl: invite.serverUrl,
        serverId: invite.serverId,
        name: invite.serverName,
        iconPath: invite.iconPath,
        size: _iconSize,
      ),
      subtitle: 'Pick how you will appear on ${invite.host}',
      maxWidth: K.dialogWidth,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: MessageBanner(
                message: _error!,
                kind: MessageBannerKind.error,
              ),
            ),
          if (blocked) ...[
            const NoCentralAccount(
              need:
                  'This link needs a Rift account, so the server can ask '
                  'Rift to vouch for whoever joins through it.',
            ),
            const SizedBox(height: 12),
          ] else if (_needsAccount) ...[
            const HintCard(
              icon: Icons.verified_user_outlined,
              text:
                  'Rift will tell its own server you joined this server, so '
                  'it can vouch for your account. This server never sees your '
                  'email.',
            ),
            const SizedBox(height: 12),
          ],
          AppTextField(
            controller: _usernameCtrl,
            label: 'Username',
            hint: 'myusername',
            enabled: !_isLoading,
            autofocus: _usernameCtrl.text.isEmpty,
            // Anything the mention parser cannot express is refused at the
            // keystroke: a username with a space in it is a member nobody can
            // ever @-mention. See [ServerUsername].
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_.-]')),
            ],
            maxLength: ServerUsername.maxLength,
            // A refusal describes what was submitted, not what is being typed
            // now — "that username is taken" has to go once it is a different
            // username.
            onChanged: (_) => setState(() => _error = null),
          ),
          const SizedBox(height: 6),
          Text(
            ServerUsername.rule,
            style: AppText.label.copyWith(color: context.theme.textTertiary),
          ),
          const SizedBox(height: 12),
          AppTextField(
            controller: _displayNameCtrl,
            label: 'Display name',
            hint: 'How others will see you',
            enabled: !_isLoading,
            autofocus: _usernameCtrl.text.isNotEmpty,
            onChanged: (_) => setState(() => _error = null),
            onEditingComplete: _canSubmit && !_isLoading ? _submit : null,
          ),
        ],
      ),
      // Back first, then the way on — reading order should run from the way
      // out to the commit, not the other way round.
      actions: [
        AppButton(
          label: 'Back',
          variant: AppButtonVariant.secondary,
          onPressed: _isLoading ? null : widget.onCancel,
        ),
        AppButton(
          label: _isLoading ? 'Joining…' : 'Join server',
          onPressed: _canSubmit && !_isLoading && !_askingAccount
              ? _submit
              : null,
          isLoading: _isLoading,
        ),
      ],
    );
  }
}
