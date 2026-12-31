# LFT (Local File Transfer)

[English](#english) | [Türkçe](#türkçe)

![LFT home page on Windows and Android](docs/ekran.webp)

## English

LFT is short for Local File Transfer. It sends files, folders and text between Windows and
Android devices on the same network. There's no account and it works without internet: files
go straight to the other device, never through a server.

The app is in English and Turkish. It follows your system: Turkish on a Turkish system,
English everywhere else.

### Install

Download from [Releases](../../releases/latest).

| Device | File | During install |
| --- | --- | --- |
| Windows 10 and 11 | `LFT-Kurulum.exe` | Asks for administrator approval because it also adds the firewall rule. The installer isn't signed by a known publisher, so Windows may warn you: click **More info**, then **Run anyway** |
| Android 7 and later (64-bit) | `LFT.apk` | You have to allow your browser or file manager to install unknown apps once |

New versions install over the old one and keep your settings. LFT still talks to 1.2 and
1.3, but you only get the faster transfer when both sides run 1.4 or later.

### Use

1. Open LFT on both devices. They find each other within a few seconds.
2. Pick a file, folder or text. On Windows you can drag files into the window. On Android
   you can also share from another app and choose LFT.
3. Tap the device you want to send to. The transfer starts once the other side accepts.

On Windows, **Ctrl+V** on the home page adds what you copied: a screenshot, files from File
Explorer or text. On Android, open **Text** and tap **Paste from clipboard**.

You can send text and files together. The other side gets one request with the text on top
and a button to copy it. If the other device runs 1.5 or older, the text arrives as a
separate message right after the files are accepted.

Received files go to the `LFT` folder inside Downloads. To pick a folder every time, turn on
**Settings > Always ask for the folder**.

A three-page introduction appears on first launch. The question mark on the home page opens
help, where you can watch it again.

### Devices without LFT

The other device only needs a browser. With both on the same network, it scans the QR code
or types the address.

- To send, pick your files and press **Send with a link or QR code**.
- To receive, pick nothing and press **Receive with a link or QR code**. The other person uses
  the **Upload file** button on the page.

The upload button is on the sending page too. Browser uploads always ask you first, even if
you accept files automatically. The link stays open until you close it.

### Sending from Claude Code

Say Claude made you a spreadsheet and you want it on your other computer. Type "send this
with lft". Claude finds the file, hands it to LFT and tells you when it has arrived. It
also tells you if the file was declined or the device is off. This needs LFT 1.4 or later on
Windows.

Type these once in Claude Code:

```
/plugin marketplace add kuru0777/lft
/plugin install lft@lft
```

If you'd rather not use a plugin, copy [skills/lft-gonder](skills/lft-gonder) into
`%USERPROFILE%\.claude\skills`. It does the same job. Don't do both, or the skill shows up
twice.

Then, in any project:

> send this spreadsheet with lft
>
> lft the report to my phone

If you don't name a device, it goes to the one you send to most. To skip the approval on the
other side, enable this computer there under
**Settings > Accept without asking**.

### The Windows Share window

LFT appears in the list when you press **Share** in File Explorer or another app. The file,
text or web address you chose waits in LFT, ready to send.

Windows only lists apps whose signature it trusts. So the installer adds LFT's own
certificate to the computer's **Trusted People** store. The certificate's private key is
generated for each build and deleted right after, which means nothing else can be signed
with it later. Untick the box in the installer if you don't want this. Uninstalling LFT
removes the certificate. Needs Windows 10 2004 or later.

### Shared clipboard

Copy text on the computer and paste it on the phone, or the other way round.

1. On one device, enable the other under **Settings > Shared clipboard**. Press
   **Turn on** when the question appears on the other side.
2. Text you copy on the computer lands on the phone's clipboard by itself.
3. To send what's on the phone, tap **Send clipboard**. The button is on the
   home page, and in the notification if LFT runs in the background. Android doesn't let
   background apps read the clipboard, so this tap is required.

Only text is shared. Text that password managers mark as private is not sent. If you want it
to arrive while LFT is closed on the phone, turn on running in the background there.

### Quick targets

After your first transfer, the devices you send to most appear directly in Android's Share
menu (Android 10 and later). Long-pressing the LFT icon lists them too. On Windows, if you
enabled the right-click menu, your most used device gets its own "Send with LFT: ..." entry.

### Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Accept without asking | Off | Per device or for everyone. The tick box on an incoming request is the same setting |
| Always ask for the folder | Off | You pick the folder when you accept. Files accepted without asking still go to the folder in settings |
| Shared clipboard | Off | Per device, and has to be on at both ends |
| Run in the background | Off | On Windows it stays next to the clock when you close the window. On Android it stays open with a permanent notification |
| Start with the computer | Off | Windows only, when running in the background is on |
| Add to the right-click menu | Off | Windows only. On Windows 11 it's under "Show more options" |
| Encrypt files | On | Barely affects speed. Files go unencrypted only if you turn it off on both devices |

On Android, a transfer in progress continues after you leave the app, even if running in the
background is off. Some phones close background apps anyway. In that case, set LFT to
unrestricted in the phone's battery settings. On Xiaomi, Redmi and POCO, also turn on
**Autostart** in the app info.

### If the devices don't see each other

- Both have to be on the same Wi-Fi. Guest networks usually keep devices apart.
- If you use a VPN, turn it off and try again.
- If LFT shows a red warning on Windows, press **Allow**. The firewall rule only
  lets in devices on the same network.
- Still nothing? Use **Add by IP**. The address is shown under the other
  device's name on that device.

### Security

Every device has its own key, and its ID is derived from that key. A device that copies
someone else's name still can't take its place. Requests, text and the shared clipboard are
encrypted with TLS. Files use AES-256-GCM with a new key for every transfer.

What you should know:

- The first time LFT sees a device, it can't tell whether the name is genuine. Only accept
  without asking from devices you know.
- Turning on **From everyone** lets anyone on the network write files to your
  device.
- With the shared clipboard on, every text you copy on the computer goes to that device. Use
  it only between your own devices.
- If you turn off file encryption on both devices, someone on the same network can read the
  files and change them on the way.
- The browser link is not encrypted. Anyone on the network who knows the code can download
  the files or ask to send you some. LFT can't verify who the browser belongs to, so the name
  you see is a guess.

### Build

```
powershell -ExecutionPolicy Bypass -File tool\release.ps1
```

This builds the Windows installer and the Android APK into `dist`. You need Flutter, the
Visual Studio 2022 C++ tools, the Windows SDK, the Android SDK and
[Inno Setup 6](https://jrsoftware.org/isdl.php). Raise `version` in `pubspec.yaml` before
making a new release.

The APK signing key isn't in the repository. You can supply your own in
`android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`). Without
that file the APK is signed with Flutter's debug key and won't install over the LFT from
Releases.

Tests: `flutter test`

### How it works

| What | How |
| --- | --- |
| Discovery | UDP 53420, multicast and broadcast every 3 seconds. In the background it only answers |
| Requests, text, clipboard | HTTPS, TCP 53421 (or the next free port). The certificate is checked against the device ID |
| Files | After accepting, the receiver opens a free TCP port and all files flow through one connection. Older versions and browsers use one request per file |
| Link | HTTP, TCP 53431 (or any free port), only while a link is open |
| Share window | `windows/share`: a small program started by Windows hands the content to LFT. `tool/share_package.ps1` builds and signs its package, `setup.ps1` registers it |
| Claude Code | `skills/lft-gonder` calls `lft.exe` with `--to` and `--report`, then waits for the result file LFT writes |
| Code | `lib/core` has networking and files, `lib/ui` the interface, `lib/native.dart` the platform calls. Their native side is in `windows/runner` and `android/app/src/main/kotlin` |
| Icon | `design/icons/make_icon.py` generates every size. Keep its proportions in sync with `lib/ui/mark.dart` |

### License

[MIT](LICENSE)

---

## Türkçe

LFT, Local File Transfer'ın (yerel dosya aktarımı) kısaltması. Aynı ağdaki Windows ve
Android cihazlar arasında dosya, klasör ve metin aktarır. Hesap açmazsın, internet
gerekmez; dosyalar bir sunucudan geçmeden doğrudan karşı cihaza gider.

Sistemin dili Türkçeyse LFT de Türkçedir, değilse İngilizce açılır.

### Kurulum

[Releases](../../releases/latest) sayfasından indir.

| Cihaz | Dosya | Kurarken |
| --- | --- | --- |
| Windows 10 ve 11 | `LFT-Kurulum.exe` | Güvenlik duvarı iznini de eklediği için yönetici onayı ister. İmzası olmadığından Windows uyarı gösterebilir: **Ek bilgi**, sonra **Yine de çalıştır** |
| Android 7 ve sonrası (64 bit) | `LFT.apk` | İndirdiğin uygulamaya bir kereliğine "bilinmeyen uygulama yükleme" izni vermen gerekir |

Yeni sürüm eskisinin üzerine kurulur, ayarların kalır. LFT, 1.2 ve 1.3 ile de konuşur ama
hızlı aktarım için iki tarafta da 1.4 ya da yenisi olmalı.

### Kullanım

1. LFT'yi iki cihazda da aç. Birkaç saniyede birbirlerini görürler.
2. Dosya, klasör ya da metin seç. Windows'ta dosyaları pencereye sürükleyebilir,
   Android'de başka bir uygulamadan **Paylaş > LFT** diyebilirsin.
3. Göndereceğin cihaza dokun. Karşı taraf kabul edince aktarım başlar.

Windows'ta ana sayfadayken **Ctrl+V**, kopyaladığın ekran görüntüsünü, Dosya Gezgini'ndeki
dosyaları ya da metni ekler. Android'de **Metin**'i açıp **Panodan yapıştır**'a dokun.

Metinle dosyaları birlikte gönderebilirsin. Karşıda tek istek çıkar: metin üstte durur,
yanında kopyalama düğmesi vardır. Karşıdaki LFT 1.5 ya da daha eskiyse metin, dosyalar
kabul edildikten hemen sonra ayrı bir mesaj olarak gider.

Gelenler `İndirilenler/LFT` klasörüne kaydedilir. Her seferinde klasörü kendin seçmek
istersen **Ayarlar > Klasörü her zaman sor**'u aç.

İlk açılışta üç sayfalık bir tanıtım çıkar. Ana sayfadaki soru işareti yardımı açar,
tanıtımı oradan yeniden izleyebilirsin.

### LFT kurulu olmayan cihazlar

Karşıda yalnızca bir tarayıcı olması yeter. İki cihaz aynı ağdayken diğeri karekodu okutur
ya da adresi tarayıcıya yazar.

- Göndermek için dosyaları seç, **Link ya da karekodla gönder**'e bas.
- Almak için hiçbir şey seçmeden **Link ya da karekodla al**'a bas. Karşı taraf sayfadaki
  **Dosya yükle** düğmesini kullanır.

Dosya yükle düğmesi gönderme linkinde de vardır. Tarayıcıdan yüklenenler, sormadan kabul
açık olsa bile her seferinde sana sorulur. Link, sen kapatana kadar açık kalır.

### Claude Code ile göndermek

Claude'a hazırlattığın Excel'i diğer bilgisayarda açacaksan `lft ig` yazman yeter ("LFT
ile gönder"). Claude dosyayı bulur, LFT'ye verir, karşıya ulaşınca haber verir. Reddedilirse
ya da cihaz kapalıysa onu da söyler. Bunun için Windows'ta LFT 1.4 ya da yenisi kurulu olmalı.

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

### Windows'un Paylaş penceresi

Dosya Gezgini'nde ya da başka bir uygulamada **Paylaş**'a basınca LFT de listede çıkar.
Seçtiğin dosya, metin ya da web adresi LFT'de gönderilmeye hazır bekler.

Windows bu pencerede yalnızca imzasına güvendiği uygulamaları gösterir. Bu yüzden kurulum,
LFT'nin kendi sertifikasını bilgisayarın **Güvenilir Kişiler** deposuna ekler. Sertifikanın
özel anahtarı her sürüm derlenirken yeniden üretilip hemen silinir, yani onunla sonradan
başka bir şey imzalanamaz. İstemezsen kurulumdaki kutunun işaretini kaldır. LFT'yi
kaldırınca sertifika da silinir. Windows 10 2004 ya da sonrası gerekir.

### Ortak pano

Bilgisayarda kopyaladığın metni telefonda, telefondakini bilgisayarda yapıştırırsın.

1. Bir cihazda **Ayarlar > Ortak pano**'dan diğerini aç. Karşıda çıkan soruya **Aç** de.
2. Bilgisayarda kopyaladığın metin kendiliğinden telefonun panosuna geçer.
3. Telefondakini göndermek için **Panoyu gönder**'e dokun. Düğme ana sayfada durur, arka
   planda çalışma açıksa bildirimde de çıkar. Android arka planda panoyu okutmadığı için
   bu dokunuş gerekir.

Yalnızca metin geçer. Parola yöneticilerinin gizli işaretlediği metinler gönderilmez.
LFT telefonda kapalıyken de gelsin istersen orada arka planda çalışmayı aç.

### Hızlı hedef

En çok gönderdiğin cihazlar, ilk gönderimden sonra Android'in **Paylaş** menüsünde doğrudan
çıkar (Android 10 ve sonrası). LFT simgesine uzun basınca da listelenirler. Windows'ta sağ
tık menüsünü açtıysan en çok gönderdiğin cihaz "LFT ile gönder: ..." diye ayrıca görünür.

### Ayarlar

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

### Cihazlar birbirini görmüyorsa

- İkisi de aynı Wi-Fi'da olmalı. Misafir ağları cihazları genelde birbirinden ayırır.
- VPN açıksa kapatıp dene.
- Windows'ta LFT kırmızı bir uyarı gösteriyorsa **İzin ver**'e bas. Güvenlik duvarı kuralı
  yalnızca aynı ağdaki cihazlar için açılır.
- Yine olmuyorsa **IP ile ekle**'yi kullan. Adres, diğer cihazda adının altında yazar.

### Güvenlik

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

### Derleme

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

### Nasıl çalışır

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

### Lisans

[MIT](LICENSE)
