import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'services/local_tiles.dart';
import 'services/map_config.dart';
import 'services/routing_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MotorKoordinasyonApp());
}

class MotorKoordinasyonApp extends StatelessWidget {
  const MotorKoordinasyonApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppState(),
      child: MaterialApp(
        title: 'Kervan - Motosiklet',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F4C81)),
        ),
        home: const HomeScreen(),
      ),
    );
  }
}

// ==================== MODELS ====================
enum RideStatus {
  normal('Normal', 'Surus normal'),
  lagging('Geride', 'Geride kaldi / yetisiyor'),
  stoppedAtLight('Isikta', 'Isikta bekliyor'),
  lowFuel('Yakit Az', 'Yakiti azaliyor'),
  emergency('Acil', 'Acil durum bildirimi');

  const RideStatus(this.label, this.description);
  final String label;
  final String description;
}

class Rider {
  Rider({
    required this.id,
    required this.name,
    required this.bikeModel,
    required this.avgConsumptionPer100Km,
    required this.tankLiters,
    required this.currentFuelLiters,
    required this.latitude,
    required this.longitude,
    this.status = RideStatus.normal,
    this.isAdmin = false,
    this.lastUpdate,
  });

  final String id;
  final String name;
  final String bikeModel;
  final double avgConsumptionPer100Km;
  final double tankLiters;
  double currentFuelLiters;
  double latitude;
  double longitude;
  RideStatus status;
  bool isAdmin;
  DateTime? lastUpdate;

  double get rangeKm {
    if (avgConsumptionPer100Km <= 0) return 0;
    return (currentFuelLiters / avgConsumptionPer100Km) * 100;
  }

  double get tankRangeKm {
    if (avgConsumptionPer100Km <= 0) return 0;
    return (tankLiters / avgConsumptionPer100Km) * 100;
  }

  Rider copyWith({
    double? currentFuelLiters,
    double? latitude,
    double? longitude,
    RideStatus? status,
    DateTime? lastUpdate,
  }) {
    return Rider(
      id: id,
      name: name,
      bikeModel: bikeModel,
      avgConsumptionPer100Km: avgConsumptionPer100Km,
      tankLiters: tankLiters,
      currentFuelLiters: currentFuelLiters ?? this.currentFuelLiters,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      status: status ?? this.status,
      isAdmin: isAdmin,
      lastUpdate: lastUpdate ?? this.lastUpdate,
    );
  }
}

class RouteStop {
  RouteStop({
    required this.id,
    required this.name,
    required this.type,
    required this.distanceFromStartKm,
    this.note = '',
  });

  final String id;
  final String name;
  final StopType type;
  final double distanceFromStartKm;
  final String note;
}

enum StopType { start, fuel, rest, destination }

class AlertEvent {
  AlertEvent({
    required this.id,
    required this.riderName,
    required this.status,
    required this.time,
    required this.message,
  });

  final String id;
  final String riderName;
  final RideStatus status;
  final DateTime time;
  final String message;
}

class FuelPlanResult {
  FuelPlanResult({
    required this.limitingRider,
    required this.safeRangeKm,
    required this.suggestedStops,
    required this.notes,
  });

  final Rider limitingRider;
  final double safeRangeKm;
  final List<RouteStop> suggestedStops;
  final List<String> notes;
}

// ==================== PLANNER ====================
class RoutePlanner {
  static FuelPlanResult plan({
    required List<Rider> riders,
    required double totalDistanceKm,
    required List<RouteStop> fixedStops,
    double reserveRatio = 0.15,
  }) {
    if (riders.isEmpty) {
      throw ArgumentError('En az bir surucu gerekli.');
    }

    final sorted = [...riders]..sort((a, b) => a.rangeKm.compareTo(b.rangeKm));
    final limiting = sorted.first;

    final safeRangeKm = limiting.rangeKm * (1 - reserveRatio);
    final notes = <String>[
      'Planlama "${limiting.name}" surucusune gore yapildi (en dusuk menzil).',
      'Motosiklet: ${limiting.bikeModel}, tuketim: ${limiting.avgConsumptionPer100Km.toStringAsFixed(1)} L/100km, depo: ${limiting.tankLiters.toStringAsFixed(1)} L.',
      'Tahmini menzil: ${limiting.rangeKm.toStringAsFixed(0)} km, guvenli menzil (%${(reserveRatio * 100).toStringAsFixed(0)} rezerv): ${safeRangeKm.toStringAsFixed(0)} km.',
    ];

    final planned = <RouteStop>[...fixedStops];
    if (safeRangeKm <= 0) {
      notes.add('Uyari: Guvenli menzil hesaplanamadi.');
      return FuelPlanResult(
        limitingRider: limiting,
        safeRangeKm: 0,
        suggestedStops: planned..sort((a, b) => a.distanceFromStartKm.compareTo(b.distanceFromStartKm)),
        notes: notes,
      );
    }

    var nextStopAt = safeRangeKm;
    var stopCount = 1;
    while (nextStopAt < totalDistanceKm) {
      final existsNearby = planned.any((s) => s.type == StopType.fuel && (s.distanceFromStartKm - nextStopAt).abs() < 15);
      if (!existsNearby) {
        planned.add(RouteStop(
          id: 'auto-fuel-$stopCount',
          name: 'Yakit Duragi $stopCount',
          type: StopType.fuel,
          distanceFromStartKm: double.parse(nextStopAt.toStringAsFixed(1)),
          note: 'En az menzilli surucuye gore otomatik oneri.',
        ));
        stopCount++;
      }
      nextStopAt += safeRangeKm;
    }

    planned.sort((a, b) => a.distanceFromStartKm.compareTo(b.distanceFromStartKm));
    notes.add('Toplam rota: ${totalDistanceKm.toStringAsFixed(0)} km. Onerilen yakit duragi sayisi: ${planned.where((s) => s.type == StopType.fuel).length}.');

    return FuelPlanResult(
      limitingRider: limiting,
      safeRangeKm: safeRangeKm,
      suggestedStops: planned,
      notes: notes,
    );
  }
}

// ==================== APP STATE ====================
class AppState extends ChangeNotifier {
  AppState() {
    _seed();
    loadRiders().then((_) => notifyListeners());
  }

  /// Iki LatLng arasindaki yaklasik mesafeyi metre cinsinden dondurur.
  static double _distanceBetween(LatLng a, LatLng b) {
    const latFactor = 111000.0;
    final lngFactor = 111000.0 * cos(a.latitude * pi / 180);
    final dx = (b.longitude - a.longitude) * lngFactor;
    final dy = (b.latitude - a.latitude) * latFactor;
    return sqrt(dx * dx + dy * dy);
  }

  final List<Rider> _riders = [];
  final List<AlertEvent> _alerts = [];
  final List<RouteStop> _stops = [];
  double _totalDistanceKm = 320;
  FuelPlanResult? _lastPlan;
  RealRoute? _activeRoute;

  /// Navigasyon durumu: tek kaynak _navRequested (MapScreen simulasyonu
  /// bu istegi uygular; butonlar da ayni sistemi kullanir).
  bool get navigating => _navRequested;
  bool _routeLoading = false;
  String? _routeError;

  // Yer arama (Istanbul icinde) ve secilen yere rota.
  static const double _istMinLon = 27.95, _istMinLat = 40.80, _istMaxLon = 29.75, _istMaxLat = 41.45;
  List<RealRoute> _routeSegments = []; // Tum rota parcalari (baslangic->durak1->durak2->...->varis)
  int _currentSegmentIndex = 0; // Guncel navigasyon parcasi
  List<GeoPoint> _searchResults = [];
  bool _searchLoading = false;
  String? _searchError;
  bool _navRequested = false;
  bool _addingStopFromMap = false;
  final List<GeoPoint> _waypoints = []; // Aradaki duraklar (waypoints)

