import 'package:flutter/material.dart';
import 'package:g1455/g1455.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_dialog.dart';

class AppExitCoordinator {
  var _dialogOpen = false;
  var _branchBackHandled = false;

  bool consumeBranchBackHandled() {
    if (!_branchBackHandled) return false;
    _branchBackHandled = false;
    return true;
  }

  void markBranchBackHandled() {
    _branchBackHandled = true;
  }

  void clearBranchBackHandled() {
    _branchBackHandled = false;
  }

  Future<bool> confirmExit(BuildContext context) async {
    if (_dialogOpen) return false;
    _dialogOpen = true;
    try {
      final l10n = AppLocalizations.of(context)!;
      final confirmed = await showAppDialog<bool>(
        context: context,
        // 玻璃警告框：只有标题与两个动作，是 g1455 里唯一能直接接上的对话框形态
        // （它没有 content，其余 60 处带自定义内容的 AlertDialog 换不了）。
        builder: (dialogContext) => GlassAlert(
          title: Text(l10n.confirmExitTitle),
          actions: [
            GlassAlertAction(
              label: l10n.cancel,
              onPressed: () => Navigator.pop(dialogContext, false),
            ),
            GlassAlertAction(
              label: l10n.confirm,
              isDefault: true,
              onPressed: () => Navigator.pop(dialogContext, true),
            ),
          ],
        ),
      );
      return confirmed ?? false;
    } finally {
      _dialogOpen = false;
    }
  }
}
