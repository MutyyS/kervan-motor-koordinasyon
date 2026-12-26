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
  final double avgConsumptionPer100Km; // L / 100 km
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
