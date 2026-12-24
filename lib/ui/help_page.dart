import 'dart:io';

import 'package:flutter/material.dart';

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
    title: 'Yardım',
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
            title: 'Tanıtımı yeniden göster',
            onTap: () => Navigator.push(context, IntroPage.route(app)),
          ),
        ],
      ),
    ],
  );
}

final _phone = Platform.isAndroid;

final _topics = <(IconData, String, List<String>)>[
  (
    Icons.arrow_upward_rounded,
    'Nasıl gönderirim?',
    [
      'Ana sayfada dosya, ${_phone ? 'fotoğraf' : 'klasör'} ya da metin seç, '
          'sonra cihaza ${_phone ? 'dokun' : 'tıkla'}. Önce cihazı seçersen ne '
          'göndereceğini sorar.',
      'Karşı taraf kabul edince gönderim başlar. Aktarım sürerken iki taraf '
          'da vazgeçebilir.',
    ],
  ),
  (
    Icons.visibility_off_rounded,
    'Diğer cihaz görünmüyor',
    [
      'LFT iki cihazda da açık ve ikisi aynı Wi-Fi ağında olmalı. Misafir '
          'ağları ve bazı iş yeri ağları cihazların birbirini görmesine izin '
          'vermez.',
      'VPN açıksa kapatıp dene. Yine olmazsa "IP ile ekle" de ve diğer '
          'cihazın adının altında yazan adresi gir.',
      if (_phone)
        'Bilgisayar seni görüyor ama gönderemiyorsan orada Windows Güvenlik '
            'Duvarı engelliyor olabilir; bilgisayardaki LFT bunu söyler ve '
            'izin düğmesi gösterir.'
      else
        'Windows Güvenlik Duvarı LFT\'yi engelliyorsa ana sayfada bir uyarı '
            've izin düğmesi çıkar.',
    ],
  ),
  (
    Icons.folder_rounded,
    'Gelen dosyalar nerede?',
    [
      _phone
          ? 'İndirilenler içindeki LFT klasöründe. Fotoğraf ve videolar '
                'galeride de görünür.'
          : 'İndirilenler içindeki LFT klasöründe. Ayarlardan başka bir klasör '
                'seçebilirsin.',
      'Her seferinde kendin seçmek istersen ayarlardan "Klasörü her zaman '
          'sor"u aç. Kabul ederken klasörü sorar.',
      'Aynı adda bir dosya varsa üstüne yazılmaz, yenisinin sonuna numara '
          'eklenir.',
    ],
  ),
  (
    Icons.done_all_rounded,
    'Sormadan kabul',
    [
      'Kendi cihazlarından geleni her seferinde onaylamak istemiyorsan '
          'ayarlardan o cihazı aç, ya da istek gelince "Bu cihazdan hep '
          'sormadan kabul et"i işaretle.',
      '"Herkesten" seçeneğini yalnızca güvendiğin bir ağda aç.',
    ],
  ),
  (
    Icons.qr_code_2_rounded,
    'LFT kurulu olmayan cihaz',
    [
      'Bir şey seçip "Link ya da karekodla gönder" de. Diğer cihaz karekodu '
          'okutur ya da adresi tarayıcıya yazar ve indirir. Aynı sayfadan sana '
          'da dosya yükleyebilir; gelenler önce sana sorulur.',
      'Link kapatınca çalışmaz olur. Şifreli değildir, gizli dosyalar için '
          'iki cihaza da LFT kur.',
    ],
  ),
  (
    Icons.content_paste_go_rounded,
    'Ortak pano',
    [
      'Ayarlardan bir cihaz için açınca, birinde kopyaladığın metni diğerinde '
          'yapıştırırsın. Karşı tarafın da onaylaması gerekir.',
      'Bilgisayarda kopyalanan kendiliğinden gider. Android arka planda panoyu '
          'okutmaz; telefondakini "Panoyu gönder"e dokunarak yollarsın.',
    ],
  ),
  (
    Icons.notifications_active_rounded,
    'LFT kapalıyken almak',
    [
      if (_phone) ...[
        'Ayarlardan "Arka planda çalış"ı aç. Sürekli bir bildirim görünür ve '
            'gelen istekleri oradan yanıtlarsın.',
        'Xiaomi, Redmi ve POCO gibi telefonlar arka plandaki uygulamaları '
            'kapatabilir. Uygulama bilgilerinden LFT için "Otomatik '
            'başlatma"yı aç.',
      ] else
        'Ayarlardan "Arka planda çalış"ı aç. Pencereyi kapatınca LFT saatin '
            'yanında kalır. "Bilgisayarla birlikte aç" ile her açılışta '
            'kendiliğinden başlar.',
    ],
  ),
  (
    Icons.bolt_rounded,
    'Daha hızlı göndermek',
    [
      if (_phone)
        'Başka bir uygulamada Paylaş\'a dokun; en çok gönderdiğin cihazlar '
            'doğrudan listede çıkar. LFT simgesine uzun basınca da '
            'görünürler.'
      else ...[
        'Dosyaları pencereye sürükleyip bırak, ya da Windows\'un Paylaş '
            'penceresinden LFT\'yi seç.',
        'Ayarlardan "Sağ tık menüsüne ekle"yi açarsan dosyaya sağ tıklayıp en '
            'çok gönderdiğin cihaza tek adımda yollarsın.',
      ],
    ],
  ),
  if (!_phone)
    (
      Icons.auto_awesome_rounded,
      'Claude ile göndermek',
      [
        'Claude Code kullanıyorsan "lft-gonder" becerisini kur. "Bunu lft ig" '
            'yazınca Claude hazırladığı dosyayı diğer cihazına yollar ve '
            'ulaşıp ulaşmadığını söyler.',
        'Kurulumu projenin GitHub sayfasındaki README\'de yazar.',
      ],
    ),
  (
    Icons.lock_rounded,
    'Güvenli mi?',
    [
      'Dosyalar doğrudan cihazdan cihaza gider, internete çıkmaz. Aktarım '
          'şifrelidir ve cihazlar birbirini değişmeyen bir anahtarla tanır; '
          'başka bir cihaz aynı adı alsa da onun yerine geçemez.',
      'Şifresiz olan tek yol tarayıcı linkidir. Ayarlardan dosya şifrelemeyi '
          'iki cihazda da kapatırsan dosyalar da şifresiz gider.',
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
