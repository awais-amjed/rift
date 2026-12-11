import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../cubits/vault/vault_cubit.dart';
import 'search_index.dart';

/// Opens the message search index with the vault's seed, once the vault is
/// open and again whenever the seed changes (a restore, a new vault). A
/// reset clears the index itself (`VaultCubit`). Nothing on the web.
class SearchListener extends StatefulWidget {
  final Widget child;

  const SearchListener({super.key, required this.child});

  @override
  State<SearchListener> createState() => _SearchListenerState();
}

class _SearchListenerState extends State<SearchListener> {
  @override
  void initState() {
    super.initState();
    if (!kIsWeb) _follow(context.read<VaultCubit>().state.masterSeed);
  }

  void _follow(String? seed) {
    if (seed != null) SearchIndex.instance.adopt(seed);
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return widget.child;
    return BlocListener<VaultCubit, VaultState>(
      listenWhen: (before, after) => before.masterSeed != after.masterSeed,
      listener: (_, state) => _follow(state.masterSeed),
      child: widget.child,
    );
  }
}
