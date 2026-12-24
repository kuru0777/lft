import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../core/models.dart';
import 'parts.dart';

/// Gönderilecek şeyin nereden geleceği.
enum DraftSource {
  files('Dosya', Icons.insert_drive_file_rounded),
  media('Fotoğraf', Icons.photo_library_rounded),
  folder('Klasör', Icons.folder_rounded),
  text('Metin', Icons.article_rounded);

  const DraftSource(this.label, this.icon);

  final String label;
  final IconData icon;

  static List<DraftSource> get available => [
    files,
    if (Platform.isAndroid) media else folder,
    text,
  ];
}

/// Dokunulan cihaza neyin gideceğini sorar: dar ekranda alttan açılan liste,
/// geniş pencerede diğerleri gibi ortada bir kutu.
Future<DraftSource?> askDraftSource(BuildContext context, Peer peer) {
  final title = '${peer.name} cihazına ne gönderelim?';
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
            child: const Text('Vazgeç'),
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

/// Yazılan metni döndürür.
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

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || !mounted) return;
    final value = _text.value;
    // İmlecin yerine; yazılmış olan silinmez.
    _text.value = value.replaced(
      value.selection.isValid
          ? value.selection
          : TextRange.collapsed(value.text.length),
      text,
    );
  }

  void _submit() {
    if (_text.text.trim().isNotEmpty) Navigator.pop(context, _text.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.sendsNow ? 'Metin gönder' : 'Metin yaz'),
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
              child: TextField(
                controller: _text,
                autofocus: true,
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText: 'Metin ya da bağlantı',
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            // Simge, üstündeki alanın yazısıyla aynı hizada başlasın.
            style: TextButton.styleFrom(
              padding: const EdgeInsets.fromLTRB(22, 0, 16, 0),
            ),
            onPressed: _paste,
            icon: const Icon(Icons.content_paste_rounded, size: 20),
            label: const Text('Panodan yapıştır'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      ValueListenableBuilder(
        valueListenable: _text,
        builder: (context, value, _) => FilledButton(
          onPressed: value.text.trim().isEmpty ? null : _submit,
          child: Text(widget.sendsNow ? 'Gönder' : 'Tamam'),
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
      setState(() => _error = '192.168.1.20 gibi bir adres yaz.');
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
    title: const Text('IP ile ekle'),
    content: SizedBox(
      width: 380,
      child: TextField(
        controller: _address,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onSubmitted: (_) => _busy ? null : _submit(),
        decoration: InputDecoration(
          hintText: '192.168.1.20',
          helperText: 'Diğer cihazda, adının altında yazar.',
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: _busy ? null : _submit,
        child: Text(_busy ? 'Aranıyor…' : 'Ekle'),
      ),
    ],
  );
}
