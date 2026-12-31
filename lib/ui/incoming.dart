import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/language.dart';
import '../app_controller.dart';
import '../core/models.dart';
import 'format.dart';
import 'parts.dart';
import 'shapes.dart';
import 'theme.dart';

/// Gelen istek ve metinler, açık olan sayfa ne olursa olsun en üstte. Durumdan
/// çizildiği için gönderen vazgeçince kendiliğinden kapanır.
class IncomingLayer extends StatefulWidget {
  const IncomingLayer({super.key, required this.app, required this.child});

  final AppController app;

  /// Arkada kalan sayfa.
  final Widget child;

  /// Şu an yanıt bekleyen bir pencere var mı?
  static bool isOpen(AppController app) =>
      app.node.pendingOffer != null ||
      app.texts.isNotEmpty ||
      app.clipboard.requests.isNotEmpty;

  @override
  State<IncomingLayer> createState() => _IncomingLayerState();
}

class _IncomingLayerState extends State<IncomingLayer> {
  /// "Hep kabul et" işaretlenen istek; sonraki isteğe işaret taşınmaz.
  Transfer? _always;

  AppController get app => widget.app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    child: widget.child,
    builder: (context, page) {
      final panel = _panel(context);
      return Stack(
        fit: StackFit.expand,
        children: [
          // Klavye ve ekran okuyucu arkadaki sayfada gezinmesin.
          ExcludeFocus(
            excluding: panel != null,
            child: ExcludeSemantics(excluding: panel != null, child: page),
          ),
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.short),
            // Kapanmakta olan pencereye bir daha basılamasın.
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [
                for (final child in previous)
                  IgnorePointer(child: ExcludeFocus(child: child)),
                ?current,
              ],
            ),
            child: panel,
          ),
        ],
      );
    },
  );

  Widget? _panel(BuildContext context) {
    final theme = Theme.of(context);
    if (app.node.pendingOffer case final offer?) {
      final many = offer.files.length > 1;
      final size = formatBytes(offer.totalBytes);
      final note = offer.note;
      return _Panel(
        key: ValueKey(offer.id),
        peer: offer.peer,
        title: offer.peer.name,
        subtitle: tr(
          '${note != null ? 'Metin ve ' : ''}'
              '${many
                  ? countFiles(offer.files.length)
                  : note != null
                  ? 'bir dosya'
                  : 'Bir dosya'} '
              'göndermek istiyor, $size${offer.viaLink ? ', linkten' : ''}',
          'Wants to send ${note != null ? 'text and ' : ''}'
              '${many ? countFiles(offer.files.length) : 'a file'}'
              ', $size${offer.viaLink ? ', from the link' : ''}',
        ),
        content: SliverMainAxisGroup(
          slivers: [
            if (note != null)
              SliverToBoxAdapter(
                child: _Note(text: note, onCopy: () => app.copyNote(note)),
              ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              sliver: SliverList.builder(
                itemCount: offer.files.length,
                itemBuilder: (context, index) => FileRow.of(offer.files[index]),
              ),
            ),
          ],
        ),
        // Tarayıcının kim olduğu bilinemez, sonradan tanınamaz.
        option: offer.viaLink
            ? null
            : CheckboxListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                horizontalTitleGap: 0,
                controlAffinity: ListTileControlAffinity.leading,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                title: Text(
                  tr(
                    'Bu cihazdan hep sormadan kabul et',
                    'Always accept from this device',
                  ),
                ),
                value: _always == offer,
                onChanged: (on) => setState(() => _always = on! ? offer : null),
              ),
        secondary: (tr('Reddet', 'Decline'), () => app.node.decline(offer)),
        primary: (
          app.askFolder
              ? tr('Klasör seç', 'Choose folder')
              : tr('Kabul et', 'Accept'),
          () => app.acceptOffer(offer, always: _always == offer),
        ),
      );
    }
    if (app.texts.firstOrNull case final text?) {
      final long = text.text.length > _shownText;
      return _Panel(
        key: ObjectKey(text),
        peer: text.from,
        title: text.from.name,
        subtitle: long
            ? tr(
                'Metin gönderdi; başı görünüyor, hepsi kopyalanır',
                'Sent you text. You see the start, Copy takes all of it',
              )
            : tr('Metin gönderdi', 'Sent you text'),
        content: SliverPadding(
          padding: const EdgeInsets.all(18),
          sliver: SliverToBoxAdapter(
            child: SelectableText(
              _shorten(text.text),
              style: theme.textTheme.bodyLarge,
            ),
          ),
        ),
        secondary: (tr('Kapat', 'Close'), () => app.dismissText(text)),
        primary: (
          tr('Kopyala', 'Copy'),
          () async {
            await Clipboard.setData(ClipboardData(text: text.text));
            app.dismissText(text);
          },
        ),
      );
    }
    if (app.clipboard.requests.firstOrNull case final peer?) {
      return _Panel(
        key: ObjectKey(peer),
        peer: peer,
        title: peer.name,
        subtitle: tr(
          'Ortak pano açmak istiyor',
          'Wants to share the clipboard',
        ),
        content: SliverPadding(
          padding: const EdgeInsets.all(18),
          sliver: SliverToBoxAdapter(
            child: Text(
              tr(
                'Bir cihazda kopyaladığın metni diğerinde yapıştırırsın. '
                    'Telefondakini göndermek için "Panoyu gönder"e dokunman '
                    'gerekir. Ayarlardan kapatabilirsin.',
                'Text you copy on one device can be pasted on the other. To send from the phone, tap "Send clipboard" there. You can turn this off in settings.',
              ),
              style: theme.textTheme.bodyLarge,
            ),
          ),
        ),
        secondary: (
          tr('Şimdi değil', 'Not now'),
          () => app.answerClipRequest(peer, accept: false),
        ),
        primary: (
          tr('Aç', 'Turn on'),
          () => app.answerClipRequest(peer, accept: true),
        ),
      );
    }
    return null;
  }
}

