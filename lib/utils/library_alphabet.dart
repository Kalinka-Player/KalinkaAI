import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../data_model/data_model.dart';
import 'catalog_casefold.dart';

/// Only these localfiles endpoints order their results by the folded name.
/// A filtered root, a recent shelf, or another source can have the same titles
/// in an entirely different order.
String? Function(BrowseItem)? libraryAlphabetFor(String? id) => switch (id) {
  'kalinka:localfiles:catalog:albums' ||
  'kalinka:localfiles:catalog:artists' ||
  'kalinka:localfiles:catalog:tracks' ||
  'kalinka:localfiles:catalog:playlists' => _initial,
  _ => null,
};

final _marks = RegExp(r'\p{M}', unicode: true);
final _word = RegExp(r'[\p{L}\p{N}_]', unicode: true);
final _digit = RegExp(r'[0-9]');

String? _initial(BrowseItem item) {
  // Localfiles pins this loose-track collection before all named albums.
  if (item.id == 'kalinka:localfiles:playlist:unknown_album') return null;
  final title =
      item.name ??
      item.album?.title ??
      item.artist?.name ??
      item.track?.title ??
      item.playlist?.name ??
      '';
  final normalized = unorm.nfkd(title).replaceAll(_marks, '');
  final initial = _word.firstMatch(normalized)?.group(0);
  if (initial == null || _digit.hasMatch(initial)) return '#';
  return String.fromCharCode(catalogCaseFold(initial).runes.first)
      .toUpperCase();
}