  // Grup kodu ozellikleri
  String? _groupCode; // Olusturulan grup kodu (orn: ABC123)
  bool _groupJoined = false; // Gruba katildi mi?

  String? get groupCode => _groupCode;
  bool get groupJoined => _groupJoined;

  /// 6 harfli rastgele grup kodu olusturur (orn: K7R2M9).
  String _generateCode() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final code = List.generate(6, (_) => chars[DateTime.now().millisecondsSinceEpoch % chars.length]).join();
    return code;
  }

  /// Yeni grup kodu olusturur ve bu grubun yoneticisi olarak isaretler.
  void createGroupCode() {
    _groupCode = _generateCode();
    _groupJoined = true;
    // Yoneticinin grubun parcalari olmasi icin rotasi olmali (zaten varsa koru).
    notifyListeners();
  }

  /// Verilen koda gruba katilir.
  Future<void> joinGroup(String code) async {
    final c = code.trim().toUpperCase();
    if (c.isEmpty || c.length != 6) {
      _searchError = 'Grup kodu 6 karakterli olmalidir.';
      notifyListeners();
      return;
    }
    // Demo surum: her 6 haneli kod kabul edilir, kullanici gruba katilir.
    _groupCode = c;
    _groupJoined = true;
    notifyListeners();
  }

  /// Grudan ayrilir.
  void leaveGroup() {
    _groupCode = null;
    _groupJoined = false;
    notifyListeners();
  }

  List<Rider> get riders => List.unmodifiable(_riders);
  List<AlertEvent> get alerts => List.unmodifiable(_alerts);
  List<RouteStop> get stops => List.unmodifiable(_stops);
  double get totalDistanceKm => _totalDistanceKm;
  FuelPlanResult? get lastPlan => _lastPlan;
  RealRoute? get activeRoute => _activeRoute;
  bool get routeLoading => _routeLoading;
  String? get routeError => _routeError;
  /// Guncel navigasyon parcasi (eski searchRoute uyumlulugu icin).
  RealRoute? get searchRoute => _routeSegments.isNotEmpty ? _routeSegments[_currentSegmentIndex] : null;
  /// Tum rota parcalari.
  List<RealRoute> get routeSegments => List.unmodifiable(_routeSegments);
  int get currentSegmentIndex => _currentSegmentIndex;
  int get segmentCount => _routeSegments.length;
  List<GeoPoint> get searchResults => List.unmodifiable(_searchResults);
  bool get searchLoading => _searchLoading;
  String? get searchError => _searchError;
  bool get navRequested => _navRequested;
  bool get addingStopFromMap => _addingStopFromMap;
  List<GeoPoint> get waypoints => List.unmodifiable(_waypoints);

  Rider get me => _riders.first;

  void _seed() {
    _riders.addAll([
      Rider(
        id: 'r1', name: 'Mustafa (Siz)', bikeModel: 'Honda CB125F',
        avgConsumptionPer100Km: 2.8, tankLiters: 13, currentFuelLiters: 9.5,
        latitude: 41.0082, longitude: 28.9784, status: RideStatus.normal,
        isAdmin: true, lastUpdate: DateTime.now(),
      ),
      Rider(
        id: 'r2', name: 'Ahmet', bikeModel: 'Yamaha MT-25',
        avgConsumptionPer100Km: 3.6, tankLiters: 14, currentFuelLiters: 6.0,
        latitude: 41.0122, longitude: 28.9760, status: RideStatus.normal,
        lastUpdate: DateTime.now(),
      ),
      Rider(
        id: 'r3', name: 'Elif', bikeModel: 'Bajaj Dominar 250',
        avgConsumptionPer100Km: 3.8, tankLiters: 13, currentFuelLiters: 4.2,
        latitude: 41.0150, longitude: 28.9710, status: RideStatus.lagging,
        lastUpdate: DateTime.now(),
      ),
      Rider(
        id: 'r4', name: 'Can', bikeModel: 'Kuba CG150',
        avgConsumptionPer100Km: 3.2, tankLiters: 12, currentFuelLiters: 7.0,
        latitude: 41.0200, longitude: 28.9650, status: RideStatus.normal,
        lastUpdate: DateTime.now(),
      ),
    ]);

    _stops.addAll([
      RouteStop(id: 's1', name: 'Baslangic - Kampus', type: StopType.start, distanceFromStartKm: 0),
      RouteStop(id: 's2', name: 'Mola Noktasi', type: StopType.rest, distanceFromStartKm: 120, note: 'Kisa mola'),
      RouteStop(id: 's3', name: 'Varis - Iznik', type: StopType.destination, distanceFromStartKm: 320),
    ]);

    _recalculatePlan();
  }

  Future<void> saveRiders() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonList = _riders.map((r) => {
      'id': r.id, 'name': r.name, 'bikeModel': r.bikeModel,
      'avgConsumptionPer100Km': r.avgConsumptionPer100Km, 'tankLiters': r.tankLiters,
      'currentFuelLiters': r.currentFuelLiters, 'latitude': r.latitude,
      'longitude': r.longitude, 'status': r.status.index, 'isAdmin': r.isAdmin,
    }).toList();
    await prefs.setString('riders', jsonEncode(jsonList));
  }

  Future<void> loadRiders() async {
    final prefs = await SharedPreferences.getInstance();
    final String? data = prefs.getString('riders');
    if (data == null) return;
    final List<dynamic> list = jsonDecode(data);
    _riders
      ..clear()
      ..addAll(list.map((e) => Rider(
        id: e['id'], name: e['name'], bikeModel: e['bikeModel'],
        avgConsumptionPer100Km: (e['avgConsumptionPer100Km'] as num).toDouble(),
        tankLiters: (e['tankLiters'] as num).toDouble(),
        currentFuelLiters: (e['currentFuelLiters'] as num).toDouble(),
        latitude: (e['latitude'] as num).toDouble(),
        longitude: (e['longitude'] as num).toDouble(),
        status: RideStatus.values[e['status'] as int],
        isAdmin: e['isAdmin'] as bool,
      )));
    _recalculatePlan();
  }

  void updateMyStatus(RideStatus status) {
    _setStatus(me.id, status, customMessage: _messageFor(status, me.name));
    saveRiders();
  }

  void _setStatus(String riderId, RideStatus status, {String? customMessage}) {
    final index = _riders.indexWhere((r) => r.id == riderId);
    if (index == -1) return;
    final rider = _riders[index];
    _riders[index] = rider.copyWith(status: status, lastUpdate: DateTime.now());
    _alerts.insert(
      0,
      AlertEvent(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        riderName: rider.name,
        status: status,
        time: DateTime.now(),
        message: customMessage ?? _messageFor(status, rider.name),
      ),
    );
    notifyListeners();
  }

  String _messageFor(RideStatus status, String name) {
    switch (status) {
      case RideStatus.normal: return '$name: Surus normale dondu.';
      case RideStatus.lagging: return '$name: Geride kaldim, beni bekleyin.';
      case RideStatus.stoppedAtLight: return '$name: Isikta takildim, yetisiyorum.';
      case RideStatus.lowFuel: return '$name: Yakitim azaliyor, en yakin durakta duralim.';
      case RideStatus.emergency: return '$name: ACIL DURUM! Yardim gerekiyor.';
    }
  }

  void simulateMemberUpdate() {
    final others = _riders.where((r) => r.id != me.id).toList();
    if (others.isEmpty) return;
    final rider = others[DateTime.now().second % others.length];
    final next = switch (rider.status) {
      RideStatus.normal => RideStatus.lagging,
      RideStatus.lagging => RideStatus.stoppedAtLight,
      RideStatus.stoppedAtLight => RideStatus.lowFuel,
      RideStatus.lowFuel => RideStatus.normal,
      RideStatus.emergency => RideStatus.normal,
    };
    _setStatus(rider.id, next);
    saveRiders();
  }

  void addOrUpdateRider(Rider rider) {
    final idx = _riders.indexWhere((r) => r.id == rider.id);
    if (idx == -1) {
      _riders.add(rider);
    } else {
      _riders[idx] = rider;
    }
    _recalculatePlan();
    saveRiders();
    notifyListeners();
  }

  void updateTotalDistance(double km) {
    _totalDistanceKm = km;
    _recalculatePlan();
    notifyListeners();
  }

  /// Geocode + gercek yol rotasi (OSRM) çeker ve grup uygular.
  /// Tum suruculer rotanin baslangic noktasina konumlanir.
  Future<void> fetchRoute(String originQuery, String destQuery) async {
    if (originQuery.trim().isEmpty || destQuery.trim().isEmpty) return;
    _routeLoading = true;
    _routeError = null;
    notifyListeners();
    try {
      final route = await RoutingService.routeBetween(originQuery.trim(), destQuery.trim());
      _activeRoute = route;
      _routeSegments = [route];
      _currentSegmentIndex = 0;
      _searchResults = [];
      _totalDistanceKm = route.distanceKm;

      // Surucu konumları degistirilmez; rota planlama icindir.
      _syncStopsWithRoute(route);
      _recalculatePlan();
      await saveRiders();
    } catch (e) {
      _routeError = 'Rota hesaplanamadi: $e';
    } finally {
      _routeLoading = false;
      notifyListeners();
    }
  }

  void _syncStopsWithRoute(RealRoute route) {
    _stops.removeWhere((s) => s.type == StopType.start || s.type == StopType.destination);
    _stops.insert(
      0,
      RouteStop(
        id: 's-start',
        name: 'Baslangic - ${route.origin.shortName}',
        type: StopType.start,
        distanceFromStartKm: 0,
      ),
    );
    _stops.add(RouteStop(
      id: 's-dest',
      name: 'Varis - ${route.destination.shortName}',
      type: StopType.destination,
      distanceFromStartKm: route.distanceKm,
    ));
    _stops.sort((a, b) => a.distanceFromStartKm.compareTo(b.distanceFromStartKm));
  }

  /// Istanbul sinirlari icinde yer arama (Nominatim, bounded).
  Future<void> searchPlace(String query) async {
    if (query.trim().isEmpty) return;
    _searchLoading = true;
    _searchError = null;
    _searchResults = [];
    notifyListeners();
    try {
      _searchResults = await RoutingService.search(
        query.trim(),
        minLon: _istMinLon,
        minLat: _istMinLat,
        maxLon: _istMaxLon,
        maxLat: _istMaxLat,
      );
      if (_searchResults.isEmpty) {
        _searchError = '"${query.trim()}" icin sonuc yok (Istanbul icinde aranir).';
      }
    } catch (e) {
      _searchError = 'Arama basarisiz: $e';
    } finally {
      _searchLoading = false;
      notifyListeners();
    }
  }

  /// Secilen konuma benim konumumdan gercek yol rotasi (OSRM).
  Future<void> chooseSearchResult(GeoPoint place) async {
    _searchLoading = true;
    _searchError = null;
    notifyListeners();
    try {
      final from = GeoPoint(
        query: 'baslangic',
        displayName: '${me.name} (ben)',
        lat: me.latitude,
        lon: me.longitude,
      );
      _routeSegments = [await RoutingService.fetchRoute(from, place)];
      _currentSegmentIndex = 0;
      _totalDistanceKm = _routeSegments.first.distanceKm;
      _searchResults = [];
    } catch (e) {
      _searchError = 'Rota hesaplanamadi: $e';
    } finally {
      _searchLoading = false;
      notifyListeners();
    }
  }

  /// Haritaya dokunarak secilen noktaya rota (ters geocode + OSRM).
  Future<void> selectMapDestination(LatLng point) async {
    _searchLoading = true;
    _searchError = null;
    _searchResults = [];
    notifyListeners();
    try {
      GeoPoint place;
      try {
        place = await RoutingService.reverseGeocode(point.latitude, point.longitude);
      } catch (_) {
        // Ters geocode basarisizsa koordinati ad olarak kullan.
        place = GeoPoint(
          query: 'secilen',
          displayName: '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
          lat: point.latitude,
          lon: point.longitude,
        );
      }
      final from = GeoPoint(
        query: 'baslangic',
        displayName: '${me.name} (ben)',
        lat: me.latitude,
        lon: me.longitude,
      );
      _routeSegments = [await RoutingService.fetchRoute(from, place)];
      _currentSegmentIndex = 0;
      _totalDistanceKm = _routeSegments.first.distanceKm;
    } catch (e) {
      _searchError = 'Hedefe rota hesaplanamadi: $e';
    } finally {
      _searchLoading = false;
      notifyListeners();
    }
  }

  void dismissSearchResults() {
    _searchResults = [];
    _searchError = null;
    notifyListeners();
  }

  void clearSearchRoute() {
    _routeSegments = [];
    _currentSegmentIndex = 0;
    _searchResults = [];
    _searchError = null;
    _navRequested = false;
    _addingStopFromMap = false;
    _waypoints.clear();
    notifyListeners();
  }

  /// Harita uzerinden durak ekleme modunu acar/kapat.
  void toggleAddStopFromMap() {
    _addingStopFromMap = !_addingStopFromMap;
    notifyListeners();
  }

  /// Haritadan secilen noktaya göre durak ekler ve rotayi parcalara ayirir
  /// (Ornek: Ankara -> Bursa parcasi, Bursa -> Istanbul parcasi).
  Future<void> addStopFromMap(LatLng point) async {
    final origin = _activeRoute?.origin;
    final destination = _activeRoute?.destination;
    if (origin == null || destination == null) return;

    // Secilen noktayi waypoint listesine ekle.
    _waypoints.add(GeoPoint(
      query: 'harita-durak',
      displayName: '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
      lat: point.latitude,
      lon: point.longitude,
    ));

    // Tum parcalari hesapla: origin -> wp1 -> wp2 -> ... -> destination
    final allPoints = <GeoPoint>[origin, ..._waypoints, destination];
    try {
      _routeSegments = await _buildRouteSegments(allPoints);
      _currentSegmentIndex = 0;
      _totalDistanceKm = _routeSegments.fold(0.0, (sum, r) => sum + r.distanceKm);
      _searchResults = [];

      // Duraklari RouteStop listesine ekle (yakit/mola plani icin).
      _buildStopsFromSegments();

      _recalculatePlan();
      await saveRiders();
    } catch (e) {
      _waypoints.removeLast();
      _searchError = 'Rota hesaplanamadi: $e';
    } finally {
      _addingStopFromMap = false;
      notifyListeners();
    }
  }

  /// Birden çok nokta icin rota parcalari olusturur: p0->p1, p1->p2, ..., pN-1->pN.
  Future<List<RealRoute>> _buildRouteSegments(List<GeoPoint> points) async {
    final segments = <RealRoute>[];
    for (var i = 0; i < points.length - 1; i++) {
      final segment = await RoutingService.fetchRoute(points[i], points[i + 1]);
      segments.add(segment);
    }
    return segments;
  }

  /// Rota parcalarina gore RouteStop listesi (baslangic, duraklar, varis) olusturur.
  void _buildStopsFromSegments() {
    _stops.removeWhere((s) => s.type == StopType.start || s.type == StopType.destination || s.type == StopType.rest);
    var cumulativeKm = 0.0;

    // Baslangic duragi
    _stops.add(RouteStop(
      id: 's-start',
      name: 'Baslangic - ${_routeSegments.first.origin.shortName}',
      type: StopType.start,
      distanceFromStartKm: 0,
    ));

    // Duraklar
    for (var i = 0; i < _waypoints.length; i++) {
      final wp = _waypoints[i];
      // Bu parcaya kadar olan kumulatif mesafe
      for (var j = 0; j <= i; j++) {
        cumulativeKm += _routeSegments[j].distanceKm;
      }
      _stops.add(RouteStop(
        id: 'stop-wp-${i}',
        name: 'Durak ${i + 1}',
        type: StopType.rest,
        distanceFromStartKm: cumulativeKm,
        note: '${wp.shortName} (${wp.lat.toStringAsFixed(4)}, ${wp.lon.toStringAsFixed(4)})',
      ));
    }

    // Varis duragi (tum parcalarin toplam mesafesi)
    _stops.add(RouteStop(
      id: 's-dest',
      name: 'Varis - ${_routeSegments.last.destination.shortName}',
      type: StopType.destination,
      distanceFromStartKm: _totalDistanceKm,
    ));
    _stops.sort((a, b) => a.distanceFromStartKm.compareTo(b.distanceFromStartKm));
  }

  /// Sehir ismiyle durak ekler (Nominatim ile arama). Ornek: 'Bursa'.
  Future<void> addStopByCityName(String cityName) async {
    final origin = _activeRoute?.origin;
    final destination = _activeRoute?.destination;
    if (origin == null || destination == null) return;

    // Sehri coz (cozme basarisizsa hata dondur).
    GeoPoint city;
    try {
      city = await RoutingService.geocode(cityName.trim());
    } catch (e) {
      _searchError = '"$cityName" konumu bulunamadi.';
      notifyListeners();
      return;
    }

    // Secilen noktayi waypoint listesine ekle.
    _waypoints.add(city);

    // Tum parcalari hesapla: origin -> wp1 -> wp2 -> ... -> destination
    final allPoints = <GeoPoint>[origin, ..._waypoints, destination];
    try {
      _routeSegments = await _buildRouteSegments(allPoints);
      _currentSegmentIndex = 0;
      _totalDistanceKm = _routeSegments.fold(0.0, (sum, r) => sum + r.distanceKm);
      _searchResults = [];

      // Duraklari RouteStop listesine ekle.
      _buildStopsFromSegments();

      _recalculatePlan();
      await saveRiders();
    } catch (e) {
      _waypoints.removeLast();
      _searchError = 'Rota hesaplanamadi: $e';
    } finally {
      notifyListeners();
    }
  }

  /// "Rota" sekmesi: planlanan rotayi (activeRoute) navigasyon hedefi yap
  /// ve simulasyonun baslamasini ist. MapScreen bunu uygular.
  void startPlanNavigation() {
    if (_activeRoute == null) return;
    _routeSegments = [_activeRoute!];
    _currentSegmentIndex = 0;
    _searchResults = [];
    _navRequested = true;
    _addingStopFromMap = false;
    notifyListeners();
  }

  void stopPlanNavigation() {
    if (!_navRequested) return;
    _navRequested = false;
    notifyListeners();
  }

  /// Bir sonraki rotaya gec (durak ulasildiginda cagirilir).
  bool goToNextSegment() {
    if (_currentSegmentIndex < _routeSegments.length - 1) {
      _currentSegmentIndex++;
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Haritadaki ▶ ile baslayan simülasyonu da istek olarak isaretle.
  void beginNav() {
    if (_navRequested) return;
    _navRequested = true;
    notifyListeners();
  }

  /// "Rota Ozeti" kartindaki butonlar: navRequested sistemine delege.
  void startNavigation() {
    if (_routeSegments.isEmpty) return;
    beginNav();
  }

  void stopNavigation() {
    stopPlanNavigation();
  }

  void addStop(RouteStop stop) {
    _stops.add(stop);
    _recalculatePlan();
    notifyListeners();
  }

  void removeStop(String id) {
    _stops.removeWhere((s) => s.id == id);
    _recalculatePlan();
    notifyListeners();
  }

  void recalculatePlan() {
    _recalculatePlan();
    notifyListeners();
  }

  void _recalculatePlan() {
    _lastPlan = RoutePlanner.plan(
      riders: _riders,
      totalDistanceKm: _totalDistanceKm,
      fixedStops: _stops,
      reserveRatio: 0.15,
    );
  }
}

// ==================== HOME SCREEN ====================
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // Uygulama acilista varsayilan gercek rotayi (Ankara -> Istanbul) yukle.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = context.read<AppState>();
      if (state.activeRoute == null && !state.routeLoading) {
        state.fetchRoute('Ankara', 'Istanbul');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      const GroupScreen(),
      const MapScreen(),
      RoutePlanScreen(onOpenMap: () => setState(() => _index = 1)),
      const AlertsScreen(),
    ];
    const titles = ['Grup Durumu', 'Konum & Navigasyon', 'Rota & Yakit Plani', 'Bildirimler'];

    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_index]),
        centerTitle: true,
        elevation: 0,
        actions: [
          if (_index == 0)
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () => context.read<AppState>().simulateMemberUpdate(),
            ),
          if (_index == 2)
            IconButton(
              icon: const Icon(Icons.calculate_outlined),
              onPressed: () => context.read<AppState>().recalculatePlan(),
            ),
        ],
      ),
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.group_outlined), selectedIcon: Icon(Icons.group), label: 'Grup'),
          NavigationDestination(icon: Icon(Icons.my_location_outlined), selectedIcon: Icon(Icons.my_location), label: 'Konum'),
          NavigationDestination(icon: Icon(Icons.route_outlined), selectedIcon: Icon(Icons.route), label: 'Rota'),
          NavigationDestination(icon: Icon(Icons.notifications_outlined), selectedIcon: Icon(Icons.notifications), label: 'Uyarilar'),
        ],
      ),
      floatingActionButton: _index == 0 ? const EmergencyFab() : null,
    );
  }
}

