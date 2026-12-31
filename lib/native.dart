import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'android_seal.dart';
import 'core/models.dart';
import 'core/seal.dart';
import 'pasted_files.dart';

typedef QuickTarget = ({String id, String name, String platform});

typedef SharedContent = ({
  List<LocalFile> files,
  String? text,
  String? target,
  bool pick,
});

/// Panodaki. Dosyaların okunması sürebildiği için [files] çağrılınca başlar.
typedef ClipContent = ({
  String? text,
  Future<List<LocalFile>> Function()? files,
});

/// İşletim sistemine özgü küçük işler. Hiçbiri aktarım için şart değil; biri
/// başarısız olursa uygulama çalışmaya devam eder.
abstract final class Native {
  static const _channel = MethodChannel('lft/native');
  static const _files = MethodChannel('lft/files');

  /// İşletim sisteminden gelen haberler: Paylaş menüsünden yeni içerik,
  /// Windows'ta sağ tıkla seçilen dosyalar ve kopyalanan metin, bildirimden
  /// verilen yanıt ve "Panoyu gönder".
  static void listen({
    required void Function() onShared,
    required void Function(List<String> arguments) onPaths,
    required void Function(String offerId, bool accepted) onAnswer,
    required void Function(String offerId) onChoose,
    required void Function(bool shown) onShown,
    required void Function(String text) onCopied,
    required void Function(String text) onSendClip,
  }) {
    _channel.setMethodCallHandler((call) async {
      switch ((call.method, call.arguments)) {
        case ('shared', _):
          onShared();
        case ('paths', final List<Object?> paths):
          onPaths(paths.cast<String>());
        case (
          'answer',
          {'offer': final String offer, 'accepted': final bool accepted},
        ):
          onAnswer(offer, accepted);
        case ('choose', final String offer):
          onChoose(offer);
        case ('visible', final bool shown):
          onShown(shown);
        case ('copied', final String text):
          onCopied(text);
        case ('sendClip', final String text):
          onSendClip(text);
      }
    });
    // Windows, biz dinlemeye başlayana dek seçilen dosyaları bekletir.
    if (Platform.isWindows) unawaited(_call<void>('ready'));
  }

  /// Paylaş menüsünden gelen içerik; yoksa null. Menüde doğrudan bir cihaz
  /// seçildiyse [target] onun numarasıdır. [pick], içerik olmadan yalnızca
  /// cihazın seçildiğini söyler.
  static Future<SharedContent?> takeShared() async {
    if (!Platform.isAndroid) return null;
    final share = await _files.invokeMapMethod<String, Object?>('takeShared');
    if (share == null) return null;
    return (
      files: _toFiles(share['files']),
      text: share['text'] as String?,
      target: share['target'] as String?,
      pick: share['pick'] == true,
    );
  }

  /// `content://` adreslerini, kopyalamadan okunabilen dosyalara çevirir.
  static Future<List<LocalFile>> describe(List<String> uris) async =>
      _toFiles(await _files.invokeListMethod<Object?>('describe', uris));

  static List<LocalFile> _toFiles(Object? list) => [
    for (final item
        in (list as List? ?? const []).cast<Map<Object?, Object?>>())
      if (item case {'name': final String name, 'size': final int size})
        if (item['uri'] case final String uri)
          LocalFile(
            path: uri,
            name: name,
            size: size,
            reader: () => _readContent(uri, name, size),
          )
        else
          LocalFile(path: item['path']! as String, name: name, size: size),
  ];

