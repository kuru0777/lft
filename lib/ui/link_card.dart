import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../app_controller.dart';
import 'theme.dart';

/// Tarayıcı linki açıkken görünür: karekod, adres ve kapatma.
class LinkCard extends StatelessWidget {
  const LinkCard({super.key, required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final url = app.linkUrl;
    final link = app.node.link;
    final files = link?.files.length ?? 0;
    final receiving = link?.receivesOnly ?? false;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          receiving
              ? 'Dosya almaya hazır'
              : files == 0
              ? 'Metin linkte hazır'
              : '$files dosya linkte hazır',
          style: theme.textTheme.headlineSmall?.copyWith(
            color: scheme.linkTitle,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          url == null
              ? 'Ağ bağlantısı yok.'
              : 'Diğer cihaz aynı Wi-Fi\'dayken kodu okutsun ya da adresi '
                    'tarayıcıya yazsın. '
                    '${receiving ? 'Gönderdikleri' : 'Oradan sana '
                              'yüklenenler'} önce sana sorulur. Link '
                    'şifresizdir.',
          style: theme.textTheme.bodyLarge?.copyWith(color: scheme.linkText),
        ),
        if (url != null) ...[
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: SelectableText(
              url,
              maxLines: 1,
              style: theme.textTheme.titleMedium?.copyWith(
                color: scheme.linkTitle,
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (url != null)
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: scheme.linkButton,
                  foregroundColor: scheme.onLinkButton,
                ),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: url));
                  app.onMessage?.call('Link kopyalandı');
                },
                child: const Text('Kopyala'),
              ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: scheme.linkTitle),
              onPressed: app.node.closeLink,
              child: const Text('Linki kapat'),
            ),
          ],
        ),
      ],
    );
    return Material(
      color: scheme.linkCard,
      borderRadius: BorderRadius.circular(36),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: url == null
            ? details
            : LayoutBuilder(
                builder: (context, constraints) => constraints.maxWidth >= 440
                    ? Row(
                        spacing: 24,
                        children: [
                          _Code(url, size: 184),
                          Expanded(child: details),
                        ],
                      )
                    : Column(
                        spacing: 20,
                        children: [_Code(url, size: 216), details],
                      ),
              ),
      ),
    );
  }
}

/// Karekod. Okuyucular koyu zeminde açık kodu tanımayabilir; bu yüzden temadan
/// bağımsız olarak beyaz üstüne siyahtır.
class _Code extends StatefulWidget {
  const _Code(this.data, {required this.size});

  final String data;
  final double size;

  @override
  State<_Code> createState() => _CodeState();
}

class _CodeState extends State<_Code> {
  late QrImage _image = _encode();

  QrImage _encode() =>
      QrImage(QrCode(payload: QrPayload.fromString(widget.data)));

  @override
  void didUpdateWidget(_Code oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) _image = _encode();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Karekod',
    image: true,
    child: RepaintBoundary(
      child: Container(
        width: widget.size,
        height: widget.size,
        padding: EdgeInsets.all(widget.size * 0.09),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
        ),
        child: CustomPaint(painter: _CodePainter(_image)),
      ),
    ),
  );
}

class _CodePainter extends CustomPainter {
  const _CodePainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.width / count;
    final path = Path();
    for (var row = 0; row < count; row++) {
      for (var column = 0; column < count; column++) {
        if (!image.isDark(row, column)) continue;
        path.addRect(
          Rect.fromLTWH(column * cell, row * cell, cell, cell).inflate(0.15),
        );
      }
    }
    canvas.drawPath(path, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(_CodePainter old) => old.image != image;
}
