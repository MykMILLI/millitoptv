import 'dart:math' as math;

/// Picks a random title for "Shuffle".
///
/// Prefers titles that have not been watched, avoids repeating [exclude] when
/// another choice exists (so "Shuffle again" always changes the pick), and
/// falls back to watched titles only when nothing unwatched is left.
/// Returns null for an empty list.
T? pickShuffle<T>(
  List<T> items, {
  required bool Function(T item) watched,
  T? exclude,
  math.Random? random,
}) {
  if (items.isEmpty) return null;
  final rng = random ?? math.Random();
  var pool = items.where((item) => !watched(item)).toList();
  if (pool.isEmpty) pool = List<T>.of(items);
  if (exclude != null && pool.length > 1) {
    pool = pool.where((item) => item != exclude).toList();
  }
  return pool[rng.nextInt(pool.length)];
}
