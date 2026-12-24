import 'package:flutter_test/flutter_test.dart';
import 'package:lft/core/models.dart';
import 'package:lft/core/transfer_log.dart';

void main() {
  Transfer transfer(int number) => Transfer(
    id: '$number',
    direction: TransferDirection.send,
    peer: const Peer(id: 'p', name: 'p', platform: 'p', address: 'p', port: 1),
    files: const [FileMeta(id: '0', name: 'a', size: 10)],
  );

  test('bitenler birikmez, sürenler listeden düşmez', () {
    var changes = 0;
    final log = TransferLog(onChanged: () => changes++, onProgress: () {});
    final running = transfer(0);
    log.add(running, release: (_) {});
    for (var i = 1; i <= 300; i++) {
      final done = transfer(i);
      log
        ..add(done, release: (_) {})
        ..finish(done, TransferStatus.done);
    }
    expect(log.all.length, inInclusiveRange(100, 102));
    expect(log.all, contains(running));
    expect(log.all.first.id, '300');
    expect(changes, 601);
    log.removeFinished();
    expect(log.all, [running]);
  });

  test('biten aktarım bir kez bırakılır ve bir daha değişmez', () async {
    final released = <TransferStatus>[];
    final log = TransferLog(onChanged: () {}, onProgress: () {});
    final t = transfer(1);
    log
      ..add(t, release: released.add)
      ..begin(t)
      ..finish(t, TransferStatus.cancelled, 'neden')
      ..finish(t, TransferStatus.failed, 'başka')
      ..begin(t);
    await log.failUnlessTold(t, 'koptu');
    expect(released, [TransferStatus.cancelled]);
    expect((t.status, t.error), (TransferStatus.cancelled, 'neden'));
  });

  test('ilerleme ayrı ve seyrek haber verilir', () {
    var changes = 0, ticks = 0;
    final log = TransferLog(
      onChanged: () => changes++,
      onProgress: () => ticks++,
    );
    final t = transfer(1);
    log
      ..add(t, release: (_) {})
      ..begin(t);
    changes = 0;
    for (var i = 0; i < 10; i++) {
      log.progress(t, 1);
    }
    expect((changes, ticks, t.doneBytes), (0, 1, 10));
  });
}
