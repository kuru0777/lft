import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/language.dart';
import '../app_controller.dart';
import '../core/models.dart';
import '../native.dart';
import '../pasted_files.dart';
import 'format.dart';
import 'parts.dart';

/// Gönderilecek şeyin nereden geleceği.
enum DraftSource {
  files(Icons.insert_drive_file_rounded),
  media(Icons.photo_library_rounded),
  folder(Icons.folder_rounded),
  text(Icons.article_rounded);

  const DraftSource(this.icon);

  final IconData icon;

  String get label => switch (this) {
    files => tr('Dosya', 'File'),
    media => tr('Fotoğraf', 'Photo'),
    folder => tr('Klasör', 'Folder'),
    text => tr('Metin', 'Text'),
  };

  static List<DraftSource> get available => [
    files,
    if (Platform.isAndroid) media else folder,
    text,
  ];
}

/// Dokunulan cihaza neyin gideceğini sorar: dar ekranda alttan açılan liste,
/// geniş pencerede diğerleri gibi ortada bir kutu.
Future<DraftSource?> askDraftSource(BuildContext context, Peer peer) {
  final title = tr(
    '${peer.name} cihazına ne gönderelim?',
    'What do you want to send to ${peer.name}?',
  );
  if (MediaQuery.sizeOf(context).width >= 600) {
    return showDialog<DraftSource>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 380, child: _sources(context)),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Vazgeç', 'Cancel')),
          ),
        ],
      ),
    );
  }
  return showModalBottomSheet<DraftSource>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
              child: Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            _sources(context),
          ],
        ),
      ),
    ),
  );
}

Widget _sources(BuildContext context) => SegmentedList(
  children: [
    for (final source in DraftSource.available)
      ActionRow(
        icon: source.icon,
        title: source.label,
        onTap: () => Navigator.pop(context, source),
      ),
  ],
);

/// Yazılan metin ve yanına yapıştırılanlar.
typedef Composed = ({String text, List<LocalFile> files});

/// Metin yazdırır; panodaki görsel ve dosyalar da yanına yapıştırılabilir.
/// [Composed] döndürür.
class ComposeTextDialog extends StatefulWidget {
  const ComposeTextDialog({super.key, this.initial, this.sendsNow = false});

  final String? initial;

  /// Cihaz önceden seçildi; onaylanınca metin hemen gider.
  final bool sendsNow;

  @override
  State<ComposeTextDialog> createState() => _ComposeTextDialogState();
}

