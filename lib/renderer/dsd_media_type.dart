/// The types a DSD file is declared as: the renderer protocol's own and the
/// spellings servers and plugins give DSF and DSDIFF.
const _dsdMediaTypes = {
  'audio/dsd',
  'audio/x-dsd',
  'audio/dsf',
  'audio/x-dsf',
  'audio/dff',
  'audio/x-dff',
};

/// Whether [mimeType], parameters aside, names a DSD file.
bool isDsdMediaType(String mimeType) =>
    _dsdMediaTypes.contains(mimeType.split(';').first.trim().toLowerCase());
