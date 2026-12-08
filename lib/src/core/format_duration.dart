/// 时长 → `mm:ss` 或 `h:mm:ss`。
///
/// 播放器控制条与播放页顶栏各有一份逐字相同的实现，抽到这里共用。
/// 超过一小时才带小时段，否则是 `mm:ss`。
String formatDuration(Duration duration) {
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return duration.inHours > 0
      ? '${duration.inHours}:$minutes:$seconds'
      : '$minutes:$seconds';
}
