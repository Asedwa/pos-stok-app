# POS & Stok Takip Uygulaması — Tasarım Dokümanı

**Tarih:** 2026-11-28  
**Durum:** Onay Bekliyor  
**Hedef Platformlar:** Windows (Native Desktop) & Android (Native Mobile)

---

## 1. Amaç ve Kapsam

İşletmelerin hem **satış anında hesap işlerini hızlandırmasını** hem de **stoklarını düzenli takip etmesini** sağlayan, web tabanlı olmayan, Windows ve Android'de yerel (native) çalışan bir barkod okuma ve stok takip uygulaması.

### Temel Hedefler
- **Stok Modu:** Barkod okutarak ürün ekleme/güncelleme (ürün adı, alış fiyatı, satış fiyatı, stok adedi, kritik stok eşiği ve ekstra not).
- **Azalan Stok Takibi:** Stok menüsü içinde stoğu kritik eşiğin altına düşen ürünleri ayrı sekme/filtre ve rozet sayısıyla anında görebilme.
- **Satış Modu:** Barkod okutulduğunda ürün adı ve satış fiyatını anında gösterme, ürünleri sepete ekleme, toplam tutar ve para üstü hesabı yapma, satış onaylandığında stoktan otomatik düşme.
- **Çoklu Cihaz & Google Cloud Senkronizasyonu:** Aynı işletmeye ait Windows kasa ve Android telefonların aynı Google Cloud (Firestore) veritabanını gerçek zamanlı ve çevrimdışı destekli (offline-first) paylaşması.
- **Platforma Uygun Barkod Okuma:** PC (Windows) tarafında USB/Bluetooth barkod okuyucu (klavye-HID modu), Android tarafında telefon kamerası (ve destekleyen harici okuyucular) + her iki platformda manuel giriş yedeği.

### Kapsam Dışı (İlk Sürüm / Non-Goals)
- E-fatura / mali onaylı yazar kasa (ÖKC) entegrasyonu.
- Karmaşık muhasebe, cari hesap veya tedarikçi fatura modülleri.
- Web uygulaması veya tarayıcı tabanlı istemci.
- Rol bazlı karmaşık kullanıcı yetkilendirme (ilk sürümde tek işletme hesabı ile tüm cihazlar giriş yapar).

### Anti-Goals (Teknik Olarak Çalışsa Bile Başarısızlık Sayılacak Durumlar)
- İnternet kesildiğinde kasanın kilitlenmesi ve satış yapılamaması.
- PC'de her barkod okutmadan önce fare ile metin kutusuna tıklama zorunluluğu.
- İki cihaz aynı ürünü eşzamanlı sattığında stok sayısının birbirini ezmesi (lost update).
- Stok 0 göründüğü için gerçekte rafta olan bir ürünün satışının kasada engellenmesi.

---

## 2. Değerlendirilen Yaklaşımlar ve Seçilen Mimari

