import 'package:flutter_bloc/flutter_bloc.dart';

import '../../services/search/backfill_progress.dart';

/// What the background download for search is doing, for settings' Search
/// tab. `SearchListener` hands [report] to the download it runs; nothing
/// here asks anything of a server. Not kept between runs.
class SearchProgressCubit extends Cubit<BackfillProgress> {
  SearchProgressCubit() : super(const BackfillProgress());

  void report(BackfillProgress progress) {
    if (!isClosed) emit(progress);
  }
}