/// Çok uzun metnin tamamını ekrana dizmek uygulamayı dondururdu.
const _shownText = 10000;

String _shorten(String text) =>
    text.length > _shownText ? '${text.substring(0, _shownText)}…' : text;

/// Dosyaların üstünde, onlarla gelen metin.
class _Note extends StatelessWidget {
  const _Note({required this.text, required this.onCopy});

  final String text;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: SelectableText(
            _shorten(text),
            style: theme.textTheme.bodyLarge,
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onCopy,
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(tr('Metni kopyala', 'Copy the text')),
          ),
        ),
        Divider(
          height: 1,
          indent: 16,
          endIndent: 16,
          color: theme.colorScheme.outlineVariant,
        ),
      ],
    );
  }
}

typedef _Choice = (String label, VoidCallback onPressed);

class _Panel extends StatelessWidget {
  const _Panel({
    super.key,
    required this.peer,
    required this.title,
    this.subtitle,
    required this.content,
    this.option,
    required this.secondary,
    required this.primary,
  });

  final Peer peer;
  final String title;
  final String? subtitle;

  /// Binlerce dosya olabilir; yalnızca görünenler kurulsun diye sliver.
  final Widget content;
  final Widget? option;

  /// Hiçbir şeyi değiştirmeyen seçenek; Esc de bunu yapar.
  final _Choice secondary;
  final _Choice primary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Düğmeler hep görünür; kalan her şey, yazılar büyütülmüşse ya da liste
    // uzunsa birlikte kayar.
    final panel = Material(
      color: scheme.modal,
      borderRadius: BorderRadius.circular(36),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SoftEdges(
              color: scheme.modal,
              bottom: true,
              child: CustomScrollView(
                shrinkWrap: true,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        children: [
                          DeviceShape(
                            deviceId: peer.id,
                            platform: peer.platform,
                            size: 88,
                          ),
                          const SizedBox(height: 18),
                          Text(
                            title,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineSmall,
                          ),
                          if (subtitle case final subtitle?) ...[
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    sliver: DecoratedSliver(
                      decoration: BoxDecoration(
                        color: scheme.surfaceBright,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      sliver: content,
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 8)),
                ],
              ),
            ),
          ),
          if (option case final option?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: option,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: secondary.$2,
                    child: Text(secondary.$1, textAlign: TextAlign.center),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: primary.$2,
                    child: Text(primary.$1, textAlign: TextAlign.center),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): secondary.$2,
      },
      child: FocusScope(
        autofocus: true,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: title,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ModalBarrier(dismissible: false, color: Colors.black54),
              SafeArea(
                minimum: const EdgeInsets.all(16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: TweenAnimationBuilder(
                      tween: Tween(begin: 0.92, end: 1.0),
                      duration: Motion.of(context, Motion.long),
                      curve: Motion.enter,
                      builder: (context, scale, child) =>
                          Transform.scale(scale: scale, child: child),
                      child: panel,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
