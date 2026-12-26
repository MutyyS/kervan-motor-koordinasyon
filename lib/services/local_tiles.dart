import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';

/// Tile saglayici: once yerel "maps" klasorunden okur,
/// tile yoksa agdan (OpenStreetMap) yukler.
///
/// Yerel dosya duzeni: <localDir>/<z>/<x>/<y>.png
class LocalFirstTileProvider extends TileProvider {
  LocalFirstTileProvider({required this.localDir})
      : super(headers: {
          // OSM sunucuları geçerli bir User-Agent ister. Bu değer
          // önceden konur; TileLayer'ın putIfAbsent'i üzerine yazmaz.
          'User-Agent': 'motor-koordinasyon/1.0 '
              '(Flutter desktop; OpenStreetMap/CARTO tiles; personal offline map demo)',
        }) {
    // Aynı headers map'i paylaşılır: ag istekleri bu kimlikle gider.
    _remote = NetworkTileProvider(headers: headers);
  }

  final String localDir;
  late final NetworkTileProvider _remote;
  int _debugCount = 0;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final sep = Platform.pathSeparator;
    final file = File(
      '$localDir$sep${coordinates.z}$sep${coordinates.x}$sep${coordinates.y}.png',
    );
    final local = file.existsSync();
    if (_debugCount < 60) {
      _debugCount++;
      print('[TILE] ${coordinates.z}/${coordinates.x}/${coordinates.y} -> ${local ? "LOCAL" : "REMOTE"} | dir=$localDir | file=${file.path}');
    }
    if (local) {
      return FileImage(file);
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
/// 4) yoksa exe dizani/maps (bulunamazsa her sesey agdan yuklenir)
String resolveMapsDir() {
  final env = Platform.environment['MOTOR_MAPS_DIR'];
  if (env != null && env.isNotEmpty && Directory(env).existsSync()) {
    return env;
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

  final cwdCandidate = '${Directory.current.path}${Platform.pathSeparator}maps';
  if (Directory(cwdCandidate).existsSync()) return cwdCandidate;

  return '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}maps';
}

/// Uygulama omru boyu tek ornek (her build'de yeniden olusturulmaz).
final LocalFirstTileProvider localTileProvider =
    LocalFirstTileProvider(localDir: resolveMapsDir());