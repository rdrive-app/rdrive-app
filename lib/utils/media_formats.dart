const platformThumbnailImageExtensions = {'heic', 'heif', 'tif', 'tiff'};

const rawImageExtensions = {
  '3fr',
  'ari',
  'arw',
  'bay',
  'cr2',
  'cr3',
  'crw',
  'dcr',
  'dng',
  'erf',
  'fff',
  'iiq',
  'k25',
  'kdc',
  'mef',
  'mos',
  'mrw',
  'nef',
  'nrw',
  'orf',
  'pef',
  'raf',
  'raw',
  'rw2',
  'rwl',
  'sr2',
  'srf',
  'srw',
  'x3f',
};

bool isRawImageFile(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return rawImageExtensions.contains(name.substring(dot + 1).toLowerCase());
}

bool needsPlatformThumbnail(String? name) {
  if (name == null) return false;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return platformThumbnailImageExtensions.contains(
    name.substring(dot + 1).toLowerCase(),
  );
}
