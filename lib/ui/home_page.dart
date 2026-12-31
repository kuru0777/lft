import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/language.dart';
import '../app_controller.dart';
import '../core/models.dart';
import 'dialogs.dart';
import 'draft_card.dart';
import 'help_page.dart';
import 'incoming.dart';
import 'intro_page.dart';
import 'link_card.dart';
import 'mark.dart';
import 'parts.dart';
import 'peer_grid.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'transfer_tile.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.app});

  final AppController app;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _dragging = false;

  AppController get _app => widget.app;

  @override
  void initState() {
    super.initState();
    _app.onMessage = _say;
    HardwareKeyboard.instance.addHandler(_onKey);
    _app.addListener(_askPicked);
    _askPicked();
    _app.addListener(_introduce);
    WidgetsBinding.instance.addPostFrameCallback((_) => _introduce());
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _app
      ..removeListener(_askPicked)
      ..removeListener(_introduce);
    super.dispose();
  }

  /// Ctrl+V. Sayfada odak olmasa da çalışır; üstünde bir pencere varsa karışmaz.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyV ||
        !HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        !mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? false) ||
        IncomingLayer.isOpen(_app)) {
      return false;
    }
    unawaited(_app.paste());
    return true;
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          width: math.min(420, MediaQuery.sizeOf(context).width - 32),
          content: Text(message),
        ),
      );
  }

  /// İlk açılışta tanıtım. LFT bir şey göndermek için açıldıysa araya girmez.
  void _introduce() {
    if (!mounted || !_app.isOpened) return;
    _app.removeListener(_introduce);
    if (_app.introSeen || _app.hasErrand) return;
    unawaited(Navigator.push(context, IntroPage.route(_app, first: true)));
  }

  void _askPicked() {
    final peer = _app.picked;
    if (peer == null) return;
    _app.picked = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.popUntil(context, (route) => route.isFirst);
      unawaited(_onPeerTap(peer));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _onPeerTap(Peer peer) async {
    if (_app.draft.isEmpty && !_app.draft.isReading) {
      final source = await askDraftSource(context, peer);
      if (source == null || !mounted) return;
      await _collect(source, sendsNow: true);
    }
    await _app.sendDraftTo(peer);
  }

  Future<void> _collect(DraftSource source, {bool sendsNow = false}) async {
    switch (source) {
      case DraftSource.files:
        await _app.pickFiles();
      case DraftSource.media:
        await _app.pickMedia();
      case DraftSource.folder:
        await _app.pickFolder();
      case DraftSource.text:
        final written = await showDialog<Composed>(
          context: context,
          builder: (_) =>
              ComposeTextDialog(initial: _app.draft.text, sendsNow: sendsNow),
        );
        if (written == null) return;
        _app.draft.text = written.text;
        if (written.files.isNotEmpty) await _app.draft.add(() => written.files);
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = Scaffold(
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth < 1
              // Android'de ekransız, yalnızca servis olarak açılış.
              ? const SizedBox.shrink()
              : ListenableBuilder(
                  listenable: _app,
                  builder: (context, _) => !_app.introSeen && !_app.isOpened
                      // Ana sayfa, tanıtımdan önce bir an görünüp kaybolmasın.
                      ? const SizedBox.shrink()
                      : constraints.maxWidth >= 840
                      ? _wide()
                      : _narrow(),
                ),
        ),
      ),
    );
    if (!Platform.isWindows) return page;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) =>
          _app.addPaths([for (final file in details.files) file.path]),
      child: page,
    );
  }

  double get _bottomInset => MediaQuery.paddingOf(context).bottom;

  Widget _narrow() {
    final transfers = _app.node.transfers;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 32 + _bottomInset),
      children: [
        _Header(app: _app),
        const SizedBox(height: 20),
        UnfoldColumn(
          children: [
            // Süren aktarım aşağıda gözden kaybolmasın.
            if (transfers.any((t) => !t.isFinished))
              Padding(
                key: const ValueKey('sürenler'),
                padding: const EdgeInsets.only(bottom: 20),
                child: _Transfers(
                  app: _app,
                  title: tr('Sürenler', 'In progress'),
                  finished: false,
                ),
              ),
            KeyedSubtree(key: const ValueKey('gönder'), child: _sending()),
            if (transfers.any((t) => t.isFinished))
              Padding(
                key: const ValueKey('bitenler'),
                padding: const EdgeInsets.only(top: 20),
                child: _Transfers(
                  app: _app,
                  title: tr('Bitenler', 'Finished'),
                  finished: true,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _wide() {
    final padding = EdgeInsets.only(bottom: 28 + _bottomInset);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 20, 28, 0),
          child: Column(
            children: [
              _Header(app: _app),
              const SizedBox(height: 20),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 28,
                  children: [
                    Expanded(flex: 6, child: _column(padding, _sending())),
                    Expanded(
                      flex: 5,
                      child: _column(
                        padding,
                        _Transfers(
                          app: _app,
                          title: tr('Aktarımlar', 'Transfers'),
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
    );
  }

  Widget _column(EdgeInsets padding, Widget child) => SoftEdges(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: SingleChildScrollView(padding: padding, child: child),
  );

  Widget _sending() {
    final node = _app.node;
    final peers = node.peers;
    final ready = _app.draft.isNotEmpty;
    final sharing = _app.clipboardDevices;
    Widget below(String key, Widget child, {double gap = 12}) => Padding(
      key: ValueKey(key),
      padding: EdgeInsets.only(top: gap),
      child: child,
    );
    return UnfoldColumn(
      children: [
        if (_app.firewallBlocked)
          Padding(
            key: const ValueKey('duvar'),
            padding: const EdgeInsets.only(bottom: 12),
            child: _FirewallCard(app: _app),
          ),
        DraftCard(
          key: const ValueKey('taslak'),
          app: _app,
          dragging: _dragging,
          onAdd: _collect,
        ),
        // Windows'ta kopyalanan kendiliğinden gider.
        if (node.platform == 'android' && !ready && sharing.isNotEmpty)
          below(
            'pano',
            SegmentedList(
              children: [
                ActionRow(
                  icon: Icons.content_paste_go_rounded,
                  title: tr('Panoyu gönder', 'Send clipboard'),
                  detail: sharing.map((d) => d.name).join(', '),
                  onTap: _app.sendClipboard,
                ),
              ],
            ),
          ),
        if (node.link != null) below('link', LinkCard(app: _app)),
        below(
          'başlık',
          SectionTitle(
            ready && peers.isNotEmpty
                ? tr('Hangisine gönderelim?', 'Send to which one?')
                : tr('Yakındaki cihazlar', 'Nearby devices'),
            action: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AddByAddressDialog(app: _app),
              ),
              child: Text(tr('IP ile ekle', 'Add by IP')),
            ),
          ),
          gap: 20,
        ),
        if (peers.isEmpty)
          const _Searching(key: ValueKey('aranıyor'))
        else
          PeerGrid(
            key: const ValueKey('cihazlar'),
            peers: peers,
            busy: {
              for (final transfer in node.transfers)
                if (transfer.status == TransferStatus.active) transfer.peer.id,
            },
            ready: ready,
            onTap: _onPeerTap,
          ),
        if (ready)
          below(
            'linkle gönder',
            SegmentedList(
              children: [
                ActionRow(
                  icon: Icons.qr_code_2_rounded,
                  title: tr(
                    'Link ya da karekodla gönder',
                    'Send with a link or QR code',
                  ),
                  detail: tr(
                    'LFT kurulu olmayan cihazlar için',
                    'For devices without LFT',
                  ),
                  onTap: _app.shareDraftAsLink,
                ),
              ],
            ),
            gap: 8,
          )
        else if (node.link == null)
          below(
            'linkle al',
            SegmentedList(
              children: [
                ActionRow(
                  icon: Icons.qr_code_2_rounded,
                  title: tr(
                    'Link ya da karekodla al',
                    'Receive with a link or QR code',
                  ),
                  detail: tr(
                    'LFT kurulu olmayan cihazlardan',
                    'From devices without LFT',
                  ),
                  onTap: _app.openReceiveLink,
                ),
              ],
            ),
            gap: 8,
          ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final node = app.node;
    final address = node.discovery.localAddresses.firstOrNull;
    void open(Widget page) =>
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    return Row(
      children: [
        LftMark(size: 44, left: scheme.primary, right: scheme.peach),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                node.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall,
              ),
              Text(
                address ??
                    (node.started
                        ? tr('Ağ bağlantısı yok', 'No network connection')
                        : tr('Ağa bağlanılıyor', 'Connecting to the network')),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: address == null && node.started
                      ? scheme.error
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: tr('Yardım', 'Help'),
          icon: const Icon(Icons.help_outline_rounded),
          onPressed: () => open(HelpPage(app: app)),
        ),
        const SizedBox(width: 4),
        IconButton.filledTonal(
          tooltip: tr('Ayarlar', 'Settings'),
          icon: const Icon(Icons.tune_rounded),
          onPressed: () => open(SettingsPage(app: app)),
        ),
      ],
    );
  }
}

class _Transfers extends StatelessWidget {
  const _Transfers({required this.app, required this.title, this.finished});

  final AppController app;
  final String title;

  /// Yalnızca bitenler ya da yalnızca sürenler; null ise hepsi.
  final bool? finished;

  @override
  Widget build(BuildContext context) {
    final transfers = [
      for (final transfer in app.node.transfers)
        if (finished == null || transfer.isFinished == finished) transfer,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          title,
          action: transfers.any((t) => t.isFinished)
              ? TextButton(
                  onPressed: app.node.removeFinished,
                  child: Text(tr('Bitenleri temizle', 'Clear finished')),
                )
              : null,
        ),
        SegmentedList(
          children: [
            if (transfers.isEmpty && finished == null)
              Padding(
                key: ValueKey('boş'),
                padding: EdgeInsets.fromLTRB(16, 20, 20, 20),
                child: Row(
                  children: [
                    RoundIcon(Icons.swap_vert_rounded),
                    SizedBox(width: 14),
                    Expanded(
                      child: Muted(
                        tr(
                          'Gönderdiklerin ve aldıkların burada durur.',
                          'What you send and receive shows up here.',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            for (final transfer in transfers)
              TransferTile(
                key: ObjectKey(transfer),
                app: app,
                transfer: transfer,
              ),
          ],
        ),
      ],
    );
  }
}

class _Searching extends StatelessWidget {
  const _Searching({super.key});

  @override
  Widget build(BuildContext context) => SegmentedList(
    children: [
      Padding(
        padding: EdgeInsets.all(16),
        child: Row(
          children: [
            SearchingMark(size: 72),
            SizedBox(width: 16),
            Expanded(
              child: Muted(
                tr(
                  'Aranıyor. Diğer cihazda da LFT açık ve aynı Wi-Fi ağında '
                      'olmalı.',
                  'Searching. LFT has to be open on the other device too, on the same Wi-Fi network.',
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _FirewallCard extends StatelessWidget {
  const _FirewallCard({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceBright,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 24, 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RoundIcon(Icons.gpp_bad_rounded, colors: scheme.failure),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(
                      'Diğer cihazlar bu bilgisayara dosya gönderemiyor',
                      'Other devices cannot send files to this computer',
                    ),
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Muted(
                    tr(
                      'Windows Güvenlik Duvarı LFT\'yi engelliyor. İzin yalnızca '
                          'aynı ağdaki cihazlar için açılır.',
                      'Windows Firewall is blocking LFT. The permission only covers devices on the same network.',
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: app.allowThroughFirewall,
                    child: Text(tr('İzin ver', 'Allow')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