| Yaklaşım | Artıları | Eksileri | Karar |
| :--- | :--- | :--- | :--- |
| **1. Flutter (Dart) + Google Cloud Firestore (Firebase)** | Tek kod tabanından Windows (Win32) ve Android (ARM) native derleme; yerleşik offline-first Firestore senkronizasyonu; olgun Android kamera barkod paketleri (`mobile_scanner`) ve Windows HID klavye dinleme desteği. | Geliştirme yapılan Linux makinede Flutter SDK kurulumu gerekir; Windows `.exe` çıktısı Windows ortamında veya GitHub Actions Windows runner ile alınır. | **Seçildi** |
| **2. Kotlin Multiplatform + Compose Multiplatform** | Ortak Kotlin iş mantığı, güçlü Android desteği. | Windows masaüstünde Firestore SDK desteği hazır değil (ek REST/sarmalayıcı gerekir), kurulum maliyeti yüksek. | Elendi |
| **3. .NET MAUI (C#)** | Windows WinUI 3 entegrasyonu güçlü. | Google Cloud/Firestore çevrimdışı mobil+masaüstü senkronizasyonu zayıf; Linux'tan Windows hedefi derlenemez. | Elendi |

---

## 3. Sistem Mimarisi ve Veri Modeli

### 3.1. Çoklu Cihaz ve Kimlik Doğrulama
- **Firebase Authentication (E-posta / Şifre):** İşletme tek bir hesapla oturum açar. Oturum açan kullanıcının `uid` değeri (veya yapılandırılmış `businessId`) işletmenin veri kökünü belirler.
- Aynı hesapla giriş yapan Windows PC ve Android cihazlar aynı `businesses/{businessId}` koleksiyonlarını gerçek zamanlı dinler.

### 3.2. Cloud Firestore Şeması
- `businesses/{businessId}/products/{barcode}`
  - `barcode`: `String` (doküman ID'si, boşluksuz)
  - `name`: `String` (zorunlu)
  - `purchasePrice`: `double` (alış fiyatı, >= 0)
  - `salePrice`: `double` (satış fiyatı, >= 0)
  - `stockQuantity`: `int` (mevcut stok adedi)
  - `lowStockThreshold`: `int` (varsayılan: `5`, ürün bazlı düzenlenebilir)
  - `note`: `String` (opsiyonel ekstra not, varsayılan: `""`)
  - `createdAt`: `Timestamp`
  - `updatedAt`: `Timestamp`
- `businesses/{businessId}/sales/{saleId}`
  - `id`: `String`
  - `items`: `List<Map>` (`barcode`, `name`, `unitPrice`, `quantity`, `lineTotal`)
  - `totalAmount`: `double`
  - `paidAmount`: `double?` (opsiyonel alınan tutar)
  - `changeAmount`: `double?` (hesaplanan para üstü)
  - `devicePlatform`: `String` (`"windows"` | `"android"`)
  - `createdAt`: `Timestamp`

### 3.3. Eşzamanlılık ve Çevrimdışı Çalışma
- Firestore çevrimdışı önbelleği (`persistenceEnabled: true`) uygulama açılışında aktif edilir.
- Satış tamamlandığında tek bir `WriteBatch` içinde:
  1. `sales/{saleId}` dokümanı oluşturulur.
  2. Sepetteki her ürün için `products/{barcode}` dokümanında `stockQuantity: FieldValue.increment(-item.quantity)` ve `updatedAt: FieldValue.serverTimestamp()` uygulanır.
- Böylece Windows ve Android cihazlar aynı ürünü aynı anda (hatta biri çevrimdışıyken) satsa bile Firestore atomik artırma/azaltma ile stok sayısını doğru birleştirir.

---

## 4. Kullanıcı Akışları ve Ekran Tasarımı

### 4.1. Satış Modu (Varsayılan Ekran)
- **Windows:** Odak gereksinimi olmadan USB/Bluetooth barkod okuyucudan gelen hızlı tuş vuruşlarını (`HardwareBarcodeListener`, < 50ms tuş aralığı + `Enter` sonlandırıcı) yakalar. Ayrıca manuel barkod/ürün arama kutusu bulunur.
- **Android:** Üstte açılıp kapanabilen canlı kamera barkod tarayıcı (`mobile_scanner`) + ses/titreşim geri bildirimi + manuel giriş.
- **Okutma Davranışı:**
  - Kayıtlı barkod -> Ürün adı ve satış fiyatı büyük ve net biçimde üst kartta gösterilir, sepete `+1` eklenir.
  - Kayıtsız barkod -> Satışı bölmeden uyarı gösterir ve tek dokunuşla *"Stok Modunda Ekle"* seçeneği sunar.
- **Sepet ve Hesaplama:**
  - Ürün satırları (adet `+`/`-`, silme), **Toplam Tutar**, opsiyonel **Alınan Tutar** girişi ve canlı **Para Üstü** hesabı.
  - **"Satışı Tamamla"** butonu satışı kaydeder, stokları düşer, sepeti temizler ve kısa onay mesajı gösterir.

### 4.2. Stok Modu
- İki alt görünüm:
  1. **Tüm Ürünler:** Arama çubuğu + barkod okutarak doğrudan ürünü bulma/ekleme.
  2. **Azalan Stoklar:** `stockQuantity <= lowStockThreshold` koşulunu sağlayan ürünler, en düşük stok en üstte olacak şekilde listelenir. Sekme üzerinde kritik ürün sayısı rozet olarak gösterilir (`<= 0` kırmızı, `1..eşik` turuncu).
- **Ürün Ekleme / Düzenleme Formu:** Barkod, Ürün Adı, Alış Fiyatı, Satış Fiyatı, Stok Adedi, Kritik Stok Eşiği, Not. Mevcut bir ürün okutulduğunda hızlı stok artırma (`+1`, `+5`, `+10` veya özel adet) ve düzenleme yapılabilir.

### 4.3. Ayarlar ve Senkronizasyon Ekranı
- Aktif işletme hesabı, cihaz platformu, bağlantı/senkronizasyon durumu, varsayılan kritik stok eşiği ve çıkış yapma.

---

## 5. Tasarım Kararları (Geliştirici Tarafından Önerilen)
- **Negatif Stok Politikası:** Rafta fiziksel olarak bulunan ama stoğa henüz girilmemiş ürünün kasada satışını engellememek için satış sırasında stok 0'ın altına düşebilir; bu ürünler "Azalan Stoklar" listesinde kırmızı uyarı ile vurgulanır.
- **Varsayılan Kritik Stok Eşiği:** Yeni eklenen her ürün için varsayılan kritik eşik `5` olarak atanır ve ürün bazında değiştirilebilir.
- **Para Birimi Formatı:** Türk Lirası (`₺`) ve 2 ondalık basamak (`125,50 ₺`).
- **Depo Soyutlaması (Repository Pattern):** Tüm Firestore erişimi `ProductRepository` ve `SaleRepository` arayüzleri arkasında izole edilir; böylece tüm iş mantığı Firebase bağlantısı olmadan birim testleriyle doğrulanabilir.
