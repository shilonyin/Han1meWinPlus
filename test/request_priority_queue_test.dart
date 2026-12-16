import 'package:flutter_test/flutter_test.dart';
import 'package:han1me_win_plus/src/core/request_priority.dart';

void main() {
  test('优先队列按优先级出队，同级保持先进先出', () {
    final queue = PriorityWaitQueue<String>();
    queue.add(RequestPriority.prefetch, 'prefetch-1');
    queue.add(RequestPriority.normal, 'normal-1');
    queue.add(RequestPriority.interactive, 'interactive-1');
    queue.add(RequestPriority.normal, 'normal-2');
    queue.add(RequestPriority.prefetch, 'prefetch-2');

    expect(
      [
        queue.takeNext(),
        queue.takeNext(),
        queue.takeNext(),
        queue.takeNext(),
        queue.takeNext(),
        queue.takeNext(),
      ],
      [
        'interactive-1',
        'normal-1',
        'normal-2',
        'prefetch-1',
        'prefetch-2',
        null,
      ],
    );
  });

  test('takeAll 清空队列并按调度顺序返回', () {
    final queue = PriorityWaitQueue<String>();
    queue.add(RequestPriority.prefetch, 'prefetch');
    queue.add(RequestPriority.normal, 'normal');
    queue.add(RequestPriority.interactive, 'interactive');

    expect(queue.takeAll(), ['interactive', 'normal', 'prefetch']);
    expect(queue.isEmpty, isTrue);
  });
}
