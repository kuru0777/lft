import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'core/models.dart';
import 'native.dart';

/// Daha önce karşılaşılmış cihaz.
class KnownDevice {
  KnownDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.address,
    this.autoAccept = false,
    this.sharesClipboard = false,
    this.affinity = 0,
  });

  final String id;
  String name;
  String platform;
  String address;

  /// Gönderdikleri sorulmadan alınsın.
  bool autoAccept;

  /// Ortak pano açık.
  bool sharesClipboard;

  /// Ne kadar sık gönderildiği; her gönderimde diğerlerininki azalır, böylece
  /// eskiden çok kullanılan cihaz zamanla geriye düşer.
  double affinity;

  /// Kullanıcı bu cihaza bir izin verdi.
  bool get trusted => autoAccept || sharesClipboard;

  static KnownDevice? fromJson(Object? json) => switch (json) {
    {
          'id': final String id,
          'name': final String name,
          'platform': final String platform,
          'address': final String address,
          'autoAccept': final bool autoAccept,
        } &&
        final Map<Object?, Object?> all =>
      KnownDevice(
        id: id,
        name: name,
        platform: platform,
        address: address,
        autoAccept: autoAccept,
        // Bunlar 1.2 ile geldi.
        sharesClipboard: all['clipboard'] == true,
        affinity: switch (all['affinity']) {
          final num affinity => affinity.toDouble(),
          _ => 0,
        },
      ),
    _ => null,
  };

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'platform': platform,
    'address': address,
    'autoAccept': autoAccept,
    'clipboard': sharesClipboard,
    'affinity': affinity,
  };
}

/// Tanınan cihazlar, en son görülen en başta. Kalıcıdır.
///
/// skills/lft-gonder da cihazları buradan, ayar dosyasından okur; alan adları
/// değişirse orası da değişmeli.
class KnownDevices {
  KnownDevices(this._settings) {
    try {
      if (jsonDecode(_settings.getString(_key) ?? '[]')
          case final List<Object?> stored) {
        _all.addAll(stored.map(KnownDevice.fromJson).nonNulls);
      }
    } on FormatException {
      // Bozuk kayıt: cihazlar yeniden tanınır.
    }
  }

  static const _key = 'devices';

  final SharedPreferences _settings;
  final List<KnownDevice> _all = [];
  final Set<String> _metNow = {};

  Future<void> save() => _settings.setString(_key, jsonEncode(_all));

  KnownDevice? operator [](String id) =>
      _all.where((device) => device.id == id).firstOrNull;

  /// Son adresleri; aramada önce buralara sorulur.
  Set<String> get addresses => {for (final d in _all.take(12)) d.address};

  List<KnownDevice> get sharingClipboard => [
    for (final device in _all)
      if (device.sharesClipboard) device,
  ];

  /// Ayarlarda listelenenler: şu an görünenler ve önceden izin verilenler.
  List<KnownDevice> listed(Iterable<Peer> near) {
    final ids = {for (final peer in near) peer.id};
    return [
      for (final device in _all)
        if (device.trusted || ids.contains(device.id)) device,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  KnownDevice remember(Peer peer) {
    final device =
        this[peer.id] ??
        KnownDevice(
          id: peer.id,
          name: peer.name,
          platform: peer.platform,
          address: peer.address,
        );
    _all
      ..remove(device)
      ..insert(
        0,
        device
          ..name = peer.name
          ..platform = peer.platform
          ..address = peer.address,
      );
    // Bir kez görülüp geçilen cihazlar birikmesin.
    for (var i = _all.length - 1; i > 0 && _all.length > 20; i--) {
      if (!_all[i].trusted) _all.removeAt(i);
    }
    return device;
  }

  /// Ağda görünenleri not eder. Kaydedilecek bir değişiklik varsa true.
  bool meet(Iterable<Peer> peers) {
    var changed = false;
    for (final peer in peers) {
      if (peer.outdated) continue;
      final device = this[peer.id];
      if (!_metNow.add(peer.id) &&
          device?.name == peer.name &&
          device?.address == peer.address) {
        continue;
      }
      remember(peer);
      changed = true;
    }
    return changed;
  }

  void countSend(Peer peer) {
    for (final device in _all) {
      device.affinity *= 0.9;
    }
    remember(peer).affinity += 1;
  }

  /// En sık gönderilenler, ilki en sık olan.
  List<QuickTarget> get quickTargets {
    final used = [
      for (final device in _all)
        if (device.affinity > 0) device,
    ]..sort((a, b) => b.affinity.compareTo(a.affinity));
    return [
      for (final device in used.take(3))
        (id: device.id, name: device.name, platform: device.platform),
    ];
  }
}