  static Stream<List<int>> _readContent(
    String uri,
    String name,
    int size,
  ) async* {
    int? handle;
    var left = size;
    try {
      handle = await _files.invokeMethod<int>('open', uri);
      while (left > 0) {
        final chunk = await _files.invokeMethod<Uint8List>('read', handle);
        if (chunk == null) throw FileSystemException('Dosya kısaldı', name);
        final part = chunk.length > left
            ? Uint8List.sublistView(chunk, 0, left)
            : chunk;
        left -= part.length;
        yield part;
        if (part.length < chunk.length) throw _grown(name);
      }
      if (await _files.invokeMethod<Uint8List>('read', handle) != null) {
        throw _grown(name);
      }
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? 'Okunamadı', name);
    } finally {
      if (handle != null) await _files.invokeMethod<void>('close', handle);
    }
  }

  /// Büyüyen dosyanın yalnızca başı giderse kimse fark etmez.
  static FileSystemException _grown(String name) =>
      FileSystemException('Dosya bu arada değişti', name);

  /// Dosyayı veren uygulama ya da seçildiği ekran kapanınca Android okuma
  /// iznini geri alır. Dosyalar bu yüzden aktarım ya da link boyunca açık
  /// tutulur. Boyutları seçildikten sonra değişmiş olabileceği için yenilenir.
  /// İş bitince [release] çağrılır.
  static Future<({List<LocalFile> files, void Function() release})> hold(
    List<LocalFile> files,
  ) async {
    final handles = <int>[];
    final held = <LocalFile>[];
    final content = [
      if (Platform.isAndroid)
        for (final file in files)
          if (file.path.startsWith('content://')) file.path,
    ];
    final sizes = {
      if (content.isNotEmpty)
        for (final file in await describe(content)) file.path: file.size,
    };
    for (final file in files) {
      final size = sizes[file.path] ?? file.size;
      int? handle;
      if (sizes.containsKey(file.path)) {
        try {
          handle = await _files.invokeMethod<int>('hold', file.path);
        } on PlatformException {
          // Diskte durmayan (bulut) dosyalar böyle okunamaz; akışla okunur.
        }
      }
      if (handle case final handle?) {
        handles.add(handle);
        held.add(
          LocalFile(
            path: file.path,
            name: file.name,
            size: size,
            reader: () => _readHeld(handle, file.name, size),
          ),
        );
      } else if (size != file.size) {
        held.add(
          LocalFile(
            path: file.path,
            name: file.name,
            size: size,
            reader: () => _readContent(file.path, file.name, size),
          ),
        );
      } else {
        held.add(file);
      }
    }
    return (
      files: held,
      release: () {
        for (final handle in handles) {
          unawaited(_files.invokeMethod<void>('release', handle));
        }
      },
    );
  }

  static const _held = BasicMessageChannel('lft/held', BinaryCodec());
  static const _heldChunk = 512 * 1024;

  /// Bir parça yollanırken sonraki okunur.
  static Stream<List<int>> _readHeld(int handle, String name, int size) async* {
    Future<ByteData?> read(int offset, [int? length]) => _held.send(
      ByteData(16)
        ..setInt32(0, handle)
        ..setInt64(4, offset)
        ..setInt32(12, length ?? min(_heldChunk, size - offset)),
    );

    var next = size == 0 ? null : read(0);
    for (var offset = 0; next != null;) {
      final chunk = await next;
      if (chunk == null || chunk.lengthInBytes == 0) {
        throw FileSystemException('Dosya okunamadı ya da kısaldı', name);
      }
      offset += chunk.lengthInBytes;
      next = offset < size ? read(offset) : null;
      yield Uint8List.sublistView(chunk);
    }
    if ((await read(size, 1))?.lengthInBytes case final more? when more > 0) {
      throw _grown(name);
    }
  }

  static Future<T?> _call<T>(String method, [Object? argument]) async {
    try {
      return await _channel.invokeMethod<T>(method, argument);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<String> deviceName() async {
    if (Platform.isAndroid) {
      return await _call<String>('deviceName') ?? 'Android';
    }
    return Platform.localHostname;
  }

  /// Bu işletim sisteminin hızlı şifrelemesi; yoksa null.
  static SealFactory? get newSeal => Platform.isWindows
      ? WindowsSeal.new
      : Platform.isAndroid
      ? AndroidSeal.new
      : null;

  /// Aktarım sürerken cihaz uyuyup bağlantıyı kesmesin.
  static Future<void> keepAwake(bool on) => _call<void>('keepAwake', on);

  /// Alınan fotoğraf ve videolar galeride görünsün.
  static Future<void> scanFile(String path) async {
    if (Platform.isAndroid && !path.startsWith('content://')) {
      await _call<void>('scanFile', path);
    }
  }

  /// Uygulama kapatılınca da çalışmayı sürdürsün mü? Windows'ta saatin yanına
  /// simge koyar, Android'de sürekli bir bildirimle servis çalıştırır. [ask],
  /// gereken Android izinlerini de ister.
  static Future<void> setBackground(bool on, {bool ask = false}) =>
      _call<void>('setBackground', {'on': on, 'ask': ask});

  /// Süren işi sisteme bildirir: Android ekran kapanınca yarıda kesmesin,
  /// Windows görev çubuğunda ilerlemeyi göstersin. Null, iş kalmadı demektir.
  /// [progress] bilinmiyorsa -1.
  static Future<void> setWork((String title, int progress)? work) =>
      _call<void>('setWork', switch (work) {
        (final title, final progress) => {'title': title, 'progress': progress},
        null => null,
      });

  /// Uygulama göz önünde değilken haber verir. [offerId] verilirse Android
  /// bildiriminde Kabul et ve Reddet düğmeleri çıkar. [choose], kabul etmeden
  /// önce klasör seçileceğini söyler; bunun için uygulama açılır.
  static Future<void> notify(
    String title,
    String text, {
    String? offerId,
    bool choose = false,
  }) => _call<void>('notify', {
    'title': title,
    'text': text,
    'offer': offerId,
    'choose': choose,
  });

  /// Yanıtlanan ya da vazgeçilen isteğin bildirimini kaldırır.
  static Future<void> clearOfferNotice() async {
    if (Platform.isAndroid) await _call<void>('clearOfferNotice');
  }

  static Future<void> showWindow() async {
    if (Platform.isWindows) await _call<void>('showWindow');
  }

  /// Windows'taki sistem ayarlarının şu anki hali.
  static Future<({bool autostart, bool menu})> shellOptions() async {
    final options = Platform.isWindows
        ? await _call<Map<Object?, Object?>>('shellOptions')
        : null;
    return (
      autostart: options?['autostart'] == true,
      menu: options?['menu'] == true,
    );
  }

  static Future<void> setAutostart(bool on) => _call<void>('setAutostart', on);

  /// [quick], menüde ayrı bir satırla doğrudan gönderilebilen cihazdır.
  static Future<void> setShellMenu(bool on, {QuickTarget? quick}) =>
      _call<void>('setShellMenu', {
        'on': on,
        'id': quick?.id ?? '',
        'name': quick?.name ?? '',
      });

  /// Android'in Paylaş menüsünde doğrudan görünecek cihazlar, önceliklisi başta.
  static Future<void> setShareTargets(List<QuickTarget> targets) async {
    if (!Platform.isAndroid) return;
    await _call<void>('setShareTargets', [
      for (final target in targets)
        {'id': target.id, 'name': target.name, 'platform': target.platform},
    ]);
  }

  /// Ortak pano kullanılıyor mu? Windows'ta kopyalananları dinler, Android'de
  /// sürekli bildirime "Panoyu gönder" düğmesi koyar.
  static Future<void> setClipboardShared(bool on) =>
      _call<void>('setClipboardShared', on);

  /// Panodaki dosyalar, metin ya da görsel. Excel gibi programlar metnin bir de
  /// resmini koyar; metin varken resme bakılmaz.
  static Future<ClipContent> readClip() async {
    final found = await _call<Map<Object?, Object?>>('readClip');
    if (found case {'files': final List<Object?> files}) {
      final paths = files.cast<String>();
      return (
        text: null,
        files: () => Platform.isAndroid
            ? _files
                  .invokeListMethod<Object?>('copy', paths)
                  .then(
                    (copied) =>
                        _toFiles(copied).map(PastedFiles.named).toList(),
                  )
            : LocalFile.expand(paths),
      );
    }
    if (found?['image'] == true) {
      return (text: null, files: () async => [await PastedFiles.save(_save)]);
    }
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return (text: data?.text, files: null);
  }

  static Future<void> _save(String path) async {
    if (await _call<bool>('saveClipImage', path) != true) {
      throw FileSystemException('Panodaki görsel okunamadı', path);
    }
  }

  /// Metni panoya koyar. [age] kadar önce kopyalanmıştı; sistem panonun ondan
  /// yeni olduğunu söylüyorsa dokunmaz ve false döner.
  static Future<bool> writeClip(String text, Duration age) async =>
      await _call<bool>('writeClip', {
        'text': text,
        'age': age.inMilliseconds,
      }) ??
      false;

  /// Uygulama açık değilken ekranın altında kısa bir yazı gösterir.
  static Future<void> toast(String text) async {
    if (Platform.isAndroid) await _call<void>('toast', text);
  }

  /// Windows Güvenlik Duvarı diğer cihazlardan gelen bağlantıları geçiriyor mu?
  static Future<bool> firewallAllows() async =>
      !Platform.isWindows || (await _call<bool>('firewallAllows') ?? true);

  /// Yönetici onayı isteyip bu uygulama için izin kuralı ekler. Onay verilirse
  /// true döner; kural birkaç yüz milisaniye sonra görünür.
  static Future<bool> allowThroughFirewall() async =>
      await _call<bool>('allowThroughFirewall') ?? false;

  /// Alınan dosyayı klasöründe gösterir; [path] klasörse onu açar.
  static Future<void> reveal(String path) => _call<void>('reveal', path);
}