// ==================== EMERGENCY FAB ====================
class EmergencyFab extends StatelessWidget {
  const EmergencyFab({super.key});

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton.extended(
      backgroundColor: Colors.red.shade700,
      foregroundColor: Colors.white,
      onPressed: () => _showQuickActions(context),
      icon: const Icon(Icons.warning_amber_rounded),
      label: const Text('Durum Bildir'),
    );
  }

  void _showQuickActions(BuildContext context) {
    final state = context.read<AppState>();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          // Icerik kutudan buyukse tasmasin diye kaydirilabilir.
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Gruba durum bildir', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text('Tek dokunusla grubun tum uyelerine durumunu gonder.', style: Theme.of(ctx).textTheme.bodyMedium),
                const SizedBox(height: 16),
                _ActionTile(color: Colors.red, icon: Icons.emergency_share, title: 'Acil Durum', subtitle: 'Kaza / ariza / acil yardim', onTap: () { Navigator.pop(ctx); state.updateMyStatus(RideStatus.emergency); }),
                _ActionTile(color: Colors.orange, icon: Icons.local_gas_station, title: 'Yakitim Azaldi', subtitle: 'Benzin duragi gerekli', onTap: () { Navigator.pop(ctx); state.updateMyStatus(RideStatus.lowFuel); }),
                _ActionTile(color: Colors.amber.shade800, icon: Icons.traffic, title: 'Isikta Takildim', subtitle: 'Kisa gecikme bildir', onTap: () { Navigator.pop(ctx); state.updateMyStatus(RideStatus.stoppedAtLight); }),
                _ActionTile(color: Colors.blueGrey, icon: Icons.directions_bike, title: 'Geride Kaldim', subtitle: 'Grup beni beklesin', onTap: () { Navigator.pop(ctx); state.updateMyStatus(RideStatus.lagging); }),
                _ActionTile(color: Colors.green, icon: Icons.check_circle, title: 'Normale Dondum', subtitle: 'Sorun yok', onTap: () { Navigator.pop(ctx); state.updateMyStatus(RideStatus.normal); }),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({required this.color, required this.icon, required this.title, required this.subtitle, required this.onTap});
  final Color color;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(backgroundColor: color.withOpacity(0.15), child: Icon(icon, color: color)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 13, color: Colors.grey.shade700)),
      onTap: onTap,
    );
  }
}

