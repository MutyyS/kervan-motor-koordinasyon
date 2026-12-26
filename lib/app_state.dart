import 'package:flutter/foundation.dart';
import 'models/models.dart';
import 'services/planner.dart';

class AppState extends ChangeNotifier {
  AppState() {
    _seed();
  }

  final List<Rider> _riders = [];
  final List<AlertEvent> _alerts = [];
  final List<RouteStop> _stops = [];
  double _totalDistanceKm = 320;
  FuelPlanResult? _lastPlan;

  List<Rider> get riders => List.unmodifiable(_riders);
  List<AlertEvent> get alerts => List.unmodifiable(_alerts);
  List<RouteStop> get stops => List.unmodifiable(_stops);
  double get totalDistanceKm => _totalDistanceKm;
  FuelPlanResult? get lastPlan => _lastPlan;

  Rider get me => _riders.first;

  void _seed() {
    _riders.addAll([
      Rider(
        id: 'r1',
        name: 'Mustafa (Ben)',
        bikeModel: 'Honda CB125F',
        avgConsumptionPer100Km: 2.8,
        tankLiters: 13,
        currentFuelLiters: 9.5,
        latitude: 41.0082,
        longitude: 28.9784,
        status: RideStatus.normal,
        isAdmin: true,
        lastUpdate: DateTime.now(),
      ),
      Rider(
        id: 'r2',
        name: 'Ahmet',
        bikeModel: 'Yamaha MT-25',
        avgConsumptionPer100Km: 3.6,
        tankLiters: 14,
        currentFuelLiters: 6.0,
        latitude: 41.0122,
        longitude: 28.9760,
        status: RideStatus.normal,
        lastUpdate: DateTime.now(),
      ),
      Rider(
        id: 'r3',
        name: 'Elif',
        bikeModel: 'Bajaj Dominar 250',
        avgConsumptionPer100Km: 3.8,
        tankLiters: 13,
        currentFuelLiters: 4.2,
        latitude: 41.0150,
        longitude: 28.9710,
        status: RideStatus.lagging,
        lastUpdate: DateTime.now(),
      ),
      Rider(
        id: 'r4',
        name: 'Can',
        bikeModel: 'Kuba CG150',
        avgConsumptionPer100Km: 3.2,
        tankLiters: 12,
        currentFuelLiters: 7.0,
        latitude: 41.0200,
        longitude: 28.9650,
        status: RideStatus.normal,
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

  void updateMyStatus(RideStatus status) {
    _setStatus(me.id, status, customMessage: _messageFor(status, me.name));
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
      case RideStatus.normal:
        return '$name: Surus normale dondu.';
      case RideStatus.lagging:
        return '$name: Geride kaldim, beni bekleyin.';
      case RideStatus.stoppedAtLight:
        return '$name: Isikta takildim, yetisiyorum.';
      case RideStatus.lowFuel:
        return '$name: Yakitim azaliyor, en yakin durakta duralim.';
      case RideStatus.emergency:
        return '$name: ACIL DURUM! Yardim gerekiyor.';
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
  }

  void addOrUpdateRider(Rider rider) {
    final idx = _riders.indexWhere((r) => r.id == rider.id);
    if (idx == -1) {
      _riders.add(rider);
    } else {
      _riders[idx] = rider;
    }
    _recalculatePlan();
    notifyListeners();
  }

  void updateTotalDistance(double km) {
    _totalDistanceKm = km;
    _recalculatePlan();
    notifyListeners();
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
