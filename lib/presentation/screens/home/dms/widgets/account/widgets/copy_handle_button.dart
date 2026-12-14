import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../../data/constants.dart';
import '../../../../../../common/app_button.dart';
import '../../../../../../theme/theme_context.dart';

/// Copy handle, on your account: the accent button, since passing the
/// handle on is what the account is for. It copies the bare handle, which is
/// what anybody types to add you, and says Copied for a moment after.
class CopyHandleButton extends StatefulWidget {
  final String handle;

  /// Whether it fills the width it is given, as it does in a row of two.
  final bool expanded;

  const CopyHandleButton({
    super.key,
    required this.handle,
    this.expanded = false,
  });

  @override
  State<CopyHandleButton> createState() => _CopyHandleButtonState();
}

class _CopyHandleButtonState extends State<CopyHandleButton> {
  bool _copied = false;
  Timer? _clear;

  @override
  void dispose() {
    _clear?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.handle));
    if (!mounted) return;
    setState(() => _copied = true);
    _clear?.cancel();
    _clear = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppButton(
      label: _copied ? 'Copied' : 'Copy handle',
      icon: Icon(
        _copied ? Icons.check_rounded : Icons.copy_rounded,
        size: K.iconInline,
        color: context.theme.onPrimary,
      ),
      expanded: widget.expanded,
      onPressed: _copy,
    );
  }
}