// ==================== GROUP SCREEN ====================
class GroupScreen extends StatefulWidget {
  const GroupScreen({super.key});

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  final TextEditingController _joinCtrl = TextEditingController();

  @override
  void dispose() {
    _joinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final riders = state.riders;
    final hasCode = state.groupCode != null;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _InfoBanner(icon: Icons.info_outline, text: 'Demo surum: GPS/Firebase yerine ornek veriler kullanir.'),
        const SizedBox(height: 12),

        // --- Grup kodu karti ---
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(
                children: [
                  const Icon(Icons.group_add, color: Color(0xFF0F4C81)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Grup Kodu',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (hasCode) ...[
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Text(
                          state.groupCode!,
                          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, letterSpacing: 2),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.copy, size: 20),
                      tooltip: 'Kodu kopyala',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: state.groupCode!));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Grup kodu kopyalandi: ${state.groupCode}')),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: state.createGroupCode,
                        child: const Text('Yeni Kod Olustur'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: state.leaveGroup,
                        style: FilledButton.styleFrom(backgroundColor: Colors.red),
                        child: const Text('Gruptan Ayril'),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: state.createGroupCode,
                        icon: const Icon(Icons.add, size: 20),
                        label: const Text('Grup Olustur'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          _joinCtrl.clear();
                          showDialog<void>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Grupta Katil'),
                              content: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('6 haneli grup kodunu giriniz (orn: ABC123)'),
                                  const SizedBox(height: 12),
                                  TextField(
                                    controller: _joinCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Grup kodu',
                                      border: OutlineInputBorder(),
                                    ),
                                    maxLength: 6,
                                    textInputAction: TextInputAction.done,
                                  ),
                                ],
                              ),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Iptal')),
                                FilledButton(
                                  onPressed: () {
                                    final code = _joinCtrl.text.trim();
                                    if (code.isNotEmpty) {
                                      Navigator.pop(ctx);
                                      state.joinGroup(code);
                                    }
                                  },
                                  child: const Text('Katil'),
                                ),
                              ],
                            ),
                          );
                        },
                        icon: const Icon(Icons.login, size: 20),
                        label: const Text('Grupta Katil'),
                      ),
                    ),
                  ],
                ),
                if (state.searchError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    state.searchError!,
                    style: TextStyle(color: Colors.red.shade700, fontSize: 12),
                  ),
                ],
              ],
            ]),
          ),
        ),
        const SizedBox(height: 16),

        Row(
          children: [
            Expanded(child: _SummaryCard(label: 'Uye', value: '${riders.length}', icon: Icons.group)),
            const SizedBox(width: 8),
            Expanded(child: _SummaryCard(label: 'Acil', value: '${riders.where((r) => r.status == RideStatus.emergency).length}', icon: Icons.emergency, color: Colors.red)),
            const SizedBox(width: 8),
            Expanded(child: _SummaryCard(label: 'Dusuk Yakit', value: '${riders.where((r) => r.status == RideStatus.lowFuel).length}', icon: Icons.local_gas_station, color: Colors.orange)),
          ],
        ),
        const SizedBox(height: 16),
        Text('Grup Uyeleri', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        for (final r in riders) _RiderCard(rider: r),
        const SizedBox(height: 80),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.label, required this.value, required this.icon, this.color});
  final String label;
  final String value;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          Icon(icon, color: c),
          const SizedBox(height: 4),
          Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ]),
      ),
    );
  }
}

