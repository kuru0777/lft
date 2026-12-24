import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'models.dart';

/// Yerel ağdaki diğer cihazları UDP ile bulur.
///
/// Her cihaz birkaç saniyede bir hem multicast hem broadcast "merhaba" yollar;
/// duyan cihaz doğrudan yanıt verir. Böylece yönlendirici bunlardan birini ya da
/// tek yönünü engellese bile keşif çalışır.
class Discovery {
  Discovery({
    required this.port,
    required this.selfInfo,
    required this.onPeer,
    required this.onBye,
  });

  static final _group = InternetAddress('239.255.53.42');
  static const interval = Duration(seconds: 3);
  static const _quietInterval = Duration(seconds: 30);

  final int port;
  final Map<String, Object> Function() selfInfo;
  final void Function(Peer peer) onPeer;
  final void Function(String id) onBye;

  /// Multicast'in geçmediği ağlar için doğrudan selam verilecek adresler.
  final Set<String> manualAddresses = {};

  /// Tanıdık cihazların son adresleri. Ekranı kapalı bir telefon herkese giden
  /// duyuruları duymaz ama doğrudan kendisine gelen pakete uyanır.
  Set<String> knownAddresses = {};

  bool _quiet = false;

  /// Uygulama arka plandayken kendisi seslenmez, yalnızca duyduğuna yanıt
  /// verir; böylece ne pil harcar ne de uyuyan telefonları uyandırır.
  set quiet(bool value) {
    if (_quiet == value) return;
    _quiet = value;
    if (!_running) return;
    _schedule();
    if (!value) unawaited(announce());
  }

  /// Bu cihazın yerel IPv4 adresleri; gerçek ağ kartları önce gelir.
  List<String> localAddresses = [];

  /// Herkese giden duyuruları duyan soket.
  RawDatagramSocket? _receiver;