class _ComposeTextDialogState extends State<ComposeTextDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  final List<LocalFile> _files = [];

  /// Yapıştırılanlar okunuyor.
  bool _reading = false;
  String? _problem;

  Future<void> _paste() async {
    final (:text, :files) = await Native.readClip();
    if (!mounted) return;
    setState(() => _problem = null);
    if (files != null) return _attach(files);
    if (text == null || text.isEmpty) {
      setState(
        () => _problem = tr(
          'Panoda yapıştırılacak bir şey yok.',
          'There is nothing to paste on the clipboard.',
        ),
      );
      return;
    }
    final value = _text.value;
    // İmlecin yerine; yazılmış olan silinmez.
    _text.value = value.replaced(
      value.selection.isValid
          ? value.selection
          : TextRange.collapsed(value.text.length),
      text,
    );
  }

  Future<void> _attach(Future<List<LocalFile>> Function() read) async {
    if (_reading) return;
    setState(() => _reading = true);
    var added = const <LocalFile>[];
    try {
      added = await read();
    } on Object catch (error) {
      debugPrint('Yapıştırılamadı: $error');
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      final known = {for (final file in _files) file.path};
      _files.addAll(added.where((file) => known.add(file.path)));
      if (added.isEmpty) {
        _problem = tr(
          'Panodaki dosya okunamadı.',
          'Could not read the file on the clipboard.',
        );
      }
    });
  }

  /// Android klavyesinin kendi panosundan ya da GIF bölümünden eklenen.
  void _onInserted(KeyboardInsertedContent content) {
    final data = content.data;
    if (data == null) return;
    unawaited(
      _attach(
        () async => [
          await PastedFiles.save(
            (path) => File(path).writeAsBytes(data),
            extension: switch (content.mimeType) {
              'image/jpeg' || 'image/jpg' => 'jpg',
              'image/gif' => 'gif',
              'image/webp' => 'webp',
              'image/bmp' => 'bmp',
              _ => 'png',
            },
          ),
        ],
      ),
    );
  }

  bool get _ready =>
      !_reading && (_text.text.trim().isNotEmpty || _files.isNotEmpty);

  void _submit() {
    if (_ready) Navigator.pop(context, (text: _text.text, files: _files));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.sendsNow
          ? tr('Metin gönder', 'Send text')
          : tr('Metin yaz', 'Write text'),
    ),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter, control: true):
                    _submit,
              },
              child: Actions(
                // Alanın kendisi yalnızca metin yapıştırabilir.
                actions: {
                  PasteTextIntent: CallbackAction<PasteTextIntent>(
                    onInvoke: (_) => _paste(),
                  ),
                },
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  minLines: _files.isEmpty ? 4 : 2,
                  maxLines: _files.isEmpty ? 8 : 5,
                  contentInsertionConfiguration: ContentInsertionConfiguration(
                    onContentInserted: _onInserted,
                  ),
                  onChanged: (_) {
                    if (_problem != null) setState(() => _problem = null);
                  },
                  decoration: InputDecoration(
                    hintText: tr('Metin ya da bağlantı', 'Text or link'),
                    errorText: _problem,
                    errorMaxLines: 2,
                  ),
                ),
              ),
            ),
          ),
          if (_files.isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              // Yarım satır görünsün ki listenin sürdüğü anlaşılsın.
              constraints: const BoxConstraints(maxHeight: 142),
              child: Material(
                color: Theme.of(context).colorScheme.surfaceBright,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: _files.length,
                  itemBuilder: (context, index) => FileRow(
                    name: _files[index].name,
                    size: _files[index].size,
                    preview: previewOf(_files[index]),
                    onRemove: () => setState(() => _files.removeAt(index)),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 4),
          TextButton.icon(
            // Simge, üstündeki alanın yazısıyla aynı hizada başlasın.
            style: TextButton.styleFrom(
              padding: const EdgeInsets.fromLTRB(22, 0, 16, 0),
            ),
            onPressed: _reading ? null : _paste,
            icon: const Icon(Icons.content_paste_rounded, size: 20),
            label: Text(
              _reading
                  ? tr('Ekleniyor…', 'Adding…')
                  : tr('Panodan yapıştır', 'Paste from clipboard'),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Vazgeç', 'Cancel')),
      ),
      ValueListenableBuilder(
        valueListenable: _text,
        builder: (context, _, _) => FilledButton(
          onPressed: _ready ? _submit : null,
          child: Text(
            widget.sendsNow ? tr('Gönder', 'Send') : tr('Tamam', 'Done'),
          ),
        ),
      ),
    ],
  );
}

class AddByAddressDialog extends StatefulWidget {
  const AddByAddressDialog({super.key, required this.app});

  final AppController app;

  @override
  State<AddByAddressDialog> createState() => _AddByAddressDialogState();
}

class _AddByAddressDialogState extends State<AddByAddressDialog> {
  final _address = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final parsed = InternetAddress.tryParse(_address.text.trim());
    if (parsed == null || parsed.type != InternetAddressType.IPv4) {
      setState(
        () => _error = tr(
          '192.168.1.20 gibi bir adres yaz.',
          'Type an address like 192.168.1.20.',
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.app.addByAddress(parsed.address);
      if (mounted) Navigator.pop(context);
    } on LftException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('IP ile ekle', 'Add by IP')),
    content: SizedBox(
      width: 380,
      child: TextField(
        controller: _address,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onSubmitted: (_) => _busy ? null : _submit(),
        decoration: InputDecoration(
          hintText: '192.168.1.20',
          helperText: tr(
            'Diğer cihazda, adının altında yazar.',
            'Shown under the name of the other device, on that device.',
          ),
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Vazgeç', 'Cancel')),
      ),
      FilledButton(
        onPressed: _busy ? null : _submit,
        child: Text(_busy ? tr('Aranıyor…', 'Searching…') : tr('Ekle', 'Add')),
      ),
    ],
  );
}
