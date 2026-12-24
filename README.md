# LFT

Aynı ağdaki Windows ve Android cihazlar arasında dosya, klasör ve metin aktarır. Hesap
açmazsın, internet gerekmez; dosyalar bir sunucudan geçmeden doğrudan karşı cihaza gider.

![LFT'nin Windows ve Android'deki ana sayfası](docs/ekran.webp)

## Kurulum

[Releases](../../releases/latest) sayfasından indir.

| Cihaz | Dosya | Kurarken |
| --- | --- | --- |
| Windows 10 ve 11 | `LFT-Kurulum.exe` | Güvenlik duvarı iznini de eklediği için yönetici onayı ister. İmzası olmadığından Windows uyarı gösterebilir: **Ek bilgi**, sonra **Yine de çalıştır** |
| Android 7 ve sonrası (64 bit) | `LFT.apk` | İndirdiğin uygulamaya bir kereliğine "bilinmeyen uygulama yükleme" izni vermen gerekir |

Yeni sürüm eskisinin üzerine kurulur, ayarların kalır. 1.4, 1.2 ve 1.3 ile de konuşur ama
hızlı aktarım için iki tarafta da 1.4 olmalı.

## Kullanım

1. LFT'yi iki cihazda da aç. Birkaç saniyede birbirlerini görürler.
2. Dosya, klasör ya da metin seç. Windows'ta dosyaları pencereye sürükleyebilir,
   Android'de başka bir uygulamadan **Paylaş > LFT** diyebilirsin.
3. Göndereceğin cihaza dokun. Karşı taraf kabul edince aktarım başlar.

Gelenler `İndirilenler/LFT` klasörüne kaydedilir. Her seferinde klasörü kendin seçmek
istersen **Ayarlar > Klasörü her zaman sor**'u aç.

İlk açılışta üç sayfalık bir tanıtım çıkar. Ana sayfadaki soru işareti yardımı açar,
tanıtımı oradan yeniden izleyebilirsin.

## LFT kurulu olmayan cihazlar

Karşıda yalnızca bir tarayıcı olması yeter. İki cihaz aynı ağdayken diğeri karekodu okutur
ya da adresi tarayıcıya yazar.

- Göndermek için dosyaları seç, **Link ya da karekodla gönder**'e bas.
- Almak için hiçbir şey seçmeden **Link ya da karekodla al**'a bas. Karşı taraf sayfadaki
  **Dosya yükle** düğmesini kullanır.

Dosya yükle düğmesi gönderme linkinde de vardır. Tarayıcıdan yüklenenler, sormadan kabul
açık olsa bile her seferinde sana sorulur. Link, sen kapatana kadar açık kalır.

## Claude Code ile göndermek