class _RiderCard extends StatelessWidget {
  const _RiderCard({required this.rider});
  final Rider rider;

  Color _statusColor(RideStatus s) => switch (s) {
        RideStatus.normal => Colors.green,
        RideStatus.lagging => Colors.blueGrey,
        RideStatus.stoppedAtLight => Colors.amber.shade800,
        RideStatus.lowFuel => Colors.orange,
        RideStatus.emergency => Colors.red,
      };

  IconData _statusIcon(RideStatus s) => switch (s) {
        RideStatus.normal => Icons.check_circle,
        RideStatus.lagging => Icons.directions_bike,
        RideStatus.stoppedAtLight => Icons.traffic,
        RideStatus.lowFuel => Icons.local_gas_station,
        RideStatus.emergency => Icons.emergency,
      };

  @override
  Widget build(BuildContext context) {
    final color = _statusColor(rider.status);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(backgroundColor: color.withOpacity(0.15), child: Icon(_statusIcon(rider.status), color: color)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rider.name + (rider.isAdmin ? ' (Yonetici)' : ''), style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(rider.bikeModel, style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
              child: Text(rider.status.label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
            ),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 6, children: [
            _chip(Icons.local_gas_station, '${rider.currentFuelLiters.toStringAsFixed(1)} / ${rider.tankLiters.toStringAsFixed(0)} L'),
            _chip(Icons.speed, '${rider.avgConsumptionPer100Km.toStringAsFixed(1)} L/100km'),
            _chip(Icons.route, 'Menzil: ${rider.rangeKm.toStringAsFixed(0)} km'),
            _chip(Icons.place, '${rider.latitude.toStringAsFixed(4)}, ${rider.longitude.toStringAsFixed(4)}'),
          ]),
        ]),
      ),
    );
  }

  Widget _chip(IconData icon, String text) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 14, color: Colors.grey.shade700),
      const SizedBox(width: 4),
      Text(text, style: const TextStyle(fontSize: 12)),
    ]);
  }
}

