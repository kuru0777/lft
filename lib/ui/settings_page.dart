import 'dart:io';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../known_devices.dart';
import 'parts.dart';
import 'shapes.dart';

/// Ayarlar ve yardım: ortada, okunur genişlikte tek sütun; başlık onunla
/// hizalıdır.
class ColumnPage extends StatelessWidget {
  const ColumnPage({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  static const _width = 632.0;

  @override
  Widget build(BuildContext context) {
    final side = ((MediaQuery.sizeOf(context).width - _width) / 2).clamp(
      0.0,
      double.infinity,
    );
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 56 + side,
        leading: Padding(
          padding: EdgeInsets.only(left: side),
          child: const BackButton(),
        ),
        titleSpacing: 4,
        title: Text(title),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: SoftEdges(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16 + side,
              0,
              16 + side,
              32 + MediaQuery.paddingOf(context).bottom,
            ),
            children: children,
          ),
        ),
      ),
    );
  }
}

/// Her ayar dokunulduğu anda geçerli olur; ad, sayfadan çıkınca kaydedilir.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.app});

  final AppController app;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _name = TextEditingController(text: widget.app.node.name);

  AppController get _app => widget.app;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) _app.refreshShell();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (_, _) => _app.rename(_name.text),
    child: ListenableBuilder(
      listenable: _app,
      builder: (context, _) =>
          ColumnPage(title: 'Ayarlar', children: _content(context)),
    ),
  );

  List<Widget> _content(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final node = _app.node;
    final devices = _app.listedDevices;
    final addresses = node.discovery.localAddresses;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(28),
      borderSide: BorderSide.none,
    );
    return [
      const _Heading('Cihaz adı'),
      TextField(
        controller: _name,
        maxLength: 48,
        textInputAction: TextInputAction.done,
        onSubmitted: _app.rename,
        style: text.titleMedium,
        decoration: InputDecoration(
          counterText: '',
          contentPadding: const EdgeInsets.symmetric(
            // Çerçeve 4 daha ekler; ad, altındaki adresle aynı hizada durur.
            horizontal: 16,
            vertical: 18,
          ),
          border: border,
          focusedBorder: border.copyWith(
            borderSide: BorderSide(
              color: Theme.of(context).colorScheme.primary,
              width: 2,
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
        child: SelectableText(
          addresses.isEmpty
              ? 'Ağ bağlantısı yok'
              : 'IP adresi: ${addresses.join(', ')}',
          style: text.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      const _Heading('Sormadan kabul et'),
      SegmentedList(
        children: [
          _Switch(
            key: const ValueKey('herkes'),
            title: 'Herkesten',
            detail: 'Aynı ağdaki herkes sana sormadan dosya gönderebilir.',
            value: _app.acceptAll,
            onChanged: _app.setAcceptAll,
          ),
          for (final device in devices)
            _Switch(
              key: ValueKey(device.id),
              device: device,
              title: device.name,
              value: _app.acceptAll || device.autoAccept,
              onChanged: _app.acceptAll
                  ? null
                  : (on) => _app.setAutoAccept(device, on),
            ),
          if (devices.isEmpty)
            const _Note(
              'Cihaz cihaz seçmek için diğer cihazda LFT\'yi aç; burada '
              'görünür.',
              key: ValueKey('yok'),
            ),
        ],
      ),
      const _Heading('Alınan dosyalar'),
      SegmentedList(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(node.saveDirectory, style: text.bodyLarge),
                const SizedBox(height: 4),
                // Düğmenin yazısı, üstündeki yolla aynı hizada başlasın.
                Transform.translate(
                  offset: const Offset(-12, 0),
                  child: Wrap(
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(
                          alignment: Alignment.centerLeft,
                        ),
                        onPressed: _app.openFolder,
                        child: const Text('Aç'),
                      ),
                      if (Platform.isWindows)
                        TextButton(
                          onPressed: _app.chooseFolder,
                          child: const Text('Klasörü değiştir'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _Switch(
            title: 'Klasörü her zaman sor',
            detail:
                'Nereye kaydedileceğini kabul ederken seçersin. Sormadan kabul '
                'edilenler yine yukarıdaki klasöre gelir.',
            value: _app.askFolder,
            onChanged: _app.setAskFolder,
          ),
        ],
      ),
      const _Heading('Ortak pano'),
      SegmentedList(
        children: [
          _Note(
            node.platform == 'windows'
                ? 'Burada kopyaladığın metni seçtiğin cihazda yapıştırırsın. '
                      'Telefondan "Panoyu gönder" dediğin de buraya gelir.'
                : 'Bilgisayarda kopyaladığın metni burada yapıştırırsın. '
                      'Buradakini yollamak için ana sayfadaki ya da '
                      'bildirimdeki "Panoyu gönder"e dokun.',
            key: const ValueKey('açıklama'),
          ),
          for (final device in devices)
            _Switch(
              key: ValueKey(device.id),
              device: device,
              title: device.name,
              detail:
                  device.sharesClipboard &&
                      _app.clipboard.refused.contains(device.id)
                  ? 'Orada henüz açılmadı'
                  : null,
              value: device.sharesClipboard,
              onChanged: (on) => _app.setSharesClipboard(device, on),
            ),
          if (devices.isEmpty)
            const _Note(
              'Şu an seçilecek cihaz yok. Diğer cihazda LFT\'yi aç.',
              key: ValueKey('yok'),
            ),
        ],
      ),
      const _Heading('Arka plan'),
      SegmentedList(
        children: [
          _Switch(
            title: 'Arka planda çalış',
            detail: Platform.isWindows
                ? 'Pencereyi kapatınca LFT saatin yanında açık kalır.'
                : 'LFT kapalıyken de dosya gelir. Sürekli bir bildirim '
                      'görünür.',
            value: _app.background,
            onChanged: _app.setBackground,
          ),
          if (Platform.isWindows)
            _Switch(
              title: 'Bilgisayarla birlikte aç',
              detail: _app.background
                  ? 'Pencere açılmadan, saatin yanında başlar.'
                  : 'Önce arka planda çalışmayı aç.',
              value: _app.shell.autostart,
              onChanged: _app.background ? _app.setAutostart : null,
            ),
        ],
      ),
      if (Platform.isWindows) ...[
        const _Heading('Dosya Gezgini'),
        SegmentedList(
          children: [
            _Switch(
              title: 'Sağ tık menüsüne ekle',
              detail:
                  'Dosyaya sağ tıklayıp "LFT ile gönder" diyebilirsin. En '
                  'çok gönderdiğin cihaz da ayrıca çıkar. Windows 11\'de '
                  '"Diğer seçenekleri göster" altındadır.',
              value: _app.shell.menu,
              onChanged: _app.setShellMenu,
            ),
          ],
        ),
      ],
      const _Heading('Güvenlik'),
      SegmentedList(
        children: [
          _Switch(
            title: 'Dosyaları şifrele',
            detail:
                'Açık kalsın, hızı neredeyse hiç etkilemez. İki cihazda da '
                'kapatırsan aynı ağdaki biri dosyaları görebilir ve '
                'değiştirebilir.',
            value: node.encryptFiles,
            onChanged: _app.setEncryptFiles,
          ),
        ],
      ),
    ];
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 24, 8, 10),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _Switch extends StatelessWidget {
  const _Switch({
    super.key,
    required this.title,
    this.detail,
    this.device,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? detail;

  /// Verilirse başında, ana sayfadaki şekliyle durur.
  final KnownDevice? device;
  final bool value;

  /// Null ise satır soluktur.
  final void Function(bool on)? onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.fromLTRB(device == null ? 20 : 16, 8, 16, 8),
    horizontalTitleGap: 14,
    secondary: switch (device) {
      final device? => DeviceShape(
        deviceId: device.id,
        platform: device.platform,
        size: RoundIcon.size,
      ),
      null => null,
    },
    title: Text(
      title,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: onChanged == null ? Theme.of(context).disabledColor : null,
      ),
    ),
    // Kapalı satırda da okunsun; neden kapalı olduğu çoğu kez burada yazar.
    subtitle: detail == null
        ? null
        : Text(
            detail!,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
    value: value,
    onChanged: onChanged,
  );
}
