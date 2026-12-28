# POS & Stok

Windows ve Android için barkodlu satış ve stok takip uygulaması (Flutter).

## Geliştirme

```bash
flutter pub get
flutter test
```

## Yayınlama

`v1.2.3` gibi bir etiket gönderildiğinde GitHub Actions APK'yı ve Windows
kurulum dosyasını derleyip yayınlar. `pubspec.yaml` içindeki sürüm ve `+`
sonrasındaki yapı numarası her yayında artırılmalıdır.

Gereken GitHub secret'ları (Settings → Secrets and variables → Actions):

| Secret | Açıklama |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | Kalıcı imza anahtarı (`posstok` takma adlı), base64 |
| `ANDROID_KEYSTORE_PASSWORD` | Anahtar dosyasının şifresi |
| `GOOGLE_DESKTOP_CLIENT_ID` | Google Drive bağlantısı için OAuth Client ID |
| `GOOGLE_DESKTOP_CLIENT_SECRET` | Aynı istemcinin Client Secret değeri |

### Android imza anahtarı

Android bir güncellemeyi ancak yüklü sürümle **aynı anahtarla** imzalanmışsa
kurar. Anahtar bir kez oluşturulur ve hep o kullanılır. Kaybolursa
kullanıcılar uygulamayı silip yeniden kurmak zorunda kalır; anahtar dosyasını
ve şifresini depo dışında güvenli bir yerde yedekleyin.

```bash
keytool -genkeypair -keystore posstok-release.keystore -storetype PKCS12 -alias posstok -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=POS Stok"
```

### Google Drive istemcisi

1. [Google Cloud Console](https://console.cloud.google.com/)'da bir proje
   oluşturun ve **Google Drive API**'yi etkinleştirin.
2. **Google Auth Platform**'da uygulamayı "External" olarak ayarlayın,
   `.../auth/drive.appdata` iznini ekleyin ve yayın durumunu **In production**
   yapın. "Testing" durumunda bağlantı 7 günde bir düşer.
3. **Clients** bölümünde türü **Desktop app** olan bir istemci oluşturun. Aynı
   istemci hem Windows hem Android sürümünde kullanılır.
4. Client ID ve Client Secret değerlerini yukarıdaki secret'lara girin.

## v1.2.1 ve öncesinden Android güncellemesi

Eski sürümlerin her biri farklı anahtarla imzalandığı için bir defaya mahsus
yeniden kurulum gerekir. **Uygulamayı silmek verileri de siler, önce yedekleyin:**

1. Eski sürümde Ayarlar → **Dosya Oluştur / Paylaş** ile aktarım dosyasını
   telefon dışında bir yere (Drive, e-posta, PC) gönderin.
2. Dosyanın ulaştığını kontrol edin, sonra eski uygulamayı kaldırın.
3. Yeni APK'yı kurun ve Ayarlar → **Dosyadan İçe Aktar** ile dosyayı seçin.

Sonraki güncellemeler uygulama içinden sorunsuz kurulur.
