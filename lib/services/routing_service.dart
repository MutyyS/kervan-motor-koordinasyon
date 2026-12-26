import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// Coğrafi bir nokta (geocode sonucu).
class GeoPoint {
  GeoPoint({
    required this.query,
    required this.displayName,
    required this.lat,
    required this.lon,
  });

  final String query;
  final String displayName;
  final double lat;
  final double lon;

  LatLng get latLng => LatLng(lat, lon);

  /// Kısa ad: display_name'in ilk virgül önceki parçası (örn. "Ankara").
  String get shortName {
    final parts = displayName.split(',');
    final first = parts.first.trim();
    return first.isEmpty ? query : first;
  }
}

/// OSRM'den gelen gerçek yol rotası.
class RealRoute {
  RealRoute({
    required this.origin,
    required this.destination,
    required this.distanceKm,
    required this.durationMinutes,
    required this.polyline,
  });

  final GeoPoint origin;
  final GeoPoint destination;
  final double distanceKm;
  final double durationMinutes;

  /// Gerçek yol eğrisi (haritada çizilir).
  final List<LatLng> polyline;
}

/// Ücretsiz OpenStreetMap servisleri: Nominatim (geocoding) + OSRM (yönlendirme).
class RoutingService {
  static const String _nominatim = 'https://nominatim.openstreetmap.org/search';
  static const String _osrm = 'https://router.project-osrm.org/route/v1/driving';
  static const Map<String, String> _headers = {
    'User-Agent': 'motor-koordinasyon-app/1.0 (demo)',
  };

  /// Şehir/ad -> koordinat (Nominatim).
  static Future<GeoPoint> geocode(String query) async {
    final uri = Uri.parse(_nominatim).replace(queryParameters: {
      'q': query,
      'format': 'jsonv2',
      'limit': '1',
      'accept-language': 'tr',
    });
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Nominatim HTTP ${res.statusCode}');
    }
    final list = jsonDecode(res.body) as List;
    if (list.isEmpty) {
      throw Exception('"$query" konumu bulunamadi.');
    }
    final first = list.first as Map<String, dynamic>;
    return GeoPoint(
      query: query,
      displayName: (first['display_name'] ?? query).toString(),
      lat: double.parse(first['lat'].toString()),
      lon: double.parse(first['lon'].toString()),
    );
  }

  /// İki nokta arasında gerçek yol rotası (OSRM).
  static Future<RealRoute> fetchRoute(GeoPoint origin, GeoPoint destination) async {
    return fetchMultiWaypointRoute([origin, destination]);
  }

  /// Birden çok waypoint'ten oluşan gerçek yol rotası (OSRM).
  /// Rota [waypoints].first'dan [waypoints].last'a gider ve aradaki tum
  /// waypoint'leri siralayarak gecer.
  static Future<RealRoute> fetchMultiWaypointRoute(List<GeoPoint> waypoints) async {
    if (waypoints.length < 2) {
      throw ArgumentError('En az iki waypoint gerekli.');
    }
    final coords = waypoints.map((w) => '${w.lon},${w.lat}').join(';');
    final uri = Uri.parse('$_osrm/$coords').replace(queryParameters: {
      'overview': 'full',
      'geometries': 'geojson',
    });
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw Exception('OSRM HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final routes = data['routes'] as List?;
    if (data['code'] != 'Ok' || routes == null || routes.isEmpty) {
      throw Exception('Rota bulunamadi (${data['message'] ?? data['code']}).');
    }
    final route = routes.first as Map<String, dynamic>;
    final geometry = route['geometry'] as Map<String, dynamic>;
    final polyline = (geometry['coordinates'] as List)
        .map((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
        .toList();
    return RealRoute(
      origin: waypoints.first,
      destination: waypoints.last,
      distanceKm: (route['distance'] as num).toDouble() / 1000.0,
      durationMinutes: (route['duration'] as num).toDouble() / 60.0,
      polyline: polyline,
    );
  }

  /// Belirli bir sınır kutusu (bbox) içinde yer arama (Nominatim).
  /// [bounded]=true ile sonuçlar sadece verilen kutuya sınırlanır.
  static Future<List<GeoPoint>> search(
    String query, {
    required double minLon,
    required double minLat,
    required double maxLon,
    required double maxLat,
    int limit = 6,
  }) async {
    final uri = Uri.parse(_nominatim).replace(queryParameters: {
      'q': query,
      'format': 'jsonv2',
      'limit': '$limit',
      'accept-language': 'tr',
      // viewbox: sol,ust,sag,alt (lon,lat ciftleri)
      'viewbox': '$minLon,$maxLat,$maxLon,$minLat',
      'bounded': '1',
    });
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Nominatim HTTP ${res.statusCode}');
    }
    final list = jsonDecode(res.body) as List;
    return list.map((e) {
      final m = e as Map<String, dynamic>;
      return GeoPoint(
        query: query,
        displayName: (m['display_name'] ?? query).toString(),
        lat: double.parse(m['lat'].toString()),
        lon: double.parse(m['lon'].toString()),
      );
    }).toList();
  }

  /// Tek bir noktadan tersine coğrafi kodlama (yer adı bulma).
  static Future<GeoPoint> reverseGeocode(double lat, double lon) async {
    final uri = Uri.parse('https://nominatim.openstreetmap.org/reverse').replace(queryParameters: {
      'lat': '$lat',
      'lon': '$lon',
      'format': 'jsonv2',
      'accept-language': 'tr',
      'zoom': '18',
    });
    final res = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Nominatim reverse HTTP ${res.statusCode}');
    }
    final m = jsonDecode(res.body) as Map<String, dynamic>;
    return GeoPoint(
      query: 'secilen-nokta',
      displayName: (m['display_name'] ?? '$lat,$lon').toString(),
      lat: lat,
      lon: lon,
    );
  }

  /// Her iki ucu geocode et (Nominatim nazik kullanım için arayı 1.1 sn) ve rota çek.
  static Future<RealRoute> routeBetween(String originQuery, String destQuery) async {
    final origin = await geocode(originQuery);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final destination = await geocode(destQuery);
    return fetchRoute(origin, destination);
  }
}