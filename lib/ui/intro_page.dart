import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';

import '../core/language.dart';
import '../app_controller.dart';
import 'mark.dart';
import 'progress.dart';
import 'shapes.dart';
import 'theme.dart';

/// Üç kısa sayfalık tanıtım. İlk açılışta kendiliğinden, sonra yardımdan açılır.
class IntroPage extends StatefulWidget {
  const IntroPage({super.key, required this.app});

  final AppController app;

  /// [first], uygulama açılırken gösterildiğidir: ana sayfa bir an görünüp
  /// üstüne tanıtım kaymasın.
  static Route<void> route(AppController app, {bool first = false}) =>
      PageRouteBuilder(
        transitionDuration: first ? Duration.zero : Motion.medium,
        reverseTransitionDuration: Motion.medium,
        pageBuilder: (_, _, _) => IntroPage(app: app),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      );

  @override
  State<IntroPage> createState() => _IntroPageState();
}

class _IntroPageState extends State<IntroPage> {
  final _pages = PageController();
  int _page = 0;

  static List<({Widget picture, String title, String text})> get _steps => [
    (
      picture: const _MeetPicture(),
      title: tr('Cihazlar birbirini bulur', 'Devices find each other'),
      text: tr(
        'LFT\'yi diğer cihazda da aç. İkisi aynı Wi-Fi ağındaysa birkaç '
            'saniye içinde listede görünür. Hesap, sunucu ya da internet '
            'gerekmez.',
        'Open LFT on the other device too. If both are on the same Wi-Fi network, it shows up in the list within seconds. No account, server or internet needed.',
      ),
    ),
    (
      picture: const _SendPicture(),
      title: tr(
        'Seç, sonra cihaza ${Platform.isAndroid ? 'dokun' : 'tıkla'}',
        'Pick, then ${Platform.isAndroid ? 'tap' : 'click'} a device',
      ),
      text: Platform.isAndroid
          ? tr(
              'Dosya, fotoğraf ya da metin seç, sonra cihaza dokun. Karşı taraf '
                  'kabul edince gider. Başka uygulamaların Paylaş menüsünde de '
                  'LFT var.',
              'Pick a file, photo or text, then tap a device. It is sent once the other side accepts. You will also find LFT in the Share menu of other apps.',
            )
          : tr(
              'Dosya, klasör ya da metin seç, sonra cihaza tıkla. Karşı taraf '
                  'kabul edince gider. Dosyaları pencereye sürükleyip '
                  'bırakabilirsin de.',
              'Pick a file, folder or text, then click a device. It is sent once the other side accepts. You can also drag files into the window.',
            ),
    ),
    (
      picture: const _LinkPicture(),
      title: tr('LFT\'si olmayan da alır', 'Works without LFT too'),
      text: tr(
        'Link ya da karekodla, tarayıcısı olan her cihazla dosya '
            'alışverişi yaparsın. Sormadan kabul, ortak pano ve arka planda '
            'çalışma kapalı gelir; istersen ayarlardan açarsın.',
        'With a link or QR code you can exchange files with any device that has a browser. Accepting without asking, the shared clipboard and running in the background are off until you turn them on in settings.',
      ),
    ),
  ];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int page) {
    final duration = Motion.of(context, Motion.long);
    duration == Duration.zero
        ? _pages.jumpToPage(page)
        : _pages.animateToPage(page, duration: duration, curve: Motion.enter);
  }

  void _close() => Navigator.pop(context);

  @override
  Widget build(BuildContext context) {
    final last = _page == _steps.length - 1;
    // Geniş pencerede yazıyla düğmeler birbirinden kopmasın.
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return PopScope(
      // Geri tuşuyla çıkan da görmüş sayılır.
      onPopInvokedWithResult: (popped, _) {
        if (popped && !widget.app.introSeen) widget.app.finishIntro();
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 560,
                maxHeight: wide ? 680 : double.infinity,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: _Fading(
                        visible: !last,
                        child: TextButton(
                          onPressed: _close,
                          child: Text(tr('Atla', 'Skip')),
                        ),
                      ),
                    ),
                    Expanded(
                      child: PageView.builder(
                        controller: _pages,
                        itemCount: _steps.length,
                        onPageChanged: (page) => setState(() => _page = page),
                        itemBuilder: _step,
                      ),
                    ),
                    const SizedBox(height: 20),
                    _dots(context),
                    const SizedBox(height: 24),
                    LayoutBuilder(
                      builder: (context, constraints) => Row(
                        children: [
                          // İlk sayfadan sonra yandan açılır.
                          ClipRect(
                            child: AnimatedAlign(
                              duration: Motion.of(context, Motion.medium),
                              curve: Motion.enter,
                              alignment: Alignment.centerLeft,
                              widthFactor: _page > 0 ? 1 : 0,
                              child: _Fading(
                                visible: _page > 0,
                                child: Container(
                                  width: (constraints.maxWidth + 8) / 2,
                                  padding: const EdgeInsets.only(right: 8),
                                  child: FilledButton.tonal(
                                    onPressed: () => _go(max(0, _page - 1)),
                                    child: Text(tr('Geri', 'Back')),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: FilledButton(
                              onPressed: last ? _close : () => _go(_page + 1),
                              child: Text(
                                last
                                    ? tr('Başla', 'Start')
                                    : tr('Devam', 'Next'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _step(BuildContext context, int index) {
    final theme = Theme.of(context);
    final (:picture, :title, :text) = _steps[index];
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        // Yazıların boyu ne olursa olsun başlıklar bütün sayfalarda aynı
        // yükseklikte durur; sayfa değişirken zıplamazlar.
        padding: EdgeInsets.only(
          top: max(0, (constraints.maxHeight - 390) / 2),
        ),
        child: Column(
          children: [
            ExcludeSemantics(child: SizedBox(height: 200, child: picture)),
            const SizedBox(height: 32),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium,
            ),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                height: 1.45,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dots(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: tr(
        'Sayfa ${_page + 1} / ${_steps.length}',
        'Page ${_page + 1} of ${_steps.length}',
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          for (var i = 0; i < _steps.length; i++)
            AnimatedContainer(
              duration: Motion.of(context, Motion.medium),
              curve: Motion.enter,
              width: i == _page ? 28 : 8,
              height: 8,
              decoration: BoxDecoration(
                color: i == _page ? scheme.primary : scheme.outline,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
        ],
      ),
    );
  }
}

/// Belirip kaybolur; görünmezken yerini korur ama basılamaz, okunmaz.
class _Fading extends StatelessWidget {
  const _Fading({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: ExcludeFocus(
      excluding: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: Motion.of(context, Motion.short),
          child: child,
        ),
      ),
    ),
  );
}

/// Telefon ile bilgisayar, aralarında LFT.
class _MeetPicture extends StatelessWidget {
  const _MeetPicture();

  @override
  Widget build(BuildContext context) => const FittedBox(
    child: Row(
      spacing: 20,
      children: [
        DeviceShape(
          deviceId: 'd',
          platform: 'android',
          size: 112,
          highlighted: true,
        ),
        SearchingMark(size: 72),
        DeviceShape(deviceId: 'h', platform: 'windows', size: 112),
      ],
    ),
  );
}

/// Seçilen dosya ve gittiği cihaz.
class _SendPicture extends StatelessWidget {
  const _SendPicture();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FittedBox(
      child: Row(
        spacing: 20,
        children: [
          Container(
            width: 104,
            height: 128,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(28),
            ),
            child: Icon(
              Icons.image_rounded,
              size: 48,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 96, child: WavyProgress(value: 0.6)),
          const DeviceShape(
            deviceId: 'h',
            platform: 'windows',
            size: 128,
            busy: true,
          ),
        ],
      ),
    );
  }
}

/// Karekod okutan bir tarayıcı.
class _LinkPicture extends StatelessWidget {
  const _LinkPicture();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = scheme.received;
    return FittedBox(
      child: Row(
        spacing: 20,
        children: [
          Container(
            width: 128,
            height: 128,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(28),
            ),
            child: Icon(Icons.qr_code_2_rounded, size: 84, color: foreground),
          ),
          Container(
            width: 104,
            height: 128,
            decoration: BoxDecoration(
              color: scheme.surfaceBright,
              borderRadius: BorderRadius.circular(28),
            ),
            child: Icon(
              Icons.web_asset_rounded,
              size: 48,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