  /// Tek bir cihaza giden paketler için; çıkış arayüzünü ve doğru kaynak
  /// adresini işletim sistemi seçer.
  late final _direct = _Outlet(() async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    return socket..broadcastEnabled = true;
  }, _onDatagram);

  /// Arayüz başına bir çıkış; duyurular her ağa ayrı ayrı gider.
  final Map<String, _Outlet> _senders = {};
  Timer? _timer;
  List<Timer> _repeats = const [];
  bool _running = false;
  bool _ticking = false;

  String _run = '';
  int _seq = 0;
  final Map<String, String> _answered = {};
  final Map<String, (String run, DateTime at)> _departed = {};

  Future<void> start() async {
    _running = true;
    _run = Random.secure().nextInt(1 << 32).toRadixString(16);
    await announce();
    _schedule();
    // İlk paket yolda kaybolursa cihazlar bir sonraki tura dek görünmezdi.
    _repeats = [
      for (final delay in const [300, 1000])
        Timer(Duration(milliseconds: delay), announce),
    ];
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer.periodic(
      _quiet ? _quietInterval : interval,
      (_) => _tick(shout: !_quiet),
    );
  }

  Future<void> stop() async {
    if (!_running) return;
    _shout('bye');
    _running = false;
    _timer?.cancel();
    for (final timer in _repeats) {
      timer.cancel();
    }
    // "bye" paketinin soket kapanmadan çıkabilmesi için kısa bir pay.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    _receiver?.close();
    _receiver = null;
    _direct.close();
    for (final sender in _senders.values) {
      sender.close();
    }
    _senders.clear();
  }

  /// Hemen selam verir (ad değişince, uygulama öne gelince).
  Future<void> announce() => _tick(shout: true);

  Future<void> _tick({required bool shout}) async {
    if (_ticking || !_running) return;
    _ticking = true;
    try {
      final before = localAddresses.join();
      await _refreshSockets();
      // Ağ değiştiyse sessizken bile haber ver ki yeni adresimiz bilinsin.
      if (_running && (shout || localAddresses.join() != before)) {
        _shout('hello');
      }
    } finally {
      _ticking = false;
    }
  }

  Future<void> _refreshSockets() async {
    List<NetworkInterface> interfaces;
    try {
      interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    } on SocketException {
      return;
    }
    interfaces.removeWhere((i) => _isCellular(i.name));
    int rank((NetworkInterface, String) entry) =>
        _interfaceRank(entry.$1.name) * 10 + addressRank(entry.$2);
    final entries = [
      for (final interface in interfaces)
        for (final address in interface.addresses) (interface, address.address),
    ]..sort((a, b) => rank(a).compareTo(rank(b)));
    final byAddress = {
      for (final (interface, address) in entries) address: interface,
    };
    final addresses = byAddress.keys.toList();
    final usable = addresses.where((a) => addressRank(a) < 3).toList();
    localAddresses = usable.isEmpty ? addresses : usable;

    _senders.removeWhere((address, sender) {
      final gone = !byAddress.containsKey(address);
      if (gone) sender.close();
      return gone;
    });

    await _direct.open();
    final freshReceiver = _receiver == null;
    if (freshReceiver) await _bindReceiver();

    for (final MapEntry(key: address, value: interface) in byAddress.entries) {
      final isNew = !_senders.containsKey(address);
      final sender = _senders[address] ??= _Outlet(
        () => _bindSender(InternetAddress(address)),
        _onDatagram,
      );
      await sender.open();
      if (isNew || freshReceiver) {
        try {
          _receiver?.joinMulticast(_group, interface);
        } on Object {
          // Bu arayüz multicast desteklemiyor ya da zaten üyeyiz.
        }
      }
    }
  }

  Future<void> _bindReceiver() async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
      );
      if (!_running) return socket.close();
      socket.multicastLoopback = true;
      _receiver = socket;
      void reset() {
        socket.close();
        if (identical(_receiver, socket)) _receiver = null;
      }

      socket.listen(
        (event) {
          if (event == RawSocketEvent.read) socket.receiveAll(_onDatagram);
        },
        onError: (_) => reset(),
        onDone: reset,
      );
    } on SocketException {
      // Sonraki turda yeniden denenir.
    }
  }

  static Future<RawDatagramSocket> _bindSender(InternetAddress local) async {
    final socket = await RawDatagramSocket.bind(local, 0);
    socket
      ..broadcastEnabled = true
      ..multicastLoopback = true;
    try {
      socket.setRawOption(
        RawSocketOption(
          RawSocketOption.levelIPv4,
          RawSocketOption.IPv4MulticastInterface,
          local.rawAddress,
        ),
      );
    } on Object {
      // Ayarlanamazsa işletim sistemi varsayılan arayüzü seçer.
    }
    return socket;
  }

  Uint8List _packet(String type) => utf8.encode(
    jsonEncode({
      'app': 'lft',
      'type': type,
      'run': _run,
      'seq': _seq,
      ...selfInfo(),
    }),
  );

  /// Ağdaki herkese duyurur.
  void _shout(String type) {
    _seq++;
    final data = _packet(type);
    for (final MapEntry(key: address, value: sender) in _senders.entries) {
      final subnet = address.substring(0, address.lastIndexOf('.'));
      sender
        ..send(data, _group, port)
        ..send(data, InternetAddress('$subnet.255'), port);
    }
    _direct.send(data, InternetAddress('255.255.255.255'), port);
    for (final address in {...manualAddresses, ...knownAddresses}) {
      _direct.send(data, InternetAddress(address), port);
    }
  }

  void _onDatagram(Datagram datagram) {
    if (!_running || datagram.data.length > 2048) return;
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(datagram.data));
    } on FormatException {
      return;
    }
    if (json is! Map || json['app'] != 'lft') return;
    final peer = Peer.fromJson(json, datagram.address.address);
    final run = json['run'];
    if (peer == null || run is! String || peer.id == selfInfo()['id']) return;

    // UDP sıra garantisi vermez: vedadan sonra gelen eski bir selam, kapanmış
    // cihazı listeye geri koymasın.
    // Vedalar imzasızdır; uzun süre geçerli olsa sahtesi cihazı gizlerdi.
    if (_departed[peer.id] case (final last, final at)
        when last == run &&
            DateTime.now().difference(at) < const Duration(seconds: 5)) {
      return;
    }
    switch (json['type']) {
      case 'bye':
        _departed[peer.id] = (run, DateTime.now());
        onBye(peer.id);
      case 'hello':
        onPeer(peer);
        // Aynı selam birkaç yoldan gelir; bir kez yanıtlamak yeter.
        final hello = '$run:${json['seq']}';
        if (_answered[peer.id] == hello) return;
        _answered[peer.id] = hello;
        // Yanıt selamın çıktığı porta döner. Windows Güvenlik Duvarı, izin
        // kuralı olmasa bile kendi yolladığı pakete gelen yanıtı geçirir;
        // sabit porta gelen paketi ise durdurur.
        _direct.send(_packet('reply'), datagram.address, datagram.port);
      case 'reply':
        onPeer(peer);
    }
  }

  /// Küçük olan tercih edilir: ev ağı, diğer özel ağlar, Tailscale gibi
  /// tüneller, en son da adres alamamış arayüzler.
  static int addressRank(String address) {
    if (address.startsWith('192.168.')) return 0;
    if (address.startsWith('169.254.')) return 3;
    final private = RegExp(r'^(10\.|172\.(1[6-9]|2\d|3[01])\.)');
    return private.hasMatch(address) ? 1 : 2;
  }

  static bool _isCellular(String name) =>
      RegExp(r'^(rmnet|ccmni|pdp|clat|v4-rmnet)').hasMatch(name);

  static int _interfaceRank(String name) {
    final lower = name.toLowerCase();
    const virtual = [
      'vethernet', 'virtual', 'vmware', 'vmnet', 'wsl', 'docker', //
      'hyper-v', 'tailscale', 'zerotier', 'vpn', 'tun', 'bluetooth',
    ];
    if (virtual.any(lower.contains)) return 2;
    return lower.contains('wi-fi') || lower.startsWith('wlan') ? 0 : 1;
  }
}

