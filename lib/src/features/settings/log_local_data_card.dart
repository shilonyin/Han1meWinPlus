import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import '../../core/app_design_tokens.dart';
import '../../core/platform_paths.dart';
import '../../../l10n/app_localizations.dart';

/// 打开本地数据时才读索引。日志刷新、窗口尺寸变化和主题变化不触发重复解码。
class LogLocalDataSection extends StatefulWidget {
  const LogLocalDataSection({super.key});

  @override
  State<LogLocalDataSection> createState() => _LogLocalDataSectionState();
}

class _LogLocalDataSectionState extends State<LogLocalDataSection> {
  late final _counts = _readCounts();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final labels = [l.logsFaceCache, l.watchHistory, l.logsImageCache];
    final muted = AppDesignTokens.inkSubtleOf(context);
    return FutureBuilder<List<int?>>(
      future: _counts,
      builder: (context, snapshot) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, file) in _sources.indexed) ...[
            if (i > 0)
              Divider(height: 24, color: AppDesignTokens.dividerOf(context)),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        labels[i],
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        file.$1,
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      switch (snapshot.data?[i]) {
                        null => '—',
                        final count =>
                          file.$1 == 'han1me_images.json'
                              ? l.logsFileCount(count)
                              : l.logsEntryCount(count),
                      },
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 14,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

const _sources = [
  ('face_focus.json', null),
  ('watch_store.json', 'histories'),
  ('han1me_images.json', null),
];

Future<List<int?>> _readCounts() async {
  final root = (await appStorageDirectory()).path;
  return Isolate.run(
    () => [
      for (final (name, key) in _sources)
        _readCount(File(path.join(root, name)), key),
    ],
  );
}

int? _readCount(File file, String? key) {
  try {
    if (!file.existsSync()) return 0;
    return countFromDecoded(jsonDecode(file.readAsStringSync()), key);
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

/// 从已解码的 JSON 里数条目（抽出来给测试直接验证结构与 `countKey`）。
///
/// 顶层是数组或 Map 时数其长度；指定 [countKey] 时只取该键的数组长度。
/// 任何形状不对的情况都返回 0，不抛。
@visibleForTesting
int countFromDecoded(Object? decoded, String? countKey) {
  if (countKey case final key?) {
    final nested = decoded is Map ? decoded[key] : null;
    return nested is List ? nested.length : 0;
  }
  return switch (decoded) {
    Map<dynamic, dynamic>() => decoded.length,
    List<dynamic>() => decoded.length,
    _ => 0,
  };
}
