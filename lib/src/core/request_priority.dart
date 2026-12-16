/// 请求调度优先级。
///
/// 数值越大越先拿到名额：用户主动打开页面最高，页面正常加载其次，
/// 封面元数据、番剧表预取和悬停预览最低。
enum RequestPriority { prefetch, normal, interactive }

/// 按优先级出队、同级内保持先进先出的等待队列。
class PriorityWaitQueue<T> {
  final _items = <({RequestPriority priority, int sequence, T value})>[];
  var _sequence = 0;

  bool get isEmpty => _items.isEmpty;

  void add(RequestPriority priority, T value) {
    _items.add((
      priority: priority,
      sequence: _sequence++,
      value: value,
    ));
  }

  T? takeNext() {
    if (_items.isEmpty) return null;
    var best = 0;
    for (var index = 1; index < _items.length; index++) {
      final item = _items[index];
      final current = _items[best];
      if (item.priority.index > current.priority.index ||
          (item.priority == current.priority &&
              item.sequence < current.sequence)) {
        best = index;
      }
    }
    return _items.removeAt(best).value;
  }

  List<T> takeAll() {
    final ordered = [..._items]
      ..sort((left, right) {
        final byPriority =
            right.priority.index.compareTo(left.priority.index);
        if (byPriority != 0) return byPriority;
        return left.sequence.compareTo(right.sequence);
      });
    _items.clear();
    return [for (final item in ordered) item.value];
  }
}