/// Paketleri sırayla yollayan soket. Windows, önceki paket yola çıkmadan verilen
/// yenisini sessizce atar; gönderilemeyen bir paket de soketi kapatır.
class _Outlet {
  _Outlet(this._bind, this._onDatagram);

  final Future<RawDatagramSocket> Function() _bind;
  final void Function(Datagram datagram) _onDatagram;
  final Queue<(Uint8List data, InternetAddress to, int port)> _waiting =
      Queue();
  RawDatagramSocket? _socket;
  Future<void>? _opening;
  bool _closed = false;

  Future<void> open() async {
    if (_socket != null) return;
    _closed = false;
    await (_opening ??= _open().whenComplete(() => _opening = null));
  }

  Future<void> _open() async {
    final RawDatagramSocket socket;
    try {
      socket = await _bind();
    } on SocketException {
      // Adres kaybolmuş; sonraki turda yeniden denenir.
      return _waiting.clear();
    }
    if (_closed) return socket.close();
    _socket = socket;
    socket.listen(
      (event) => switch (event) {
        RawSocketEvent.read => socket.receiveAll(_onDatagram),
        RawSocketEvent.write => _flush(),
        _ => null,
      },
      onError: (_) => _lost(socket),
      onDone: () => _lost(socket),
    );
    _flush();
  }

  void send(Uint8List data, InternetAddress to, int port) {
    _waiting.add((data, to, port));
    _flush();
  }

  void _flush() {
    final socket = _socket;
    if (socket == null) return;
    while (_waiting.isNotEmpty) {
      final (data, to, port) = _waiting.first;
      if (socket.send(data, to, port) == 0) {
        socket.writeEventsEnabled = true;
        return;
      }
      _waiting.removeFirst();
    }
  }

  void _lost(RawDatagramSocket socket) {
    socket.close();
    if (!identical(_socket, socket) || _closed) return;
    _socket = null;
    // Bu arayüzden o hedefe yol yok; kalanlar yeni soketten gider.
    if (_waiting.isNotEmpty) _waiting.removeFirst();
    unawaited(open());
  }

  void close() {
    _closed = true;
    _waiting.clear();
    _socket?.close();
    _socket = null;
  }
}

extension on RawDatagramSocket {
  void receiveAll(void Function(Datagram datagram) onDatagram) {
    for (var d = receive(); d != null; d = receive()) {
      onDatagram(d);
    }
  }
}
