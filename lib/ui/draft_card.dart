import 'package:flutter/material.dart';

import '../core/language.dart';
import '../app_controller.dart';
import 'dialogs.dart';
import 'format.dart';
import 'parts.dart';
import 'progress.dart';
import 'theme.dart';

/// Gönderilecek şeyin toplandığı büyük alan.
class DraftCard extends StatelessWidget {
  const DraftCard({
    super.key,
    required this.app,
    required this.dragging,
    required this.onAdd,
  });

  final AppController app;

  /// Pencerenin üstünde dosya sürükleniyor.
  final bool dragging;
  final void Function(DraftSource source) onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = dragging ? scheme.onPrimary : scheme.onPrimaryContainer;
    final draft = app.draft;
    // Kapanırken de kendi listesini göstersin, o an boşalanı değil.
    final files = List.of(draft.files);
    final text = draft.text;
    final busy = draft.preparing || app.seeking != null;

    final title = dragging
        ? tr('Bırak, ekleyeyim', 'Drop to add')
        : app.seeking != null
        ? tr('${app.seeking} aranıyor', 'Looking for ${app.seeking}')
        : draft.preparing
        ? tr('Hazırlanıyor', 'Getting ready')
        : files.isNotEmpty
        ? '${text == null ? '' : tr('Metin ve ', 'Text and ')}'
              '${countFiles(files.length)}, ${formatBytes(draft.bytes)}'
        : text != null
        ? tr('Metin hazır', 'Text is ready')
        : tr('Ne gönderelim?', 'What to send?');

    return AnimatedContainer(
      duration: Motion.of(context, Motion.short),
      curve: Motion.enter,
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      decoration: BoxDecoration(
        color: dragging ? scheme.primary : scheme.primaryContainer,
        borderRadius: BorderRadius.circular(dragging ? 56 : 36),
      ),
      child: UnfoldColumn(
        children: [
          Row(
            key: const ValueKey('başlık'),
            children: [
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: foreground,
                      ),
                    ),
                  ),
                ),
              ),
              if (draft.isNotEmpty || draft.preparing)
                IconButton(
                  tooltip: tr('Vazgeç', 'Cancel'),
                  color: foreground,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: draft.clear,
                ),
            ],
          ),
          if (text != null)
            _Inset(
              key: const ValueKey('metin'),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        text,
                        maxLines: files.isEmpty ? 5 : 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: scheme.cardInsetText,
                        ),
                      ),
                    ),
                  ),
                  // Tek başınayken başlıktaki çarpı yeter.
                  if (files.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: IconButton(
                        tooltip: tr('Metni çıkar', 'Remove the text'),
                        iconSize: 18,
                        color: scheme.cardInsetMuted,
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => draft.text = null,
                      ),
                    ),
                ],
              ),
            ),
          if (files.isNotEmpty)
            _Inset(
              key: const ValueKey('dosyalar'),
              child: AnimatedSize(
                duration: Motion.of(context, Motion.short),
                curve: Motion.enter,
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  // Yarım satır görünsün ki listenin sürdüğü anlaşılsın.
                  constraints: const BoxConstraints(maxHeight: 222),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: files.length,
                    itemBuilder: (context, index) => FileRow(
                      name: files[index].name,
                      size: files[index].size,
                      color: scheme.cardInsetText,
                      mutedColor: scheme.cardInsetMuted,
                      preview: files.length > 20
                          ? null
                          : previewOf(files[index]),
                      onRemove: () => draft.remove(files[index]),
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            key: const ValueKey('düğmeler'),
            padding: const EdgeInsets.only(top: 16),
            child: _Buttons(
              hasText: text != null,
              // Bir şey seçiliyken sıradaki iş cihazı seçmektir.
              emphasize: draft.isEmpty,
              onPressed: draft.preparing ? null : onAdd,
            ),
          ),
          if (busy)
            Padding(
              key: const ValueKey('bekleme'),
              padding: const EdgeInsets.only(top: 16),
              child: WavyProgress(value: null, track: scheme.cardTrack),
            ),
        ],
      ),
    );
  }
}

class _Inset extends StatelessWidget {
  const _Inset({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Material(
      color: Theme.of(context).colorScheme.cardInset,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );
}

class _Buttons extends StatelessWidget {
  const _Buttons({
    required this.hasText,
    required this.emphasize,
    required this.onPressed,
  });

  final bool hasText;
  final bool emphasize;
  final void Function(DraftSource source)? onPressed;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Dar ekranda simge yazının üstünde durur.
      final tall = constraints.maxWidth < 400;
      final buttons = [
        for (final source in DraftSource.available)
          _button(context, source, tall),
      ];
      return tall
          ? Row(
              spacing: 8,
              children: [for (final button in buttons) Expanded(child: button)],
            )
          : Wrap(spacing: 8, runSpacing: 8, children: buttons);
    },
  );

  Widget _button(BuildContext context, DraftSource source, bool tall) {
    final scheme = Theme.of(context).colorScheme;
    final main = emphasize && source == DraftSource.files;
    final style = FilledButton.styleFrom(
      backgroundColor: main ? null : scheme.onCardButton,
      foregroundColor: main ? null : scheme.onCardButtonText,
      padding: tall
          ? const EdgeInsets.symmetric(horizontal: 8, vertical: 14)
          : null,
    );
    final onTap = onPressed == null ? null : () => onPressed!(source);
    final editing = hasText && source == DraftSource.text;
    // Düzenlemeyi kalem simgesi anlatır; uzun ad düğmeyi alt satıra iterdi.
    final label = editing || emphasize || tall
        ? source.label
        : tr('${source.label} ekle', 'Add ${source.label.toLowerCase()}');
    final icon = editing ? Icons.edit_rounded : source.icon;
    if (!tall) {
      return FilledButton.icon(
        style: style,
        onPressed: onTap,
        icon: Icon(icon, size: 20),
        label: Text(label),
      );
    }
    return FilledButton(
      style: style,
      onPressed: onTap,
      child: Column(
        spacing: 6,
        children: [
          Icon(icon, size: 24),
          // Yazı büyütülmüşse sığmayan ad kesilmesin.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, maxLines: 1, softWrap: false),
          ),
        ],
      ),
    );
  }
}
