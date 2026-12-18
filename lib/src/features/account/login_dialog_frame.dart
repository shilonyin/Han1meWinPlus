import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_design_tokens.dart';
import '../../core/app_radius.dart';
import '../../core/app_responsive.dart';
import '../../../l10n/app_localizations.dart';
import '../shared/brand_panel.dart';
import '../shared/press_scale.dart';

/// 对话框最多占多大：宽屏下留出四周空白，窄屏下只留一圈边距。
const double _dialogMaxWidth = 960;
const double _dialogMaxHeight = 760;

/// 窗口不到这个宽度时，对话框收成单栏、不再放右栏。
const double _twoColumnMinWidth = 760;

/// 窗口不到这个高度时，左栏收掉顶部的图标块、对话框只留一圈窄边，把高度都让给登录区。
const double _shortWindowHeight = 760;

/// 左栏与右栏的宽度比：参考图接近一比一，这里给登录网页多留一点。
const int _formFlex = 11;
const int _artFlex = 9;

/// 登录对话框的外壳：左侧是标题、说明和登录区，右侧是品牌面板，右上角有关闭按钮。
///
/// 布局照 YumeZone 的登录弹窗：圆角面板浮在模糊变暗的页面上。
/// 登录区放什么由调用方决定：应用里是站点的登录网页。
/// 右栏默认是品牌面板，有插图时由 [art] 传入；窄屏下整个右栏不显示。
class LoginDialogFrame extends StatelessWidget {
  const LoginDialogFrame({
    super.key,
    required this.title,
    required this.subtitle,
    this.notice,
    required this.loginArea,
    required this.footnote,
    this.actions = const [],
    this.onClose,
    this.art,
  });

  final String title;

  /// 标题下面的一句说明。
  final String subtitle;

  /// 登录区上面的一句提示；省略时不显示。
  final String? notice;

  /// 登录区：应用里是站点的登录网页。
  final Widget loginArea;

  /// 最下面的一行小字。
  final String footnote;

  /// 最下面的文字按钮，例如手动保存、手动录入 Cookies。
  final List<Widget> actions;

  final VoidCallback? onClose;

  /// 右栏的插图；省略时右栏用品牌面板。
  final Widget? art;

  /// 关闭按钮：圆形、半透明深色底，放在右栏的图上。
  Widget _closeButton(BuildContext context) {
    return PressScale(
      child: IconButton(
        tooltip: AppLocalizations.of(context)!.close,
        icon: const Icon(Symbols.close_rounded, size: 18),
        style: IconButton.styleFrom(
          overlayColor: Colors.transparent,
          // 底色够深、再加一圈很淡的白描边：压在主题色面板上时圆钮的边界才看得出来。
          backgroundColor: Colors.black.withValues(alpha: .46),
          foregroundColor: Colors.white,
          side: BorderSide(color: Colors.white.withValues(alpha: .24)),
          minimumSize: const Size(36, 36),
          // 点击区与圆形底面一样大：默认会被撑到 48，圆按钮就偏大、离边缘偏远。
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.zero,
        ),
        onPressed: onClose,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final short = MediaQuery.sizeOf(context).height < _shortWindowHeight;
    return Semantics(
      namesRoute: true,
      label: title,
      child: Dialog(
        insetPadding: EdgeInsets.all(short ? 12 : 24),
        constraints: const BoxConstraints(maxWidth: _dialogMaxWidth, maxHeight: _dialogMaxHeight),
        clipBehavior: Clip.antiAlias,
        backgroundColor: scheme.surface,
        child: SizedBox(
          width: double.infinity,
          height: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final twoColumns = constraints.maxWidth >= _twoColumnMinWidth;
              final form = _form(context, showMark: !short);
              if (twoColumns) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: _formFlex, child: form),
                    Expanded(
                      flex: _artFlex,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          art ?? const BrandPanel(),
                          Positioned(right: 12, top: 12, child: _closeButton(context)),
                        ],
                      ),
                    ),
                  ],
                );
              }
              // 单栏时右栏不显示，关闭按钮改挂在表单右上角。
              return Stack(
                children: [
                  form,
                  Positioned(right: 12, top: 12, child: _closeButton(context)),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 左栏：图标、标题、说明、提示、登录区、小字和文字按钮，自上而下。
  ///
  /// [showMark] 为假时不放顶部的图标块：矮窗口里这几十像素要让给登录区。
  Widget _form(BuildContext context, {required bool showMark}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(36, 32, 36, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showMark) ...[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppDesignTokens.fieldFillOf(context),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(Symbols.person_rounded, size: 24, color: AppDesignTokens.inkSubtleOf(context)),
            ),
            const SizedBox(height: 16),
          ],
          Text(
            title,
            style: TextStyle(
              fontSize: AppResponsive.scaled(context, 26),
              fontWeight: FontWeight.w700,
              height: 1.2,
              color: AppDesignTokens.inkOf(context),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: TextStyle(fontSize: 14, height: 1.5, color: AppDesignTokens.inkSubtleOf(context)),
          ),
          const SizedBox(height: 20),
          if (notice != null && notice!.trim().isNotEmpty) ...[
            // 这句提示说的是下面那块登录区，所以紧贴在它上面。
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Symbols.info_rounded, size: 16, color: AppDesignTokens.inkSubtleOf(context)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    notice!,
                    style: TextStyle(fontSize: 13, height: 1.4, color: AppDesignTokens.inkSubtleOf(context)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          Expanded(child: _loginWell(context)),
          const SizedBox(height: 16),
          Text(
            footnote,
            style: TextStyle(fontSize: 13, height: 1.4, color: AppDesignTokens.inkSubtleOf(context)),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 12),
            // 按钮文字与标题落在同一条左缘上：去掉按钮默认的左右内边距，间隔由 Wrap 给。
            TextButtonTheme(
              data: TextButtonThemeData(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ).merge(TextButtonTheme.of(context).style),
              ),
              child: Wrap(spacing: 24, runSpacing: 4, children: actions),
            ),
          ],
        ],
      ),
    );
  }

  /// 登录区的容器：一圈底色加一道描边，网页还没出来时这里也不是一片空白。
  Widget _loginWell(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppRadius.md);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppDesignTokens.fieldFillOf(context),
        borderRadius: radius,
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: ClipRRect(borderRadius: radius, child: loginArea),
    );
  }
}
