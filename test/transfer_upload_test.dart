import 'support/transfers.dart';

/// Eski sürümlerle ve şifrelemesi olmayanlarla: dosya başına bir istek.
void main() => transferTests(port: 54480, sealed: false);
