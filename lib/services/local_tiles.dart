import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';

/// Tile saglayici: once yerel "maps" klasorunden okur,
/// tile yoksa agdan (OpenStreetMap) yukler.
///
/// Yerel dosya duzeni: <localDir>/<z>/<x>/<y>.png
class LocalFirstTileProvider extends TileProvider {
  LocalFirstTileProvider({required this.localDir})
      : _hasLocalDir = _dirExistsSafely(localDir),
        super(headers: {
          // OSM sunucuları geçerli bir User-Agent ister. Bu değer
          // önceden konur; TileLayer'ın putIfAbsent'i üzerine yazmaz.
          'User-Agent': 'kervan-motor-koordinasyon/1.0 '
              '(Flutter; OpenStreetMap/CARTO tiles)',
        }) {
    // Aynı headers map'i paylaşılır: ag istekleri bu kimlikle gider.
    _remote = NetworkTileProvider(headers: headers);
  }

  final String localDir;
  final bool _hasLocalDir;
  late final NetworkTileProvider _remote;

  static bool _dirExistsSafely(String path) {
    if (path.isEmpty) return false;
    try {
      return Directory(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    if (_hasLocalDir) {
      final sep = Platform.pathSeparator;
      final file = File(
        '$localDir$sep${coordinates.z}$sep${coordinates.x}$sep${coordinates.y}.png',
      );
      try {
        if (file.existsSync()) {
          return FileImage(file);
        }
      } catch (_) {
        // Dosya okunamazsa agdan yuklemeye gec.
      }
    }
    // Yerel yok -> agdan yukle (TileLayer.urlTemplate kullanilir).
    return _remote.getImage(coordinates, options);
  }

  @override
  void dispose() {
    _remote.dispose();
    super.dispose();
  }
}

/// 'maps' tile klasorunu bulur:
/// 1) MOTOR_MAPS_DIR ortam degiskeni
/// 2) exe dizininden yukari dogru 'maps' aramasi
/// 3) cwd/maps
/// 4) yoksa bos dondurur (her sey agdan yuklenir)
String resolveMapsDir() {
  if (Platform.isAndroid || Platform.isIOS) {
    return '';
  }

  try {
    final env = Platform.environment['MOTOR_MAPS_DIR'];
    if (env != null && env.isNotEmpty && Directory(env).existsSync()) {
      return env;
    }
  } catch (_) {
    // yoksay
  }

  try {
    var dir = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 8; i++) {
      final candidate = '${dir.path}${Platform.pathSeparator}maps';
      if (Directory(candidate).existsSync()) return candidate;
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
  } catch (_) {
    // yoksay
  }

  try {
    final cwdCandidate = '${Directory.current.path}${Platform.pathSeparator}maps';
    if (Directory(cwdCandidate).existsSync()) return cwdCandidate;
  } catch (_) {
    // yoksay
  }

  return '';
}

/// Uygulama omru boyu tek ornek (her build'de yeniden olusturulmaz).
final LocalFirstTileProvider localTileProvider =
    LocalFirstTileProvider(localDir: resolveMapsDir());