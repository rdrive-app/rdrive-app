const platformThumbnailImageExtensions = {'heic', 'heif', 'tif', 'tiff'};

bool needsPlatformThumbnail(String? name) {
  if (name == null) return false;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return platformThumbnailImageExtensions.contains(
    name.substring(dot + 1).toLowerCase(),
  );
}
