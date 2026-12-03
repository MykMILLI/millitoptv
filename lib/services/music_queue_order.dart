/// Shuffle order after songs were added to the queue.
///
/// [order] lists queue positions in the order they will play. [count] songs
/// were inserted at queue position [at]. Everything already in the order
/// keeps its place, so adding a song never reshuffles what is coming up.
/// With [playNext] the new songs play straight after [currentIndex] (the
/// queue position playing now, after the insert); otherwise they play last.
List<int> shuffleOrderAfterInsert(
  List<int> order, {
  required int at,
  required int count,
  required int currentIndex,
  required bool playNext,
}) {
  if (count <= 0) {
    return [...order];
  }
  final shifted = [for (final index in order) index >= at ? index + count : index];
  final added = [for (var i = 0; i < count; i++) at + i];
  if (!playNext) {
    return [...shifted, ...added];
  }
  final current = shifted.indexOf(currentIndex);
  final insertAt = current < 0 ? 0 : current + 1;
  return [
    ...shifted.sublist(0, insertAt),
    ...added,
    ...shifted.sublist(insertAt),
  ];
}
