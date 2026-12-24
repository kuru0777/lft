import 'dart:async';

import 'package:lft/core/language.dart';

/// Testler, koştukları bilgisayarın dilinden etkilenmesin.
Future<void> testExecutable(FutureOr<void> Function() main) async {
  isTurkish = true;
  await main();
}