// ==================== MAP SCREEN ====================
class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  LatLng? _myLocation;
  final MapController _mapController = MapController();
  bool _navigating = false;
  int _waypointIndex = 0;
  int _currentSegment = 0; // Hangi kismdayiz (0 = ilk kesit)
  double _distanceToNext = 0;
  Timer? _timer;
  RealRoute? _fittedSearchRoute;
  bool _navSyncPending = false;
  bool _autoNavStarted = false;
  final TextEditingController _searchCtrl = TextEditingController();

  static const List<LatLng> _demoRoute = [
    LatLng(41.0082, 28.9784),
    LatLng(41.0105, 28.9795),
    LatLng(41.0128, 28.9810),
    LatLng(41.0150, 28.9790),
    LatLng(41.0172, 28.9805),
    LatLng(41.0190, 28.9820),
  ];

  @override
  void initState() {
    super.initState();
    final rider = context.read<AppState>().me;
    final startRoute = _navPoints();
    _myLocation = startRoute.isNotEmpty ? startRoute.first : LatLng(rider.latitude, rider.longitude);
  }


  @override
  void dispose() {
    _timer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  static String _fmtMinutes(double minutes) {
    final total = minutes.round();
    final h = total ~/ 60;
    final m = total % 60;
    return h > 0 ? '$h sa $m dk' : '$m dk';
  }

  /// Navigasyon simülasyonunda kullanilan nokta listesi: guncel segmentin polylinesi.
  List<LatLng> _navPoints() {
    final st = context.read<AppState>();
    if (st.routeSegments.isEmpty) return _demoRoute;
    final route = st.routeSegments[st.currentSegmentIndex].polyline;
    if (route == null || route.length < 2) return _demoRoute;
    return route;
  }

  double _distance(LatLng a, LatLng b) {
    const latFactor = 111000.0;
    final lngFactor = 111000.0 * cos(a.latitude * pi / 180);
    final dx = (b.longitude - a.longitude) * lngFactor;
    final dy = (b.latitude - a.latitude) * latFactor;
    return sqrt(dx * dx + dy * dy);
  }

  /// Tum rota parcalarinin polyline'larini birlesik liste olarak dondurur.
  List<LatLng> _fullRoutePolyline() {
    return <LatLng>[
      for (final seg in context.read<AppState>().routeSegments) ...seg.polyline,
    ];
  }

  /// Polyline uzerinden baslangictan [meters] metre ilerdeki noktayi bulur
  /// (benzin istasyonu duraklarini haritaya yerlestirmek icin).
  LatLng _pointAtDistance(List<LatLng> polyline, double meters) {
    if (polyline.isEmpty) return const LatLng(41.0082, 28.9784);
    double accumulated = 0;
    for (var i = 0; i < polyline.length - 1; i++) {
      final segment = _distance(polyline[i], polyline[i + 1]);
      if (accumulated + segment >= meters && segment > 0) {
        final frac = (meters - accumulated) / segment;
        return LatLng(
          polyline[i].latitude + (polyline[i + 1].latitude - polyline[i].latitude) * frac,
          polyline[i].longitude + (polyline[i + 1].longitude - polyline[i].longitude) * frac,
        );
      }
      accumulated += segment;
    }
    return polyline.last;
  }

  void _updateDistance() {
    final nav = _navPoints();
    if (_myLocation == null || _waypointIndex >= nav.length) {
      _distanceToNext = 0;
      return;
    }
    _distanceToNext = _distance(_myLocation!, nav[_waypointIndex]);
  }

  void _startNavigation() {
    final rider = context.read<AppState>().me;
    final nav = _navPoints();
    _myLocation = nav.isNotEmpty ? nav.first : LatLng(rider.latitude, rider.longitude);
    setState(() {
      _navigating = true;
      _waypointIndex = 0;
      _currentSegment = 0;
    });
    _updateDistance();
    _startTimer();
  }

  void _startTimer() {
    // Yaklasik 100 km/h = 27.8 m/s. Timer her 250 ms'de ~7 m ilerler.
    const double speedKmh = 100;
    const double speedMs = speedKmh / 3.6;
    const int tickMs = 250;
    const double metersPerTick = speedMs * (tickMs / 1000);

    _timer = Timer.periodic(Duration(milliseconds: tickMs), (_) {
      if (!_navigating || !mounted) return;
      final nav = _navPoints();
      if (_waypointIndex >= nav.length - 1) {
        // Parca bitti: bir sonraki segmente gec veya navigasyonu bitir.
        final st = context.read<AppState>();
        if (st.currentSegmentIndex < st.routeSegments.length - 1) {
          st.goToNextSegment();
          setState(() {
            _currentSegment = st.currentSegmentIndex;
            _waypointIndex = 0;
          });
          _updateDistance();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Kesit ${_currentSegment + 1}/${st.routeSegments.length} basliyor...'),
              duration: const Duration(seconds: 3),
            ),
          );
          return;
        }
        setState(() => _navigating = false);
        // Tum parcalar bitti: istegi temizle.
        context.read<AppState>().stopPlanNavigation();
        return;
      }
      setState(() {
        final current = _myLocation!;
        final next = nav[_waypointIndex + 1];
        final dist = _distance(current, next);

        // Yaklas 15 m yaklastiginda bir sonraki noktaya gec.
        if (dist <= 15) {
          _waypointIndex++;
          _updateDistance();
          return;
        }

        // Ilerleme miktari: ortalama 7 m (250 ms'de 100 km/h).
        final frac = metersPerTick / dist;
        final moveFrac = frac.clamp(0.0, 1.0);
        _myLocation = LatLng(
          current.latitude + (next.latitude - current.latitude) * moveFrac,
          current.longitude + (next.longitude - current.longitude) * moveFrac,
        );
        _updateDistance();
        _mapController.move(_myLocation!, 15);
      });
    });
  }

  void _stopNavigation() {
    _timer?.cancel();
    final rider = context.read<AppState>().me;
    setState(() {
      _navigating = false;
      _waypointIndex = 0;
      _currentSegment = 0;
      _myLocation = LatLng(rider.latitude, rider.longitude);
    });
    _updateDistance();
    _mapController.move(_myLocation!, 15);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final me = state.riders.isEmpty ? null : state.riders.first;
    final realRoute = state.activeRoute;

    final myPos = (_navigating && _myLocation != null)
        ? _myLocation!
        : (me != null ? LatLng(me.latitude, me.longitude) : const LatLng(41.0082, 28.9784));

    final searchRoute = state.searchRoute;
    if (searchRoute == null) _autoNavStarted = false;

    // "Rota" sekmesinden gelen baslat/durdur isteklerini simule et.
    final navWanted = state.navRequested;
    if (navWanted != _navigating && !_navSyncPending) {
      _navSyncPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _navSyncPending = false;
        if (!mounted) return;
        if (navWanted && !_navigating) {
          _startNavigation();
        } else if (!navWanted && _navigating) {
          _stopNavigation();
        }
      });
    }

    // Arama rotasi kurulunca kamerayi hedefe sigdir.
    // Rota secildigi anda navigasyonu otomatik baslat (Rota ekranindan "Rotayi Baslat" gelince).
    if (searchRoute != null && !_navigating && !_autoNavStarted) {
      _autoNavStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_navigating) _startNavigation();
      });
    }

    if (searchRoute != null && _fittedSearchRoute != searchRoute) {
      _fittedSearchRoute = searchRoute;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || searchRoute.polyline.length < 2) return;
        _mapController.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds(searchRoute.polyline.first, searchRoute.polyline.last),
          padding: const EdgeInsets.all(64),
        ));
      });
    }

    // Tum rota parcalari haritada cizilir.
    final searchPolylines = state.routeSegments.isEmpty
        ? <Polyline>[]
        : state.routeSegments
            .map((seg) => Polyline(
                  points: seg.polyline,
                  color: Colors.deepOrange,
                  strokeWidth: 5,
                ))
            .toList();

    final markers = <Marker>[
      Marker(
        point: myPos,
        width: 44,
        height: 44,
        child: const Icon(Icons.person_pin_circle, color: Color(0xFF0F4C81), size: 32),
      ),
      if (realRoute != null) ...[
        Marker(
          point: realRoute.origin.latLng,
          width: 32,
          height: 32,
          child: const Icon(Icons.flag, color: Colors.green, size: 26),
        ),
        Marker(
          point: realRoute.destination.latLng,
          width: 32,
          height: 32,
          child: const Icon(Icons.location_on, color: Colors.red, size: 26),
        ),
        for (final r in state.riders)
          Marker(
            point: LatLng(r.latitude, r.longitude),
            width: 26,
            height: 26,
            child: Icon(Icons.motorcycle, color: Colors.deepOrange.shade700, size: 20),
          ),
      ] else
        for (int i = 0; i < _demoRoute.length; i++)
          Marker(
            point: _demoRoute[i],
            width: 28,
            height: 28,
            child: Icon(
              i == _waypointIndex ? Icons.navigation : Icons.circle,
              color: i == _waypointIndex ? Colors.orange : Colors.grey,
              size: 20,
            ),
          ),
      if (searchRoute != null)
        Marker(
          point: searchRoute.destination.latLng,
          width: 34,
          height: 34,
          child: const Icon(Icons.location_on, color: Colors.deepPurple, size: 28),
        ),
      // Benzin istasyonu simgeleri (rota uzerinden konumlandirilir)
      if (state.routeSegments.isNotEmpty) ...[
        for (final stop in state.stops.where((s) => s.type == StopType.fuel))
          Marker(
            point: _pointAtDistance(
              _fullRoutePolyline(),
              stop.distanceFromStartKm * 1000,
            ),
            width: 30,
            height: 30,
            child: const Icon(Icons.local_gas_station, color: Colors.orange, size: 24),
          ),
      ],
    ];

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: myPos,
              initialZoom: 12,
              // Hedef secimi: haritaya UZUN BAS. (Normal dokunus rota
              // acar ve kart "kapatilamiyor" hissi veriyordu.)
              // Eger "Haritadan Durak Ekle" modu aktifse, tiklanan nokta
              // rotaya durak olarak eklenir.
              onLongPress: (tapPosition, latLng) {
                final state = context.read<AppState>();
                if (state.addingStopFromMap) {
                  state.addStopFromMap(latLng);
                } else {
                  state.selectMapDestination(latLng);
                }
              },
            ),
            children: [
              TileLayer(
                // Kaynak MapConfig'ten: MapTiler anahtari varsa MapTiler,
                // yoksa OpenStreetMap.
                urlTemplate: MapConfig.tileUrl,
                subdomains: const ['a', 'b', 'c', 'd'],
                userAgentPackageName: 'kervan.motor-koordinasyon',
                // z10-14 yerel (cevrimdisi); z15+ (sokak isimleri, ince detay)
                // MapTiler'dan anlik gelir. Once yerel 'maps' yuklenir,
                // eksik olan agdan tamamlanir.
                tileProvider: localTileProvider,
              ),
              PolylineLayer(polylines: searchPolylines),
              MarkerLayer(markers: markers),
            ],
          ),

          // --- Arama cubugu ---
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (v) => context.read<AppState>().searchPlace(v),
                        decoration: const InputDecoration(
                          hintText: "Yer ara; hedef secmek icin haritaya uzun bas (orn: Taksim)",
                          isDense: true,
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: state.searchLoading
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.search),
                      onPressed: () => context.read<AppState>().searchPlace(_searchCtrl.text),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // --- Arama sonuclari / hata ---
          if (state.searchResults.isNotEmpty || state.searchError != null)
            Positioned(
              top: 72,
              left: 12,
              right: 12,
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(12),
                child: state.searchError != null && state.searchResults.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(state.searchError!, style: TextStyle(color: Colors.red.shade700, fontSize: 13)),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 20),
                              onPressed: () => context.read<AppState>().dismissSearchResults(),
                            ),
                          ],
                        ),
                      )
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 280),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text('Sonuclar', style: Theme.of(context).textTheme.labelMedium),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.close, size: 20),
                                    tooltip: 'Listeyi kapat',
                                    onPressed: () => context.read<AppState>().dismissSearchResults(),
                                  ),
                                ],
                              ),
                              for (final place in state.searchResults)
                                ListTile(
                                  dense: true,
                                  leading: const Icon(Icons.place, color: Colors.deepPurple),
                                  title: Text(place.shortName, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: Text(
                                    place.displayName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  onTap: () => context.read<AppState>().chooseSearchResult(place),
                                ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),

          // --- Secilen hedefin bilgi karti ---
          if (searchRoute != null)
            Positioned(
              top: 72,
              left: 12,
              right: 12,
              child: Material(
                elevation: 3,
                borderRadius: BorderRadius.circular(12),
                color: Colors.deepOrange.shade50,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.flag, color: Colors.deepPurple),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Hedef: ${searchRoute.destination.shortName}',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              '${searchRoute.distanceKm.toStringAsFixed(1)} km • ${_fmtMinutes(searchRoute.durationMinutes)}',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'Rotayi kapat',
                        onPressed: () {
                          if (_navigating) _stopNavigation();
                          context.read<AppState>().clearSearchRoute();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // --- Atif (OSM/CARTO lisans gerekliligi) ---
          Positioned(
            left: 8,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              color: Colors.white70,
              child: Text(
                MapConfig.attribution,
                style: const TextStyle(fontSize: 10),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton(
            heroTag: 'nav_btn',
            backgroundColor: _navigating ? Colors.red : const Color(0xFF0F4C81),
            onPressed: () {
              if (_navigating) {
                context.read<AppState>().stopPlanNavigation();
                _stopNavigation();
              } else if (context.read<AppState>().searchRoute == null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Once bir hedef sec: bir yer ara veya haritaya uzun bas.')),
                );
              } else {
                context.read<AppState>().beginNav();
                _startNavigation();
              }
            },
            child: Icon(_navigating ? Icons.stop : Icons.play_arrow),
            tooltip: _navigating ? 'Durdur' : 'Baslat',
          ),
          const SizedBox(height: 12),
          if (_navigating)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 8)],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    'Toplam: ${state.searchRoute?.distanceKm.toStringAsFixed(0)} km',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Kesit: ${_currentSegment + 1}/${state.waypoints.length + 1}',
                    style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.primary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Kalan: ${_distanceToNext.toStringAsFixed(0)} m',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Ara nokta ${_waypointIndex + 1}/${_navPoints().length}',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ==================== ROUTE SCREEN ====================
class RoutePlanScreen extends StatefulWidget {
  const RoutePlanScreen({super.key, this.onOpenMap});

  /// "Rotayi Baslat" basilinca Konum sekmesine gecmek icin cagrilir.
  final VoidCallback? onOpenMap;

  @override
  State<RoutePlanScreen> createState() => _RoutePlanScreenState();
}

class _RoutePlanScreenState extends State<RoutePlanScreen> {
  final TextEditingController _originCtrl = TextEditingController(text: 'Ankara');
  final TextEditingController _destCtrl = TextEditingController(text: 'Istanbul');

  @override
  void dispose() {
    _originCtrl.dispose();
    _destCtrl.dispose();
    super.dispose();
  }

  static String _fmtDuration(double minutes) {
    final total = minutes.round();
    final h = total ~/ 60;
    final m = total % 60;
    return h > 0 ? '$h sa $m dk' : '$m dk';
  }

  void _calculate() {
    context.read<AppState>().fetchRoute(_originCtrl.text, _destCtrl.text);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final plan = state.lastPlan;
    final route = state.activeRoute;
    final stops = [...state.stops]..sort((a, b) => a.distanceFromStartKm.compareTo(b.distanceFromStartKm));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // --- Gercek yol rotasi (OSRM) ---
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.public, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Gercek Yol Rotasi (OSRM)',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                ),
              ]),
              const SizedBox(height: 4),
              Text(
                'Rota gercek yollari takip eder; mesafe ve sure OpenStreetMap uzerinden hesaplanir.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _originCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Baslangic',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _destCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Varis',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: state.routeLoading ? null : _calculate,
                  icon: state.routeLoading
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.alt_route),
                  label: Text(state.routeLoading ? 'Hesaplaniyor...' : 'Rotayi Hesapla'),
                ),
              ),
              if (state.routeError != null) ...[
                const SizedBox(height: 8),
                Text(state.routeError!, style: TextStyle(color: Colors.red.shade700, fontSize: 13)),
              ],
              if (route != null) ...[
                const Divider(height: 24),
                Text(
                  '${route.origin.shortName} → ${route.destination.shortName}',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  '${route.distanceKm.toStringAsFixed(0)} km  •  ${route.durationMinutes.toStringAsFixed(0)} dk (${_fmtDuration(route.durationMinutes)})',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'Kaynak: OpenStreetMap / OSRM — gercek yol egrisi "Konum" sekmesinde gosterilir.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: state.navRequested
                      ? FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.red.shade700,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: state.stopPlanNavigation,
                          icon: const Icon(Icons.stop),
                          label: const Text('Rotayi Durdur'),
                        )
                      : FilledButton.icon(
                          onPressed: () {
                            state.startPlanNavigation();
                            widget.onOpenMap?.call();
                          },
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Rotayi Baslat'),
                        ),
                ),
              ],
            ]),
          ),
        ),
        const SizedBox(height: 12),

        // --- Her surucu icin varis mesafesi (km + dk) ---
        Text('Varis Mesafeleri — ${state.riders.length} surucu',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (route == null)
          const _InfoBanner(
            icon: Icons.hourglass_top,
            text: 'Rota hesaplaninca her surucunun varisa mesafesi (km) ve tahmini suresi (dk) burada listelenir.',
          )
        else ...[
          for (final r in state.riders)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.motorcycle)),
                title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(r.bikeModel),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${route.distanceKm.toStringAsFixed(0)} km',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    Text('${route.durationMinutes.toStringAsFixed(0)} dk',
                        style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              'Hepsi ayni baslangic noktasindan ayni rotayi kullandigi icin mesafeler esittir.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
        const SizedBox(height: 8),

        const _InfoBanner(icon: Icons.route, text: 'Yakit duraklari, en dusuk menzilli surucu gore %15 rezerv payiyla hesaplanir.'),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Rota Ozeti', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text('Toplam mesafe: ${state.totalDistanceKm.toStringAsFixed(0)} km'),
              if (plan != null) ...[
                const SizedBox(height: 6),
                Text('Kritik surucu: ${plan.limitingRider.name} (${plan.limitingRider.bikeModel})'),
                Text('Tahmini menzil: ${plan.limitingRider.rangeKm.toStringAsFixed(0)} km'),
                Text('Guvenli menzil (%15 rezerv): ${plan.safeRangeKm.toStringAsFixed(0)} km'),
              ],
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.tonal(onPressed: () => _editDistance(context, state), child: const Text('Mesafeyi Duzenle')),
                FilledButton.tonal(onPressed: () => state.recalculatePlan(), child: const Text('Yeniden Hesapla')),
                if (state.searchRoute != null && !state.navigating)
                  FilledButton(
                    onPressed: state.startNavigation,
                    child: const Text('Rotayi Baslat'),
                  ),
                if (state.searchRoute != null && state.navigating)
                  FilledButton(
                    onPressed: state.stopNavigation,
                    child: const Text('Rotayi Durdur'),
                    style: FilledButton.styleFrom(backgroundColor: Colors.red),
                  ),
                if (state.searchRoute == null)
                  FilledButton.tonal(
                    onPressed: null,
                    child: const Text('Hedef Secin'),
                  ),
              ]),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Onerilen Duraklar',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: state.toggleAddStopFromMap,
                  icon: Icon(
                    state.addingStopFromMap ? Icons.location_searching : Icons.add_location_alt_outlined,
                    size: 20,
                    color: state.addingStopFromMap ? Colors.red : null,
                  ),
                  label: Text(
                    state.addingStopFromMap ? 'Harita Modu: Aktif' : 'Haritadan Durak Ekle',
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: state.addingStopFromMap ? Colors.red.shade50 : null,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _addCityStopDialog(context, state),
                  icon: const Icon(Icons.search, size: 20),
                  label: const Text('Sehir ile Durak Ekle'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final stop in stops)
          _StopCard(stop: stop, onDelete: () => state.removeStop(stop.id)),
        if (plan != null) ...[
          const SizedBox(height: 12),
          Text('Plan Notlari', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          for (final note in plan.notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('- '),
                Expanded(child: Text(note)),
              ]),
            ),
        ],
      ],
    );
  }

  void _editDistance(BuildContext context, AppState state) {
    final controller = TextEditingController(text: state.totalDistanceKm.toStringAsFixed(0));
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Toplam Rota Mesafesi (km)'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Mesafe (km)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Iptal')),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(controller.text.replaceAll(',', '.'));
              if (v != null && v > 0) {
                state.updateTotalDistance(v);
                Navigator.pop(ctx);
              }
            },
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );
  }

  /// Rotaya kullanici duragi ekler (isim + baslangictan mesafe).
  void _addStopDialog(BuildContext context, AppState state) {
    final nameCtrl = TextEditingController();
    final kmCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rotaya Durak Ekle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Durak adi (orn: Mola - Izmit)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: kmCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Mesafe (km, baslangictan)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Iptal')),
          FilledButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              final km = double.tryParse(kmCtrl.text.replaceAll(',', '.'));
              if (name.isEmpty || km == null || km <= 0) return;
              state.addStop(RouteStop(
                id: 'stop-${DateTime.now().millisecondsSinceEpoch}',
                name: name,
                type: StopType.rest,
                distanceFromStartKm: km,
                note: 'Kullanici eklentisi',
              ));
              Navigator.pop(ctx);
            },
            child: const Text('Ekle'),
          ),
        ],
      ),
    );
  }

  /// Sehir ismiyle durak ekleme dialogu (orn: Bursa).
  void _addCityStopDialog(BuildContext context, AppState state) {
    final ctrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sehir ile Durak Ekle'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Gideceginiz sehir ismini yazin (orn: Bursa, Izmit, Bolu)'),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(labelText: 'Sehir adi'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Iptal')),
          FilledButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(ctx);
              await state.addStopByCityName(name);
            },
            child: const Text('Ekle'),
          ),
        ],
      ),
    );
  }
}

