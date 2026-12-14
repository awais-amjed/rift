import 'package:material_ui/material_ui.dart';

import 'app_button.dart';

/// Where a paged list's `ListLoadingFooter` was, once its next page failed.
///
/// The footer asks for the page every time it is laid out, so leaving it up
/// over a failure either asks again on every rebuild or, once the cubit stops
/// asking, spins for good. A failed page waits for this button instead.
class LoadMoreRetry extends StatelessWidget {
  final VoidCallback onRetry;

  const LoadMoreRetry({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: AppButton(
          label: 'Couldn\'t load more. Try again',
          variant: AppButtonVariant.secondary,
          onPressed: onRetry,
        ),
      ),
    );
  }
}
