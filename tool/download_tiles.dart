// Istanbul icin tile indirici (varsayilan: sadece Istanbul).
//
// Kullanim:
//   dart run tool/download_tiles.dart                       # OSM kaynagi, istanbul z10-14
//   dart run tool/download_tiles.dart --source=maptiler     # MapTiler streets stili (anahtar: map_config.dart)
//   dart run tool/download_tiles.dart --source=maptiler --force  # mevcut dosyalarin uzerine yaz
//   dart run tool/download_tiles.dart --only=turkey         # sadece turkiye dusuk zoom
//   dart run tool/download_tiles.dart --with-turkey         # istanbul + turkiye dusuk zoom
//   dart run tool/download_tiles.dart --zooms=10-12         # zoom araligini degistir
//   dart run tool/download_tiles.dart --out=maps            # cikti klasoru (varsayilan: maps)
//
// --force yoksa mevcut dosyalar atlanir (yarim indirme kaldigi yerden devam eder).
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:motor_koordinasyon/services/map_config.dart';

const _tileBase = 'https://tile.openstreetmap.org';
const _userAgent = 'motor-koordinasyon-app/1.0 (personal offline map demo)';

/// Basarisiz isteklerin durum kodu dagilimi (teshis icin).
final _failCodes = <String, int>{};

void _recordFail(String key) {
  _failCodes[key] = (_failCodes[key] ?? 0) + 1;
}

class _Region {
  const _Region(this.name, this.minLon, this.minLat, this.maxLon, this.maxLat, this.minZ, this.maxZ);

  final String name;
  final double minLon, minLat, maxLon, maxLat;
  final int minZ, maxZ;
}

/// Istanbul (il sinirlerine yakin)
const _istanbul = _Region('istanbul', 27.95, 40.80, 29.75, 41.45, 10, 14);

/// Turkiye dusuk zoom (rota genel gorunumu icin)
const _turkey = _Region('turkey-low', 25.5, 35.0, 45.0, 42.5, 5, 9);

int _lon2x(double lon, int z) => ((lon + 180) / 360 * (1 << z)).floor();

int _lat2y(double lat, int z) {
  final rad = lat * pi / 180;
  return ((1 - log(tan(rad) + 1 / cos(rad)) / pi) / 2 * (1 << z)).floor();
}

Future<void> main(List<String> args) async {
  var only = '';
  var minZOverride = -1;
  var maxZOverride = -1;
  var out = 'maps';
  var source = 'osm';
  var parallel = 6;
  var delayMs = 0;
  for (final a in args) {
    if (a.startsWith('--only=')) only = a.substring(7);
    if (a.startsWith('--zooms=')) {
      final parts = a.substring(8).split('-');
      minZOverride = int.parse(parts[0]);
      maxZOverride = parts.length > 1 ? int.parse(parts[1]) : minZOverride;
    }
    if (a.startsWith('--out=')) out = a.substring(6);
    if (a.startsWith('--source=')) source = a.substring(9);
    if (a.startsWith('--parallel=')) parallel = int.parse(a.substring(11));
    if (a.startsWith('--delay=')) delayMs = int.parse(a.substring(8));
  }
  final force = args.any((a) => a == '--force');

  if (source == 'maptiler' && MapConfig.maptilerApiKey.trim().isEmpty) {
    stderr.writeln('HATA: MapTiler anahtari bos. lib/services/map_config.dart dosyasini doldurun.');
    exit(1);
  }
  stdout.writeln('Kaynak: $source${source == 'maptiler' ? ' (${MapConfig.maptilerStyle})' : ''}${force ? ', overwrite: acik' : ''}');

  final withTurkey = args.any((a) => a == '--with-turkey');
  final regions = <_Region>[
    if (only.isEmpty || only == 'istanbul') _istanbul,
    if (only == 'turkey' || withTurkey) _turkey,
  ];

  final client = http.Client();
  var downloaded = 0, skipped = 0, failed = 0;

  for (final region in regions) {
    final minZ = minZOverride >= 0 ? minZOverride : region.minZ;
    final maxZ = maxZOverride >= 0 ? maxZOverride : region.maxZ;

    var total = 0;
    for (var z = minZ; z <= maxZ; z++) {
      total += (_lon2x(region.maxLon, z) - _lon2x(region.minLon, z) + 1) *
          (_lat2y(region.minLat, z) - _lat2y(region.maxLat, z) + 1);
    }
    stdout.writeln('== ${region.name}: z$minZ-z$maxZ, ~$total tile ==');

    for (var z = minZ; z <= maxZ; z++) {
      final xMin = _lon2x(region.minLon, z);
      final xMax = _lon2x(region.maxLon, z);
      final yMin = _lat2y(region.maxLat, z); // y guneye dogru artar
      final yMax = _lat2y(region.minLat, z);

      final jobs = <Future<int>>[];
      for (var x = xMin; x <= xMax; x++) {
        for (var y = yMin; y <= yMax; y++) {
          jobs.add(_fetchTile(client, out, z, x, y, source, force));
        }
      }
      // Paralel indirme (--parallel=N, varsayilan 6) + batch arasi --delay
      for (var i = 0; i < jobs.length; i += parallel) {
        final results = await Future.wait(jobs.skip(i).take(parallel));
        for (final r in results) {
          switch (r) {
            case 0:
              skipped++;
            case 1:
              downloaded++;
            default:
              failed++;
          }
        }
        if (delayMs > 0) {
          await Future<void>.delayed(Duration(milliseconds: delayMs));
        }
      }
      stdout.writeln('  z$z tamam: indirilen=$downloaded atlanan=$skipped basarisiz=$failed');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  client.close();
  stdout.writeln('BITTI: indirilen=$downloaded, mevcut=atlanan=$skipped, basarisiz=$failed -> $out/');
  if (_failCodes.isNotEmpty) {
    stdout.writeln('Basarisiz kod dagilimi: $_failCodes');
  }
}

/// 0 = atlandi (zaten var), 1 = indirildi, 2 = basarisiz
Future<int> _fetchTile(http.Client client, String out, int z, int x, int y, String source, bool force) async {
  final dir = Directory('$out/$z/$x');
  final file = File('${dir.path}${Platform.pathSeparator}$y.png');
  if (!force && file.existsSync() && file.lengthSync() > 0) return 0;

  final url = source == 'maptiler'
      ? 'https://api.maptiler.com/maps/${MapConfig.maptilerStyle}/256/$z/$x/$y.png?key=${MapConfig.maptilerApiKey.trim()}'
      : '$_tileBase/$z/$x/$y.png';
  for (var attempt = 1; attempt <= 3; attempt++) {
    try {
      final res = await client
          .get(Uri.parse(url), headers: {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 25));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        if (!dir.existsSync()) dir.createSync(recursive: true);
        await file.writeAsBytes(res.bodyBytes, flush: true);
        return 1;
      }
      // 400 (MapTiler out-of-bounds) / 404 (OSM): tile yok, tekrar deneme.
      if (res.statusCode == 400 || res.statusCode == 404) {
        _recordFail('HTTP ${res.statusCode}');
        return 2;
      }
      _recordFail('HTTP ${res.statusCode}');
    } catch (_) {
      _recordFail('exception');
      // hata, tekrar dene
    }
    // Throttle sonrası toparlanma icin uzun bekleme (deneme basina 1.5sn artan).
    await Future<void>.delayed(Duration(milliseconds: 1500 * attempt));
  }
  return 2;
}