Claude'a hazırlattığın Excel'i diğer bilgisayarda açacaksan `lft ig` yazman yeter ("LFT
ile gönder"). Claude dosyayı bulur, LFT'ye verir, karşıya ulaşınca haber verir. Reddedilirse
ya da cihaz kapalıysa onu da söyler. Bunun için Windows'ta LFT 1.4 kurulu olmalı.

Claude Code içinde bir kez şunları yaz:

```
/plugin marketplace add kuru0777/lft
/plugin install lft@lft
```

Eklenti istemiyorsan [skills/lft-gonder](skills/lft-gonder) klasörünü
`%USERPROFILE%\.claude\skills` içine kopyala, aynı işi görür. İkisini birden yapma, skill
iki kez görünür.

Sonra herhangi bir projede:

> bu exceli lft ig
>
> raporu telefonuma at

Cihaz söylemezsen en çok gönderdiğin cihaz seçilir. Karşı tarafta her seferinde onay
çıkmasın istersen orada **Ayarlar > Sormadan kabul et**'ten bu bilgisayarı aç.

## Windows'un Paylaş penceresi

Dosya Gezgini'nde ya da başka bir uygulamada **Paylaş**'a basınca LFT de listede çıkar.
Seçtiğin dosya, metin ya da web adresi LFT'de gönderilmeye hazır bekler.

Windows bu pencerede yalnızca imzasına güvendiği uygulamaları gösterir. Bu yüzden kurulum,
LFT'nin kendi sertifikasını bilgisayarın **Güvenilir Kişiler** deposuna ekler. Sertifikanın
özel anahtarı her sürüm derlenirken yeniden üretilip hemen silinir, yani onunla sonradan
başka bir şey imzalanamaz. İstemezsen kurulumdaki kutunun işaretini kaldır. LFT'yi
kaldırınca sertifika da silinir. Windows 10 2004 ya da sonrası gerekir.

## Ortak pano

Bilgisayarda kopyaladığın metni telefonda, telefondakini bilgisayarda yapıştırırsın.

1. Bir cihazda **Ayarlar > Ortak pano**'dan diğerini aç. Karşıda çıkan soruya **Aç** de.
2. Bilgisayarda kopyaladığın metin kendiliğinden telefonun panosuna geçer.
3. Telefondakini göndermek için **Panoyu gönder**'e dokun. Düğme ana sayfada durur, arka
   planda çalışma açıksa bildirimde de çıkar. Android arka planda panoyu okutmadığı için
   bu dokunuş gerekir.

Yalnızca metin geçer. Parola yöneticilerinin gizli işaretlediği metinler gönderilmez.
LFT telefonda kapalıyken de gelsin istersen orada arka planda çalışmayı aç.

## Hızlı hedef

En çok gönderdiğin cihazlar, ilk gönderimden sonra Android'in **Paylaş** menüsünde doğrudan
çıkar (Android 10 ve sonrası). LFT simgesine uzun basınca da listelenirler. Windows'ta sağ
tık menüsünü açtıysan en çok gönderdiğin cihaz "LFT ile gönder: ..." diye ayrıca görünür.

## Ayarlar

| Ayar | Başlangıçta | Ne yapar |
| --- | --- | --- |
| Sormadan kabul et | Kapalı | Cihaz cihaz ya da herkes için açılır. Gelen istekteki kutu da aynı ayardır |
| Klasörü her zaman sor | Kapalı | Kabul ederken klasörü sen seçersin. Sormadan kabul edilenler yine ayarlardaki klasöre gider |
| Ortak pano | Kapalı | Cihaz cihaz açılır, iki tarafta da açık olmalı |
| Arka planda çalış | Kapalı | Windows'ta pencere kapanınca saatin yanında kalır. Android'de sürekli bir bildirimle açık durur |
| Bilgisayarla birlikte aç | Kapalı | Yalnızca Windows, arka planda çalışma açıkken |
| Sağ tık menüsüne ekle | Kapalı | Yalnızca Windows. Windows 11'de "Diğer seçenekleri göster" altındadır |
| Dosyaları şifrele | Açık | Hızı neredeyse hiç etkilemez. Ancak iki cihazda da kapatılırsa dosyalar şifresiz gider |

Android'de süren bir aktarım, arka planda çalışma kapalı olsa da uygulamadan çıkınca devam
eder. Bazı telefonlar arka plandaki uygulamaları yine de kapatır. O zaman telefonun pil
ayarlarından LFT'yi kısıtlamasız yap; Xiaomi, Redmi ve POCO'da uygulama bilgilerinden
**Otomatik başlatma**'yı da aç.

## Cihazlar birbirini görmüyorsa

- İkisi de aynı Wi-Fi'da olmalı. Misafir ağları cihazları genelde birbirinden ayırır.
- VPN açıksa kapatıp dene.
- Windows'ta LFT kırmızı bir uyarı gösteriyorsa **İzin ver**'e bas. Güvenlik duvarı kuralı
  yalnızca aynı ağdaki cihazlar için açılır.
- Yine olmuyorsa **IP ile ekle**'yi kullan. Adres, diğer cihazda adının altında yazar.

## Güvenlik

Her cihazın kendi anahtarı vardır ve numarası bu anahtardan türer. Bir cihaz başka birinin
adını alsa bile onun yerine geçemez. İstekler, metinler ve ortak pano TLS ile, dosyalar her
aktarımda yeniden üretilen bir anahtarla (AES-256-GCM) şifrelenir.

Bilmen gerekenler:

- Bir cihazı ilk kez gördüğünde adının gerçekten ona ait olduğunu LFT bilemez. Sormadan
  kabulü yalnızca tanıdığın cihaz için aç.
- **Herkesten** sormadan kabul etmek, ağdaki herkesin sana dosya yazabilmesi demektir.
- Ortak pano açıkken bilgisayarda kopyaladığın her metin o cihaza gider. Yalnızca kendi
  cihazlarında aç.
- Dosya şifrelemeyi iki cihazda da kapatırsan aynı ağdaki biri dosyaları okuyabilir ve
  yolda değiştirebilir.
- Tarayıcı linki şifreli değildir. Kodu bilen ve aynı ağda olan herkes dosyaları indirebilir,
  sana dosya göndermek isteyebilir. Tarayıcının kim olduğu bilinemez, görünen ad yalnızca
  bir tahmindir.

## Derleme

```
powershell -ExecutionPolicy Bypass -File tool\release.ps1
```

Windows kurulumunu ve Android APK'sini derleyip `dist` klasörüne koyar. Flutter, Visual
Studio 2022 C++ araçları, Windows SDK, Android SDK ve
[Inno Setup 6](https://jrsoftware.org/isdl.php) gerekir. Yeni sürüm çıkarırken önce
`pubspec.yaml` içindeki `version` değerini artır.

APK'nin imza anahtarı depoda yoktur. Kendi anahtarını `android/key.properties` ile
verebilirsin (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`). Dosya yoksa APK
Flutter'ın hata ayıklama anahtarıyla imzalanır ve Releases'taki LFT'nin üzerine kurulmaz.

Testler: `flutter test`

## Nasıl çalışır

| Ne | Nasıl |
| --- | --- |
| Keşif | UDP 53420, 3 saniyede bir multicast ve broadcast. Arka plandayken seslenmez, yalnızca yanıt verir |
| İstek, metin, pano | HTTPS, TCP 53421 (doluysa sonraki boş port). Sertifika cihazın numarasıyla karşılaştırılır |
| Dosyalar | Kabul edilince alan taraf boş bir TCP portu açar, bütün dosyalar tek bağlantıdan akar. Eski sürümlerde ve tarayıcılarda her dosya ayrı bir istektir |
| Link | HTTP, TCP 53431 (doluysa boş bir port), yalnızca link açıkken |
| Paylaş penceresi | `windows/share`: Windows'un açtığı küçük program içeriği LFT'ye verir. Paketi `tool/share_package.ps1` üretip imzalar, `setup.ps1` kaydeder |
| Claude Code | `skills/lft-gonder`, `lft.exe`'yi `--to`, `--report` seçenekleriyle çağırır ve LFT'nin yazdığı sonuç dosyasını bekler |
| Kod | `lib/core` ağ ve dosya işleri, `lib/ui` arayüz, `lib/native.dart` platforma özgü işler. Karşılıkları `windows/runner` ve `android/app/src/main/kotlin` içinde |
| İkon | `design/icons/make_icon.py` bütün boyutları üretir. Oranlar `lib/ui/mark.dart` ile aynı kalmalı |

## Lisans

[MIT](LICENSE)
