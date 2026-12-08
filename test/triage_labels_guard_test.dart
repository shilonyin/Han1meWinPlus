import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 守卫：五个 triage label 必须在远端仓库上存在。
///
/// 原本 `docs/agents/triage-labels.md` 用一张表格记这五个 label —— 那是
/// `gh label list` 的镜像，label 被改名或删掉时文档不会跟着变。现在这张表
/// 就是**唯一事实源**：改 label 名必须同时改这里，测试会拦住不一致。
///
/// ## 为什么用测试而不是 git hook
///
/// `docs/agents/issue-tracker.md` 那套依赖 `deck_*` 工具（当前环境不可用），
/// 而 `gh` 是仓库里唯一可用的 issue 通道。测试由 `flutter test` 跑，不需要
/// 每个开发者手动装 hook。
///
/// ## 怎么跑
///
/// 需要 `gh` 已登录（本仓库的 CI 里没有 `gh` 也没有 `flutter test`，所以这条
/// 只在本地生效）。`gh` 不可用时跳过 —— 守卫的意义是「改名时拦住」，
/// 不是「没登录 gh 就让测试红」。
void main() {
  const repo = 'shilonyin/Han1meWinPlus';

  /// 五个规范 triage 角色，label 字符串等于角色名。
  const triageLabels = [
    'needs-triage',
    'needs-info',
    'ready-for-agent',
    'ready-for-human',
    'wontfix',
  ];

  Future<Set<String>?> remoteLabels() async {
    final result = await Process.run(
      'gh',
      ['label', 'list', '--repo', repo, '--limit', '200', '--json', 'name'],
      runInShell: true,
    );
    if (result.exitCode != 0) return null;
    final out = '${result.stdout}'.trim();
    if (out.isEmpty || !out.startsWith('[')) return null;
    return RegExp(r'"name"\s*:\s*"([^"]+)"')
        .allMatches(out)
        .map((m) => m.group(1)!)
        .toSet();
  }

  test('五个 triage label 在远端存在', () async {
    final labels = await remoteLabels();
    if (labels == null) {
      // gh 不可用 / 未登录：跳过而不是失败。
      return;
    }
    final missing = triageLabels.where((label) => !labels.contains(label)).toList();
    expect(
      missing,
      isEmpty,
      reason: '远端缺这些 label（改名或误删了）：$missing\n'
          '要么在 GitHub 上补回来，要么改这里的常量 —— 但两者必须一致。',
    );
  });

  test('triage label 名字唯一且无重复', () {
    expect(triageLabels.toSet().length, triageLabels.length);
  });
}
