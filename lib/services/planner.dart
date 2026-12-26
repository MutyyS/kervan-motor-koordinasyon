import '../models/models.dart';

class FuelPlanResult {
  FuelPlanResult({
    required this.limitingRider,
    required this.safeRangeKm,
    required this.suggestedStops,
    required this.notes,
  });

  final Rider limitingRider;
  final double safeRangeKm; // conservative range to plan stops
  final List<RouteStop> suggestedStops;
  final List<String> notes;
}

class RoutePlanner {
  /// Plans fuel stops using the rider with the smallest usable range.
  /// [reserveRatio] keeps a safety buffer (e.g. 0.15 = 15% reserve).
  static FuelPlanResult plan({
    required List<Rider> riders,
    required double totalDistanceKm,
    required List<RouteStop> fixedStops,
    double reserveRatio = 0.15,
  }) {
    if (riders.isEmpty) {
      throw ArgumentError('En az bir surucu gerekli.');
    }

    // Limiting rider = smallest current range (most likely to run out first).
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
      notes.add('Uyari: Guvenli menzil hesaplanamadi. Yakit/tuketim bilgilerini kontrol edin.');
      return FuelPlanResult(
        limitingRider: limiting,
        safeRangeKm: 0,
        suggestedStops: planned..sort((a, b) => a.distanceFromStartKm.compareTo(b.distanceFromStartKm)),
        notes: notes,
      );
    }

    // Add fuel stops every safeRangeKm until destination is covered.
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
