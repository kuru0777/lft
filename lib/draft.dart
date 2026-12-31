import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core/language.dart';
import 'core/models.dart';

/// Gönderilmek üzere seçilenler: dosyalar, metin ya da ikisi birden.
class Draft {
  Draft({required this.onChanged, required this.onProblem});

  final void Function() onChanged;
  final void Function(String message) onProblem;

  final List<LocalFile> files = [];
  String? _text;

  String? get text => _text;
  set text(String? value) {
    _text = value == null || value.trim().isEmpty ? null : value;
    onChanged();
  }

  bool get isEmpty => files.isEmpty && _text == null;
  bool get isNotEmpty => !isEmpty;

  int get bytes => files.fold(0, (sum, file) => sum + file.size);

  /// Seçilenler okunuyor. Göz açıp kapayana dek bitenlerde hiç true olmaz.
  bool preparing = false;

  Future<void> _queue = Future.value();
  int _waiting = 0;
  Timer? _slow;

  /// Vazgeçilince artar; o sırada okunmakta olanlar bittiğinde eklenmez.
  int _round = 0;

  /// Okunmakta olan bir seçim var; [preparing] true olmasa da.
  bool get isReading => _waiting > 0;

  /// Okunmakta olanlar bitince tamamlanır.
  Future<void> get settled => _queue;

  void _forget() {
    _round++;
    _queue = Future.value();
    _waiting = 0;
    _slow?.cancel();
    _slow = null;
    preparing = false;
  }

  /// Sıraya koyar: sağ tıkla seçilen her dosya ayrı bir istek olarak gelir ve
  /// hiçbiri kaybolmamalı.
  Future<void> add(FutureOr<List<LocalFile>> Function() source) {
    _waiting++;
    _slow ??= Timer(const Duration(milliseconds: 250), () {
      preparing = true;
      onChanged();
    });
    final round = _round;
    return _queue = _queue.then((_) => _add(source, round));
  }

  Future<void> _add(
    FutureOr<List<LocalFile>> Function() source,
    int round,
  ) async {
    if (round != _round) return;
    var added = const <LocalFile>[];
    String? problem;
    try {
      added = await source();
      if (added.isEmpty) {
        problem = tr('Gönderilecek dosya bulunamadı.', 'No files to send.');
      }
    } on Object catch (error) {
      debugPrint('Dosya eklenemedi: $error');
      problem = tr(
        'Dosyalar eklenemedi. Erişim iznini kontrol et.',
        'Could not add the files. Check that you have access to them.',
      );
    }
    if (round != _round) return;
    final known = {for (final file in files) file.path};
    files.addAll(added.where((file) => known.add(file.path)));
    if (--_waiting == 0) {
      _slow?.cancel();
      _slow = null;
      preparing = false;
    }
    if (problem != null) onProblem(problem);
    onChanged();
  }

  void remove(LocalFile file) {
    files.remove(file);
    onChanged();
  }

  void clear() {
    _forget();
    files.clear();
    text = null;
  }

  /// Seçilenleri alıp yerini boşaltır. Hâlâ okunanlar bir sonrakine kalır.
  ({List<LocalFile> files, String? text}) take() {
    final taken = (files: List.of(files), text: _text);
    files.clear();
    _text = null;
    onChanged();
    return taken;
  }

  /// Gönderilemeyeni geri koyar; bu arada yeni bir şey seçildiyse dokunmaz.
  void restore(({List<LocalFile> files, String? text}) taken) {
    if (isNotEmpty) return;
    files.addAll(taken.files);
    _text = taken.text;
    onChanged();
  }
}
