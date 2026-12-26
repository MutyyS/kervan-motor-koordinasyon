/// Harita kaynagi ayarlari.
///
/// MapTiler kullanmak icin:
/// 1. https://cloud.maptiler.com adresinden ucretsiz hesap ac
/// 2. Keys sayfasindan API anahtarini al
/// 3. Asagidaki [maptilerApiKey] alanimiza yapistir
///
/// Ucretsiz plan: ayda 100k API istegi (256px raster tile = 1 istek).
/// Kota dolunca servis sonraki ayaga kadar duraklar (fazla ucret yok).
/// Anahtar bos birakilirsa OpenStreetMap + CartoDB kullanilmaya devam eder.
class MapConfig {
  MapConfig._();

  /// ==== MapTiler API anahtari (ortam degiskeni ile: --dart-define=MAPTILER_API_KEY=...) ====
  static const String maptilerApiKey = String.fromEnvironment('MAPTILER_API_KEY');

  /// Harita stili: streets-v4, outdoor-v4 (motosiklet/icin ideal),
  /// topo-v4, hybrid-v4 (uydu+yol), basic-v4 ...
  /// Tumu: https://cloud.maptiler.com/maps/
  static const String maptilerStyle = 'streets-v4';

  static bool get hasMaptiler => maptilerApiKey.trim().isNotEmpty;

  /// Birincil tile URL'si.
  static String get tileUrl => hasMaptiler
      ? 'https://api.maptiler.com/maps/$maptilerStyle/256/{z}/{x}/{y}.png?key=${maptilerApiKey.trim()}'
      : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  /// Birincil kaynak basarisiz olursa otomatik denenen yedek (anahtarsiz).
  static String? get fallbackUrl =>
      'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';

  /// Atif metni (lisans gerekliligi).
  static String get attribution => hasMaptiler
      ? '© MapTiler © OpenStreetMap contributors'
      : '© OpenStreetMap contributors © CARTO';
}