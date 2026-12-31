import 'dart:io';

import 'package:flutter/material.dart';

import '../core/language.dart';
import '../app_controller.dart';
import 'intro_page.dart';
import 'parts.dart';
import 'settings_page.dart';

/// Konu konu açılan yardım.
class HelpPage extends StatelessWidget {
  const HelpPage({super.key, required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) => ColumnPage(
    title: tr('Yardım', 'Help'),
    children: [
      const SizedBox(height: 8),
      SegmentedList(
        children: [
          for (final (icon, title, paragraphs) in _topics)
            _Topic(icon: icon, title: title, paragraphs: paragraphs),
        ],
      ),
      const SizedBox(height: 12),
      SegmentedList(
        children: [
          ActionRow(
            icon: Icons.replay_rounded,
            title: tr('Tanıtımı yeniden göster', 'Show the introduction again'),
            onTap: () => Navigator.push(context, IntroPage.route(app)),
          ),
        ],
      ),
    ],
  );
}

final _phone = Platform.isAndroid;

List<(IconData, String, List<String>)> get _topics => [
  (
    Icons.arrow_upward_rounded,
    tr('Nasıl gönderirim?', 'How do I send?'),
    [
      tr(
        'Ana sayfada dosya, ${_phone ? 'fotoğraf' : 'klasör'} ya da metin seç, '
            'sonra cihaza ${_phone ? 'dokun' : 'tıkla'}. Önce cihazı seçersen ne '
            'göndereceğini sorar.',
        'On the home page pick a file, ${_phone ? 'photo' : 'folder'} or text, then ${_phone ? 'tap' : 'click'} a device. If you pick the device first, LFT asks what to send.',
      ),
      _phone
          ? tr(
              'Kopyaladığın bir görseli göndermek için "Metin"e dokun, sonra '
                  '"Panodan yapıştır" de. Yanına yazdığın metinle birlikte gider.',
              'To send an image you copied, tap "Text", then "Paste from clipboard". It goes together with whatever you write there.',
            )
          : tr(
              'Kopyaladığın görseli, dosyayı ya da metni ana sayfada Ctrl+V ile '
                  'yapıştırabilirsin. Metinle dosyalar tek seferde gider.',
              'Press Ctrl+V on the home page to paste an image, files or text you copied. Text and files go together in one send.',
            ),
      tr(
        'Karşı taraf kabul edince gönderim başlar. Aktarım sürerken iki taraf '
            'da vazgeçebilir.',
        'Sending starts once the other side accepts. Either side can cancel while it runs.',
      ),
    ],
  ),
  (
    Icons.visibility_off_rounded,
    tr('Diğer cihaz görünmüyor', 'Device not showing up'),
    [
      tr(
        'LFT iki cihazda da açık ve ikisi aynı Wi-Fi ağında olmalı. Misafir '
            'ağları ve bazı iş yeri ağları cihazların birbirini görmesine izin '
            'vermez.',
        'LFT has to be open on both devices, and both on the same Wi-Fi network. Guest networks and some office networks keep devices from seeing each other.',
      ),
      tr(
        'VPN açıksa kapatıp dene. Yine olmazsa "IP ile ekle" de ve diğer '
            'cihazın adının altında yazan adresi gir.',
        'If you use a VPN, turn it off and try again. If that does not help, choose "Add by IP" and enter the address shown under the name of the other device.',
      ),
      if (_phone)
        tr(
          'Bilgisayar seni görüyor ama gönderemiyorsan orada Windows Güvenlik '
              'Duvarı engelliyor olabilir; bilgisayardaki LFT bunu söyler ve '
              'izin düğmesi gösterir.',
          'If the computer sees you but you cannot send to it, Windows Firewall may be blocking LFT there. LFT on the computer says so and shows a button to allow it.',
        )
      else
        tr(
          'Windows Güvenlik Duvarı LFT\'yi engelliyorsa ana sayfada bir uyarı '
              've izin düğmesi çıkar.',
          'If Windows Firewall blocks LFT, the home page shows a warning and a button to allow it.',
        ),
    ],
  ),
  (
    Icons.folder_rounded,
    tr('Gelen dosyalar nerede?', 'Where are received files?'),
    [
      _phone
          ? tr(
              'İndirilenler içindeki LFT klasöründe. Fotoğraf ve videolar '
                  'galeride de görünür.',
              'In the LFT folder inside Downloads. Photos and videos also show up in the gallery.',
            )
          : tr(
              'İndirilenler içindeki LFT klasöründe. Ayarlardan başka bir klasör '
                  'seçebilirsin.',
              'In the LFT folder inside Downloads. You can choose another folder in settings.',
            ),
      tr(
        'Her seferinde kendin seçmek istersen ayarlardan "Klasörü her zaman '
            'sor"u aç. Kabul ederken klasörü sorar.',
        'To choose every time, turn on "Always ask for the folder" in settings. LFT then asks when you accept.',
      ),
      tr(
        'Aynı adda bir dosya varsa üstüne yazılmaz, yenisinin sonuna numara '
            'eklenir.',
        'Existing files are never overwritten. A new file with the same name gets a number at the end.',
      ),
    ],
  ),
  (
    Icons.done_all_rounded,
    tr('Sormadan kabul', 'Accepting without asking'),
    [
      tr(
        'Kendi cihazlarından geleni her seferinde onaylamak istemiyorsan '
            'ayarlardan o cihazı aç, ya da istek gelince "Bu cihazdan hep '
            'sormadan kabul et"i işaretle.',
        'If you do not want to approve your own devices every time, turn them on in settings or tick "Always accept from this device" when a request arrives.',
      ),
      tr(
        '"Herkesten" seçeneğini yalnızca güvendiğin bir ağda aç.',
        'Turn on "From everyone" only on a network you trust.',
      ),
    ],
  ),
  (
    Icons.qr_code_2_rounded,
    tr('LFT kurulu olmayan cihaz', 'Devices without LFT'),
    [
      tr(
        'Bir şey seçip "Link ya da karekodla gönder" de. Diğer cihaz karekodu '
            'okutur ya da adresi tarayıcıya yazar ve indirir. Aynı sayfadan sana '
            'da dosya yükleyebilir; gelenler önce sana sorulur.',
        'Pick something and choose "Send with a link or QR code". The other device scans the code or types the address into its browser and downloads. It can upload files to you from the same page, and you are asked first.',
      ),
      tr(
        'Link kapatınca çalışmaz olur. Şifreli değildir, gizli dosyalar için '
            'iki cihaza da LFT kur.',
        'The link stops working when you close it. It is not encrypted, so install LFT on both devices for private files.',
      ),
    ],
  ),
  (
    Icons.content_paste_go_rounded,
    tr('Ortak pano', 'Shared clipboard'),
    [
      tr(
        'Ayarlardan bir cihaz için açınca, birinde kopyaladığın metni diğerinde '
            'yapıştırırsın. Karşı tarafın da onaylaması gerekir.',
        'Turn it on for a device in settings, and text copied on one can be pasted on the other. The other side has to agree too.',
      ),
      tr(
        'Bilgisayarda kopyalanan kendiliğinden gider. Android arka planda panoyu '
            'okutmaz; telefondakini "Panoyu gönder"e dokunarak yollarsın.',
        'What you copy on the computer is sent by itself. Android does not let apps read the clipboard in the background, so on the phone you tap "Send clipboard".',
      ),
    ],
  ),
  (
    Icons.notifications_active_rounded,
    tr('LFT kapalıyken almak', 'Receiving while LFT is closed'),
    [
      if (_phone) ...[
        tr(
          'Ayarlardan "Arka planda çalış"ı aç. Sürekli bir bildirim görünür ve '
              'gelen istekleri oradan yanıtlarsın.',
          'Turn on "Run in the background" in settings. A permanent notification appears and you answer requests from there.',
        ),
        tr(
          'Xiaomi, Redmi ve POCO gibi telefonlar arka plandaki uygulamaları '
              'kapatabilir. Uygulama bilgilerinden LFT için "Otomatik '
              'başlatma"yı aç.',
          'Phones like Xiaomi, Redmi and POCO may close background apps. Turn on "Autostart" for LFT in its app info.',
        ),
      ] else
        tr(
          'Ayarlardan "Arka planda çalış"ı aç. Pencereyi kapatınca LFT saatin '
              'yanında kalır. "Bilgisayarla birlikte aç" ile her açılışta '
              'kendiliğinden başlar.',
          'Turn on "Run in the background" in settings. LFT then stays next to the clock when you close the window. With "Start with the computer" it also starts by itself.',
        ),
    ],
  ),
  (
    Icons.bolt_rounded,
    tr('Daha hızlı göndermek', 'Sending faster'),
    [
      if (_phone)
        tr(
          'Başka bir uygulamada Paylaş\'a dokun; en çok gönderdiğin cihazlar '
              'doğrudan listede çıkar. LFT simgesine uzun basınca da '
              'görünürler.',
          'Tap Share in another app and your most used devices are right in the list. Long-pressing the LFT icon shows them too.',
        )
      else ...[
        tr(
          'Dosyaları pencereye sürükleyip bırak, ya da Windows\'un Paylaş '
              'penceresinden LFT\'yi seç.',
          'Drag files into the window, or choose LFT in the Windows Share window.',
        ),
        tr(
          'Ayarlardan "Sağ tık menüsüne ekle"yi açarsan dosyaya sağ tıklayıp en '
              'çok gönderdiğin cihaza tek adımda yollarsın.',
          'Turn on "Add to the right-click menu" in settings to send a file to your most used device in one step.',
        ),
      ],
    ],
  ),
  if (!_phone)
    (
      Icons.auto_awesome_rounded,
      tr('Claude ile göndermek', 'Sending with Claude'),
      [
        tr(
          'Claude Code kullanıyorsan "lft-gonder" becerisini kur. "Bunu lft ig" '
              'yazınca Claude hazırladığı dosyayı diğer cihazına yollar ve '
              'ulaşıp ulaşmadığını söyler.',
          'If you use Claude Code, install the "lft-gonder" skill. Type "send this with lft" and Claude sends the file it made to your other device and tells you whether it arrived.',
        ),
        tr(
          'Kurulumu projenin GitHub sayfasındaki README\'de yazar.',
          'The README on the GitHub page of the project explains how to install it.',
        ),
      ],
    ),
  (
    Icons.lock_rounded,
    tr('Güvenli mi?', 'Is it safe?'),
    [
      tr(
        'Dosyalar doğrudan cihazdan cihaza gider, internete çıkmaz. Aktarım '
            'şifrelidir ve cihazlar birbirini değişmeyen bir anahtarla tanır; '
            'başka bir cihaz aynı adı alsa da onun yerine geçemez.',
        'Files go straight from device to device and never touch the internet. Transfers are encrypted, and devices know each other by a key that does not change. Another device cannot take its place by using the same name.',
      ),
      tr(
        'Şifresiz olan tek yol tarayıcı linkidir. Ayarlardan dosya şifrelemeyi '
            'iki cihazda da kapatırsan dosyalar da şifresiz gider.',
        'The browser link is the only unencrypted way. If you turn off file encryption in the settings of both devices, files are sent unencrypted too.',
      ),
    ],
  ),
];

class _Topic extends StatelessWidget {
  const _Topic({
    required this.icon,
    required this.title,
    required this.paragraphs,
  });

  final IconData icon;
  final String title;
  final List<String> paragraphs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTileTheme.merge(
      horizontalTitleGap: 14,
      minLeadingWidth: RoundIcon.size,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        // Metin, başlığın altından başlar.
        childrenPadding: const EdgeInsets.fromLTRB(74, 0, 20, 18),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        iconColor: theme.colorScheme.primary,
        textColor: theme.colorScheme.onSurface,
        leading: RoundIcon(icon),
        title: Text(title, style: theme.textTheme.titleMedium),
        children: [
          for (final (index, text) in paragraphs.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : 10),
              child: Muted(text),
            ),
        ],
      ),
    );
  }
}
