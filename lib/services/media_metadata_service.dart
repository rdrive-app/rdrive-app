import 'dart:io';

import 'package:exif/exif.dart';
import 'package:photo_manager/photo_manager.dart';

import '../data/models.dart';

class MediaMetadataService {
  const MediaMetadataService();

  static Future<RDriveMediaMetadata> readLocal(AssetEntity asset) async {
    String? make;
    String? model;
    String? lensModel;
    String? creator;
    String? copyright;
    String? software;
    String? capturedAtLocal;
    String? exposureTimeText;
    double? fNumber;
    int? iso;
    double? focalLengthMm;
    int? focalLength35mm;
    double? exposureBiasEv;
    String? flash;
    String? whiteBalance;
    double? latitude;
    double? longitude;
    double? altitudeM;

    if (asset.type == AssetType.image) {
      File? file;
      try {
        file = await asset.originFile;
      } catch (_) {
        file = null;
      }
      if (file != null && await file.exists()) {
        try {
          final tags = await readExifFromFile(file, details: false);
          make = _tagText(tags, 'Image Make');
          model = _tagText(tags, 'Image Model');
          lensModel = _tagText(tags, 'EXIF LensModel');
          creator = _tagText(tags, 'Image Artist');
          copyright = _tagText(tags, 'Image Copyright');
          software = _tagText(tags, 'Image Software');
          capturedAtLocal = _tagText(tags, 'EXIF DateTimeOriginal');
          exposureTimeText = _tagText(tags, 'EXIF ExposureTime');
          fNumber = _tagDouble(tags, 'EXIF FNumber');
          iso = _tagInt(tags, 'EXIF ISOSpeedRatings');
          focalLengthMm = _tagDouble(tags, 'EXIF FocalLength');
          focalLength35mm = _tagInt(tags, 'EXIF FocalLengthIn35mmFilm');
          exposureBiasEv = _tagDouble(tags, 'EXIF ExposureBiasValue');
          flash = _tagText(tags, 'EXIF Flash');
          whiteBalance = _tagText(tags, 'EXIF WhiteBalance');
          latitude = _gpsCoordinate(
            tags['GPS GPSLatitude'],
            tags['GPS GPSLatitudeRef']?.printable,
            negativeRef: 'S',
          );
          longitude = _gpsCoordinate(
            tags['GPS GPSLongitude'],
            tags['GPS GPSLongitudeRef']?.printable,
            negativeRef: 'W',
          );
          altitudeM = _tagDouble(tags, 'GPS GPSAltitude');
          if (altitudeM != null &&
              tags['GPS GPSAltitudeRef']?.printable.trim() == '1') {
            altitudeM = -altitudeM;
          }
        } catch (_) {
          // EXIF is optional; the media remains viewable without it.
        }
      }
    }

    return RDriveMediaMetadata(
      width: asset.orientatedWidth > 0 ? asset.orientatedWidth : null,
      height: asset.orientatedHeight > 0 ? asset.orientatedHeight : null,
      durationMs: asset.type == AssetType.video || asset.type == AssetType.audio
          ? asset.duration * 1000
          : null,
      format: _formatFromAsset(asset),
      make: make,
      model: model,
      lensModel: lensModel,
      creator: creator,
      copyright: copyright,
      software: software,
      capturedAt: asset.createDateTime.toIso8601String(),
      capturedAtLocal: capturedAtLocal,
      exposureTimeText: exposureTimeText,
      fNumber: fNumber,
      iso: iso,
      focalLengthMm: focalLengthMm,
      focalLength35mm: focalLength35mm,
      exposureBiasEv: exposureBiasEv,
      flash: flash?.trim(),
      whiteBalance: whiteBalance?.trim(),
      latitude: latitude ?? asset.latitude,
      longitude: longitude ?? asset.longitude,
      altitudeM: altitudeM,
      title: asset.title?.trim().isEmpty == true ? null : asset.title?.trim(),
    );
  }

  static String? _formatFromAsset(AssetEntity asset) {
    final title = asset.title ?? '';
    final dot = title.lastIndexOf('.');
    if (dot < 0 || dot == title.length - 1) return null;
    return title.substring(dot + 1).toUpperCase();
  }

  static String? _tagText(Map<String, IfdTag> tags, String key) {
    final value = tags[key]?.printable.trim();
    if (value == null || value.isEmpty) return null;
    return value;
  }

  static double? _tagDouble(Map<String, IfdTag> tags, String key) {
    final tag = tags[key];
    if (tag == null) return null;
    final values = tag.values;
    if (values is IfdRatios && values.ratios.isNotEmpty) {
      return values.ratios.first.toDouble();
    }
    if (values is IfdInts && values.ints.isNotEmpty) {
      return values.ints.first.toDouble();
    }
    return double.tryParse(tag.printable.trim());
  }

  static int? _tagInt(Map<String, IfdTag> tags, String key) {
    final tag = tags[key];
    if (tag == null) return null;
    final values = tag.values;
    if (values is IfdInts && values.ints.isNotEmpty) {
      return values.ints.first;
    }
    return int.tryParse(tag.printable.trim());
  }

  static double? _gpsCoordinate(
    IfdTag? tag,
    String? reference, {
    required String negativeRef,
  }) {
    if (tag == null) return null;
    final values = tag.values;
    double? value;
    if (values is IfdRatios && values.ratios.isNotEmpty) {
      final ratios = values.ratios;
      value = ratios.first.toDouble();
      if (ratios.length >= 2) value += ratios[1].toDouble() / 60;
      if (ratios.length >= 3) value += ratios[2].toDouble() / 3600;
    }
    if (value == null) return null;
    if (reference?.trim().toUpperCase() == negativeRef) {
      value = -value;
    }
    if (!value.isFinite) return null;
    return value;
  }
}