class _StopCard extends StatelessWidget {
  const _StopCard({required this.stop, this.onDelete});
  final RouteStop stop;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = switch (stop.type) {
      StopType.start => (Icons.flag, Colors.green, 'Baslangic'),
      StopType.fuel => (Icons.local_gas_station, Colors.orange, 'Yakit'),
      StopType.rest => (Icons.coffee, Colors.blue, 'Mola'),
      StopType.destination => (Icons.location_on, Colors.red, 'Varis'),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(backgroundColor: color.withOpacity(0.15), child: Icon(icon, color: color)),
        title: Text(stop.name),
        subtitle: Text('$label - ${stop.distanceFromStartKm.toStringAsFixed(0)}. km${stop.note.isNotEmpty ? ' - ${stop.note}' : ''}'),
        trailing: onDelete == null
            ? null
            : IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Duragi sil',
                onPressed: onDelete,
              ),
      ),
    );
  }
}

// ==================== ALERTS SCREEN ====================
class AlertsScreen extends StatelessWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final alerts = context.watch<AppState>().alerts;
    if (alerts.isEmpty) {
      return const Center(child: Padding(
        padding: EdgeInsets.all(24),
        child: Text('Henuz bildirim yok. "Durum Bildir" ile test edebilirsin.', textAlign: TextAlign.center),
      ));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: alerts.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final a = alerts[i];
        final color = _color(a.status);
        return Card(
          child: ListTile(
            leading: CircleAvatar(backgroundColor: color.withOpacity(0.15), child: Icon(_icon(a.status), color: color)),
            title: Text(a.message),
            subtitle: Text('${a.riderName} - ${_fmt(a.time)}'),
          ),
        );
      },
    );
  }

  static String _fmt(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  static Color _color(RideStatus s) => switch (s) {
        RideStatus.normal => Colors.green,
        RideStatus.lagging => Colors.blueGrey,
        RideStatus.stoppedAtLight => Colors.amber.shade800,
        RideStatus.lowFuel => Colors.orange,
        RideStatus.emergency => Colors.red,
      };

  static IconData _icon(RideStatus s) => switch (s) {
        RideStatus.normal => Icons.check_circle,
        RideStatus.lagging => Icons.directions_bike,
        RideStatus.stoppedAtLight => Icons.traffic,
        RideStatus.lowFuel => Icons.local_gas_station,
        RideStatus.emergency => Icons.emergency,
      };
}





