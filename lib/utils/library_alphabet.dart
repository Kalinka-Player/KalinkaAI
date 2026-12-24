import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import '../data_model/data_model.dart';
import '../widgets/alphabetical_list.dart';
import 'catalog_casefold.dart';

/// Only these localfiles endpoints order their results by the folded name.
/// A filtered root, a recent shelf, or another source can have the same titles
/// in an entirely different order.
String? Function(BrowseItem)? libraryAlphabetFor(String? id) => switch (id) {
  'kalinka:localfiles:catalog:albums' ||
  'kalinka:localfiles:catalog:artists' ||
  'kalinka:localfiles:catalog:tracks' ||
  'kalinka:localfiles:catalog:playlists' => _initial,
  // Several music sources at the top are listed as configured: the index
  // then finds them out of order and gives up.
  'kalinka:localfiles:catalog:files' => _folderInitial,
  final id? when id.startsWith('kalinka:localfiles:catalog:folder.') =>
    _folderInitial,
  _ => null,
};

/// A folder lists its subfolders by folded name, then its own tracks by file
/// name, which their titles do not show.
String? _folderInitial(BrowseItem item) =>
    item.browseTypeIn(folder: true) == BrowseType.folder
    ? _initial(item)
    : AlphabetSection.tracks;

/// The runs a server's [index] names, as the app shows them: the digits as
/// one, what is listed ahead of the letters under none, and a folder's tracks
/// after them.
List<(int, String?)> letterRuns(LetterIndex index) {
  final runs = <(int, String?)>[];
  for (final (:letter, :offset) in index.letters) {
    final label = letter.isEmpty
        ? null
        : _digit.hasMatch(letter)
        ? '#'
        : letter;
    if (runs.isEmpty || runs.last.$2 != label) runs.add((offset, label));
  }
  if (index.tracksOffset case final tracks?) {
    runs.add((tracks, AlphabetSection.tracks));
  }
  return runs;
}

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
  final initial = normalized.characters.where(_word.hasMatch).firstOrNull;
  if (initial == null || _digit.hasMatch(initial)) return '#';
  return catalogCaseFold(initial).characters.first.toUpperCase();
}
