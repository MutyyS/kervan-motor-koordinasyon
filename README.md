# Kervan - Motorcular İçin Grup Takip Uygulaması

Motosiklet sürüş grupları için konum takibi, tek dokunuşla durum/acil durum bildirimi, çevrimdışı harita karo desteği ve en düşük menzilli sürücüye göre otomatik yakıt durağı planlaması sunan çok platformlu Flutter uygulaması.

## Özellikler

- **Grup Yönetimi ve Hızlı Durum Bildirimi:** 6 karakterlik grup kodu oluşturma/katılma; *Normal*, *Geride*, *Işıkta*, *Yakıt Az* ve *Acil* durumlarını tek dokunuşla bildirme.
- **Etkileşimli Harita ve Çevrimdışı Karo Katmanı:** Önce yerel `maps/` klasöründeki karoları okuyan, eksik yakınlaştırma seviyelerini ağdan tamamlayan `LocalFirstTileProvider` mimarisi.
- **Gerçek Yol Rotası ve Çoklu Durak:** OpenStreetMap Nominatim (coğrafi kodlama) ve OSRM (sürüş rotası) ile çoklu kesitli rota hesaplama ve navigasyon simülasyonu.
- **Yakıt Planlayıcı (`RoutePlanner`):** Gruptaki en düşük mevcut menzilli sürücüyü belirleyip %15 güvenlik rezervi ile otomatik yakıt durakları önerme.

## Kurulum ve Çalıştırma

```bash
flutter pub get
flutter run
```

İsteğe bağlı olarak MapTiler harita karolarını kullanmak için:

```bash
flutter run --dart-define=MAPTILER_API_KEY=ANAHTARINIZ
```

Çevrimdışı İstanbul (z10-z14) harita karolarını indirmek için:

```bash
dart run tool/download_tiles.dart
```

## Android APK

Hazır Android kurulum dosyası: [release/kervan-v1.0.0.apk](release/kervan-v1.0.0.apk)

Kendiniz derlemek için:

```bash
flutter build apk --release
```

## Proje Sunumu

Ders sunumu dosyası: [Kervan_Sunum.pptx](Kervan_Sunum.pptx)
