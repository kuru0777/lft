import 'dart:async';

import 'core/language.dart';
import 'core/models.dart';
import 'core/node.dart';
import 'native.dart';

/// Ortak pano: bir cihazda kopyalanan metin, izin verilen diğerlerinin panosuna
/// geçer.
///
/// Windows'ta her kopyalama kendiliğinden gider. Android arka planda panoyu
/// okutmadığı için oradan kullanıcı gönderir; gelen metin ise iki tarafta da
/// doğrudan panoya yazılır. Pano, iki cihaz da birbirine izin verdiyse çalışır.
class SharedClipboard {
  SharedClipboard({
    required this.node,
    required this.devices,
    required this.onChanged,
  });

  final LftNode node;

  /// Ortak panonun açık olduğu cihazların numaraları.
  final Iterable<String> Function() devices;
  final void Function() onChanged;

  /// Android'in tek seferde taşıyabildiğinin altında kalır.
  static const maxLength = 200000;

  /// O sırada ulaşılamayan cihaz, bu süre içinde görünürse metni yine alır.
  static const _lifetime = Duration(minutes: 5);

  /// Karşı tarafta henüz açılmamış cihazlar.
  final Set<String> refused = {};

  /// Ortak pano açmak isteyen, yanıt bekleyen cihazlar.
  final List<Peer> requests = [];
  final Set<String> _dismissed = {};

  ({String text, DateTime at})? _outgoing;

  /// Bekleyen metni alan ya da istemeyen cihazlar.
  final Set<String> _settled = {};

  /// Denenip ulaşılamayanlar; kaybolup yeniden görünürlerse bir daha denenir.
  final Set<String> _failed = {};
  final Set<String> _busy = {};

  (String, DateTime)? _last;

  /// Aynı metnin hemen ardından tekrar gelmesi: bazı programlar panoya birkaç
  /// kez yazar, pano yöneticileri de geleni geri yazabilir. İki bilgisayar bunu
  /// birbirine sonsuza dek yollamasın.
  bool _isEcho(String text) {
    final last = _last;
    final now = DateTime.now();
    _last = (text, now);
    return last != null &&
        last.$1 == text &&
        now.difference(last.$2) < const Duration(seconds: 3);
  }

  /// Bu bilgisayarda bir metin kopyalandı.
  void copied(String text) {
    if (text.isEmpty || text.length > maxLength || _isEcho(text)) return;
    _offer(text);
    for (final id in devices()) {
      unawaited(_deliver(id));
    }
  }

  void _offer(String text) {
    _outgoing = (text: text, at: DateTime.now());
    _settled.clear();
    _failed.clear();
  }

  /// Görünen cihazlar değişti; bekleyen metni yeni gelenlere yollar.
  void peersChanged() {
    final near = {for (final peer in node.peers) peer.id};
    _failed.retainAll(near);
    if (_outgoing == null) return;
    for (final id in devices()) {
      if (near.contains(id) &&
          !_settled.contains(id) &&
          !_failed.contains(id)) {
        unawaited(_deliver(id));
      }
    }
  }

  Future<void> _deliver(String id) async {
    if (!_busy.add(id)) return;
    try {
      while (true) {
        final peer = await node.find(id);
        final clip = _outgoing;
        if (peer == null || clip == null || !devices().contains(id)) return;
        final age = DateTime.now().difference(clip.at);
        if (age > _lifetime) return;
        var reached = true;
        try {
          _noteAnswer(id, await node.sendClip(peer, clip.text, age: age));
        } on LftException {
          // Kendiliğinden giden bir şeyin hatası kullanıcıyı bölmesin.
          reached = false;
        }
        // Bu arada yeni bir şey kopyalandıysa o da gitsin.
        if (_outgoing == clip) {
          (reached ? _settled : _failed).add(id);
          return;
        }
      }
    } finally {
      _busy.remove(id);
    }
  }

  void _noteAnswer(String id, bool accepted) {
    if (accepted ? refused.remove(id) : refused.add(id)) onChanged();
  }

  /// Kullanıcının elle gönderdiği metin. Sonucu anlatan cümleyi döndürür.
  Future<String> sendNow(String text) async {
    if (text.trim().isEmpty) {
      return tr('Panoda metin yok', 'There is no text on the clipboard');
    }
    if (text.length > maxLength) {
      return tr(
        'Panodaki metin çok uzun. Metin olarak gönderebilirsin.',
        'The text on the clipboard is too long. Send it with the Text button instead.',
      );
    }
    _isEcho(text);
    // Bekleyen eski bir metin bunun üstüne yazılmasın.
    _outgoing = null;
    final results = await Future.wait([
      for (final id in devices().toList()) _sendTo(id, text),
    ]);
    final sent = [for (final (name, _) in results) ?name];
    if (sent.isNotEmpty) {
      return tr(
        'Pano gönderildi: ${sent.join(', ')}',
        'Clipboard sent: ${sent.join(', ')}',
      );
    }
    return results.map((result) => result.$2).nonNulls.firstOrNull ??
        tr(
          'Ortak pano açık olan cihaz şu an görünmüyor',
          'No device sharing the clipboard is in reach right now',
        );
  }

  /// Ulaştıysa cihazın adını, ulaşmadıysa nedenini verir.
  Future<(String? name, String? problem)> _sendTo(
    String id,
    String text,
  ) async {
    final peer = await node.find(id, timeout: const Duration(seconds: 5));
    if (peer == null) return (null, null);
    try {
      final accepted = await node.sendClip(peer, text);
      _noteAnswer(id, accepted);
      return accepted
          ? (peer.name, null)
          : (
              null,
              tr(
                '${peer.name} ortak panoyu henüz açmadı',
                '${peer.name} has not turned on the shared clipboard yet',
              ),
            );
    } on LftException catch (error) {
      return (null, error.message);
    }
  }

  /// Karşıdan metin geldi. Panoya yazıldıysa true.
  Future<bool> received(String text, Duration age) async {
    // Geç ulaşan bir metin, burada daha sonra kopyalananı ezmesin.
    final own = _outgoing;
    if (own != null && own.at.isAfter(DateTime.now().subtract(age))) {
      return false;
    }
    _isEcho(text);
    _outgoing = null;
    return Native.writeClip(text, age);
  }

  /// Kullanıcı bu cihaz için ortak panoyu açtı; karşıda da açılmasını ister.
  Future<void> ask(Peer peer) async {
    requests.removeWhere((other) => other.id == peer.id);
    try {
      _noteAnswer(peer.id, await node.sendClip(peer, null));
    } on LftException {
      // İlk metin gönderilirken yeniden anlaşılır.
    }
  }

  /// Karşı taraf ortak panoyu açtı. Kullanıcıya sorulacaksa true.
  bool asked(Peer peer) {
    if (devices().contains(peer.id)) {
      if (refused.remove(peer.id)) onChanged();
      // Az önce istemediği metni şimdi alabilir.
      _settled.remove(peer.id);
      peersChanged();
      return false;
    }
    if (_dismissed.contains(peer.id) ||
        requests.any((other) => other.id == peer.id)) {
      return false;
    }
    requests.add(peer);
    return true;
  }

  void dismiss(Peer peer) {
    _dismissed.add(peer.id);
    requests.remove(peer);
  }
}
