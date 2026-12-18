import 'dart:async' show unawaited;
import 'dart:math' show Random, min;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:material_symbols_icons/symbols.dart';

import '../../../l10n/app_localizations.dart';
import '../../core/app_design_tokens.dart';
import '../../core/app_logger.dart';
import '../../core/app_motion.dart';
import '../../core/app_radius.dart';
import '../../core/decode_size.dart';
import '../../data/han1me_repository.dart';
import '../../data/remote/login_outcome.dart';
import '../../data/remote/windows_connection_factory.dart';
import '../../domain/models/video.dart';
import '../explore/explore_controller.dart';
import '../settings/settings_controller.dart';
import '../shared/app_image_cache.dart';
import '../shared/brand_panel.dart';
import '../shared/press_scale.dart';
import 'account_controller.dart';
import 'captcha_pane.dart';

/// 窗口不到这个宽度时，对话框收成单栏、不放右栏。
const double _twoColumnMinWidth = 760;

/// 对话框的宽度：宽窗口下两栏，窄窗口下单栏。
const double _dialogWidth = 880;
const double _narrowDialogWidth = 480;

/// 人机验证的挑战窗口开着时，对话框长到这么高。验证服务的挑战窗口约 400×600，得给它留出地方；
/// 窗口比这还矮时取窗口允许的最大值。
const double _challengeDialogHeight = 640;

/// 对话框四周留的边，和 [Dialog] 的内边距一致。
const double _dialogInset = 24;

/// 人机验证窗的状态；默认新建一个。测试里换成替身。
final captchaControllerProvider = Provider<CaptchaController>((_) => CaptchaController());

/// 造人机验证窗的办法。默认是真的那个（内嵌站点的登录页）；测试里换成不建网页的替身。
final captchaPaneBuilderProvider = Provider<Widget Function(BuildContext context, CaptchaController controller)?>((_) => null);

/// 登录对话框：邮箱、密码两个输入框，下面一块站点的人机验证，直连提交到站点，不嵌站点的登录网页。
///
/// 人机验证那一块是站点登录页裁成的：令牌、验证结果和会话都在那个页面里，提交也在那里做。
/// 右栏是首页推荐里随机挑的一张封面；没有数据、图还在路上或加载失败时，底下垫着品牌面板。
/// 站点被防护拦下、或那个页面建不出来时，这里给出提示和一个「用站点登录页」的备用入口。
class LoginDialog extends ConsumerStatefulWidget {
  const LoginDialog({super.key, this.captcha, this.captchaPaneBuilder});

  /// 人机验证窗的状态；不传时新建一个。
  final CaptchaController? captcha;

  /// 造人机验证窗的办法；不传时用真的那个。
  final Widget Function(BuildContext context, CaptchaController controller)? captchaPaneBuilder;

  @override
  ConsumerState<LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends ConsumerState<LoginDialog> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _frameKey = GlobalKey();
  final _anchorKey = GlobalKey();
  final _scrollKey = GlobalKey();

  /// 窗口矮时表单可以滚动。一滚，人机验证窗得跟着它在表单里的位子走。
  late final ScrollController _scroll = ScrollController()..addListener(_measureAnchor);

  late final CaptchaController _captcha = widget.captcha ?? ref.read(captchaControllerProvider);

  /// 右栏挑的是推荐里的哪一张：打开时定一次，重建（比如首页数据后到）也不换图。
  final int _seed = Random().nextInt(1 << 31);

  var _obscurePassword = true;
  var _submitting = false;
  LoginAttempt? _failure;

  /// 人机验证窗该待的位置和大小，以及整块对话框的尺寸。都要排完第一帧才量得到。
  Rect _anchorRect = Rect.zero;
  Size _frameSize = Size.zero;

  /// 给人机验证窗留的位子此刻在不在表单的可视区里（窗口矮、表单滚动时它会滚出去）。
  bool _anchorVisible = true;

  /// 上次告诉网页的勾选框落点和藏没藏，变了才再说一遍。
  Offset? _lastPin;
  bool? _lastHidden;

  /// 上次记进日志的验证窗几何，变了才记（网页那边每 600ms 报一次状态）。
  String _lastGeometry = '';

  /// 记下验证窗此刻的几何。
  ///
  /// 挑战窗口在网页里量出来完全在视口内（日志里的「出框」是空的），屏幕上却右侧被切，
  /// 说明被切的是 WebView 那一侧。
  /// 要分清是「布局给的框比网页自报的视口窄」还是「框一样大、但 HWND 摆得偏了」，
  /// 就得把这两组数摆在一起看。
  void _logGeometry(Rect rect, bool hide) {
    if (!mounted) return;
    final media = MediaQuery.of(context);
    final dpr = media.devicePixelRatio;
    final frame = _frameKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = frame?.localToGlobal(Offset.zero);
    final text = '铺满=${_captcha.coverAll} 隐藏=$hide '
        '布局框=${rect.width.toStringAsFixed(1)}x${rect.height.toStringAsFixed(1)}@${rect.left.toStringAsFixed(1)},${rect.top.toStringAsFixed(1)} '
        '对话框=${_frameSize.width.toStringAsFixed(1)}x${_frameSize.height.toStringAsFixed(1)} '
        '屏幕原点=${origin == null ? '?' : '${origin.dx.toStringAsFixed(1)},${origin.dy.toStringAsFixed(1)}'} '
        'DPR=$dpr 窗口=${media.size.width.toStringAsFixed(0)}x${media.size.height.toStringAsFixed(0)} '
        '物理宽=${(rect.width * dpr).toStringAsFixed(0)}';
    if (text == _lastGeometry) return;
    _lastGeometry = text;
    AppLogger.instance.info('验证窗几何: $text', tag: 'login');
  }

  @override
  void dispose() {
    _scroll.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final windowSize = MediaQuery.sizeOf(context);
    final narrow = windowSize.width < _twoColumnMinWidth;
    final paneBuilder = widget.captchaPaneBuilder ?? ref.watch(captchaPaneBuilderProvider);
    final windowHeight = windowSize.height;
    return ListenableBuilder(
      listenable: _captcha,
      builder: (context, _) {
        // 状态每次都从这里读：监听器只重建这一段，外面算好的值不会跟着变。
        final coverAll = _captcha.coverAll;
        // 验证码窗的位置这一帧排完才知道：量到变化再重建一次。
        // 盖住与否一变，勾选框的落点也要重新告诉网页，所以跟着这一段一起调度。
        WidgetsBinding.instance.addPostFrameCallback((_) => _measureAnchor());
        // 挑战窗口开着时对话框长高，装得下它。
        final minHeight = coverAll ? min(_challengeDialogHeight, windowHeight - _dialogInset * 2) : 0.0;
        return Semantics(
          namesRoute: true,
          label: l10n.login,
          child: Dialog(
            insetPadding: const EdgeInsets.all(_dialogInset),
            clipBehavior: Clip.antiAlias,
            backgroundColor: Theme.of(context).colorScheme.surface,
            shape: AppRadius.smooth(AppRadius.xl),
            // 对话框不比窗口大：宽高都不超过窗口减去四周的边，窗口矮时表单可以滚动。
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: windowHeight - _dialogInset * 2),
              child: SizedBox(
                width: min(narrow ? _narrowDialogWidth : _dialogWidth, windowSize.width - _dialogInset * 2),
                // 挑战窗口开着时给一个确定的高度：验证码窗要把这块整个盖住，不能让它撑到窗口的最大值。
                child: coverAll
                    ? SizedBox(height: minHeight, child: _frame(context, l10n, narrow, paneBuilder, coverAll: true))
                    : _frame(context, l10n, narrow, paneBuilder, coverAll: false),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 量验证码窗的位置：以表单里给它留的那个位子为准。
  void _measureAnchor() {
    if (!mounted) return;
    final frame = _frameKey.currentContext?.findRenderObject() as RenderBox?;
    final anchor = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (frame == null || anchor == null || !frame.hasSize || !anchor.hasSize) return;
    final origin = anchor.localToGlobal(Offset.zero, ancestor: frame);
    final rect = Rect.fromLTWH(origin.dx, origin.dy, anchor.size.width, anchor.size.height);
    // 位子滚出表单的可视区（窗口矮的时候）就不摆验证码窗了，免得它浮在别处。
    final scroll = _scrollKey.currentContext?.findRenderObject() as RenderBox?;
    final viewport = scroll == null || !scroll.hasSize ? null : scroll.localToGlobal(Offset.zero, ancestor: frame) & scroll.size;
    final visible = viewport == null || rect.overlaps(viewport);
    // 网页盖住对话框时，勾选框要钉回它在对话框里的位子，不能跟着网页的左上角跳走；
    // 只有勾选框那么大时，它就在网页的左上角。
    final pin = _captcha.coverAll ? origin : Offset.zero;
    if (pin != _lastPin) {
      _lastPin = pin;
      unawaited(_captcha.placeAnchor(pin.dx, pin.dy));
    }
    final hidden = _captcha.challengeOpen;
    if (hidden != _lastHidden) {
      _lastHidden = hidden;
      unawaited(_captcha.setBoxHidden(hidden));
    }
    // 验证窗实际会用的那个框：铺满时是整块对话框，否则是表单里留给它的那一格。
    final windowRect = _captcha.coverAll ? Rect.fromLTWH(0, 0, frame.size.width, frame.size.height) : rect;
    _logGeometry(windowRect, false);
    if (rect == _anchorRect && frame.size == _frameSize && visible == _anchorVisible) return;
    setState(() {
      _anchorRect = rect;
      _frameSize = frame.size;
      _anchorVisible = visible;
    });
  }

  /// 对话框本体：下面是两栏（或窄窗口的单栏），上面是人机验证窗。
  Widget _frame(BuildContext context, AppLocalizations l10n, bool narrow, Widget Function(BuildContext, CaptchaController)? paneBuilder, {required bool coverAll}) => Stack(
        key: _frameKey,
        // 对话框长高时两栏跟着撑满，右栏的图不留一截空白。
        fit: coverAll ? StackFit.expand : StackFit.loose,
        children: [
          if (narrow)
            _scrollable(_form(context, l10n, showClose: true))
          else
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 11, child: _scrollable(_form(context, l10n, showClose: false))),
                  Expanded(
                    flex: 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _ArtworkPane(seed: _seed),
                        Positioned(right: 16, top: 16, child: _closeButton(onArt: true)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          // 挑战窗口底下垫一层遮罩：底下的表单退后，挑战是当前唯一要处理的事。
          // 验证码窗画在它上面，挑战才不会被压住。
          if (_captcha.coverAll)
            const Positioned.fill(key: ValueKey('captcha-scrim'), child: ColoredBox(color: Color(0x73000000))),
          _captchaWindow(context, paneBuilder),
        ],
      );

  /// 表单外面的一层：窗口矮的时候可以滚动。右栏跟着表单的高度走。
  Widget _scrollable(Widget child) => SingleChildScrollView(key: _scrollKey, controller: _scroll, child: child);

  /// 人机验证窗：平时只有勾选框那么大，摆在表单给它留的位子上；
  /// 鼠标点进勾选框、挑战窗口要弹出来时扩成盖住整个对话框，挑战才摆得下、也显示在最上面。
  Widget _captchaWindow(BuildContext context, Widget Function(BuildContext, CaptchaController)? paneBuilder) {
    final controller = _captcha;
    if (!controller.coverAll && (_anchorRect == Rect.zero || !_anchorVisible)) return const SizedBox.shrink();
    final rect = controller.coverAll ? Rect.fromLTWH(0, 0, _frameSize.width, _frameSize.height) : _anchorRect;
    // 勾选框还没画出来、或加载失败时让点击穿过去：底下摆着重试按钮。
    // 网页铺满对话框时一律不拦：那种状态底下没有任何可点的东西，拦了就成了
    // 「看得见验证、点哪儿都没反应」，比不显示更糟。
    final ignore = !controller.coverAll &&
        (controller.failed || (!controller.ready && !controller.challengePage && !controller.pendingChallenge));
    // 这三种状态下整块网页要藏起来：
    //  - 勾选框还没画出来：裁剪样式要等 `.h-captcha iframe` 出现才装得上，在那之前
    //    这块 302×76 的小窗里塞的是站点登录页的页头（favicon / 搜索 / 头像）。
    //  - 已经登录成功、正在读资料接会话：页面已经跳到站点首页，要跑几秒才收尾。
    //  - 加载失败：底下那块位子要露出「失败原因 + 重试」。
    // 藏起来后露出的正是表单里那块位子底下的「加载中」。
    //
    // 失败这一条**不能漏**：网页是独立的 HWND 窗口，盖在上面时底下那行失败提示
    // 完全看不见，而 `IgnorePointer` 只挡点击、不挡显示 —— 用户看到的是一块灰，
    // 既看不到原因也点不到重试（实测就是加载失败时验证区一片空白）。
    //
    // 靠把布局尺寸压到 0 来藏：网页是独立的 HWND 窗口，Flutter 的 Opacity 与 ClipRect
    // 都只作用于合成层，管不到它 —— 实测 ClipRect 裁成 0 尺寸后网页照样显示。
    // 尺寸为 0 时 HWND 没有可显示区域，才是真的看不见。
    //
    // 网页始终留在树里、只是没有尺寸：摘出去它就不会创建，`ready` 永远不来 —— 死锁。
    // 铺满状态一律不藏：Cloudflare 挑战页和挑战窗口都得靠完整视口才点得到。
    final hide = !controller.coverAll &&
        (!controller.ready || controller.loggingIn || controller.failed);
    return Positioned(
      left: rect.left,
      top: rect.top,
      width: hide ? 0 : rect.width,
      height: hide ? 0 : rect.height,
      child: IgnorePointer(
        ignoring: ignore,
        child: Semantics(
          label: AppLocalizations.of(context)!.loginCaptchaLabel,
          child: paneBuilder?.call(context, controller) ?? CaptchaPane(controller: controller),
        ),
      ),
    );
  }

  /// 左栏：图标、标题和一句说明，两个输入框，一块人机验证，登录按钮，最后是小字和两个备用入口。
  Widget _form(BuildContext context, AppLocalizations l10n, {required bool showClose}) {
    final inkSubtle = AppDesignTokens.inkSubtleOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 24, 40, 24),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppDesignTokens.fieldFillOf(context),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Icon(Symbols.person_rounded, size: 22, color: inkSubtle),
                ),
                const Spacer(),
                if (showClose) ...[
                  const SizedBox(width: 16),
                  _closeButton(onArt: false),
                ],
              ],
            ),
            const SizedBox(height: 16),
            Text(l10n.login, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: AppDesignTokens.inkOf(context))),
            const SizedBox(height: 6),
            Text(l10n.loginSubtitle, style: TextStyle(fontSize: 13, height: 1.4, color: inkSubtle)),
            const SizedBox(height: 20),
            TextFormField(
              controller: _email,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              style: TextStyle(fontSize: 14.5, color: AppDesignTokens.inkOf(context)),
              decoration: InputDecoration(
                labelText: l10n.loginEmailLabel,
                hintText: l10n.loginEmailHint,
                prefixIcon: Icon(Symbols.mail_rounded, size: 20, color: inkSubtle),
              ),
              validator: (value) => value == null || value.trim().isEmpty ? l10n.loginEmptyEmail : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              obscureText: _obscurePassword,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              style: TextStyle(fontSize: 14.5, color: AppDesignTokens.inkOf(context)),
              decoration: InputDecoration(
                labelText: l10n.loginPasswordLabel,
                prefixIcon: Icon(Symbols.lock_rounded, size: 20, color: inkSubtle),
                suffixIcon: PressScale(
                  child: IconButton(
                    tooltip: _obscurePassword ? l10n.loginShowPassword : l10n.loginHidePassword,
                    onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                    icon: Icon(_obscurePassword ? Symbols.visibility_rounded : Symbols.visibility_off_rounded, size: 20, color: inkSubtle),
                  ),
                ),
              ),
              onFieldSubmitted: (_) => _submit(),
              validator: (value) => value == null || value.isEmpty ? l10n.loginEmptyPassword : null,
            ),
            // 失败提示夹在密码框和人机验证之间：「请先勾选下方的人机验证」说的就是紧挨着的下面那块。
            _FailureLine(attempt: _failure, onUseSitePage: _useSitePage),
            const SizedBox(height: 16),
            // 人机验证窗摆在这个位子上。底下是它的加载中 / 失败提示，网页本身透明地盖在上面。
            // 居中放：验证控件定宽 302，靠左会与整列的邮箱框对不齐。
            Center(
              child: SizedBox(
                key: _anchorKey,
                width: captchaBoxWidth,
                height: captchaBoxHeight,
                child: _captchaStatus(context, l10n),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: PressScale(
                child: FilledButton(
                  onPressed: _submitting ? null : _submit,
                  child: _submitting
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(l10n.login),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(l10n.loginPrivacyHint, style: TextStyle(fontSize: 12, color: inkSubtle)),
            const SizedBox(height: 2),
            // 两条备用路线：直连走不通时才用得上，降成常规灰字，不跟主动作抢注意力。
            Wrap(
              spacing: 4,
              runSpacing: 2,
              children: [
                PressScale(
                  child: TextButton(
                    onPressed: _submitting ? null : () => context.push('/login/cookies'),
                    style: TextButton.styleFrom(overlayColor: Colors.transparent, foregroundColor: inkSubtle, padding: const EdgeInsets.symmetric(horizontal: 8)),
                    child: Text(l10n.manualCookieLogin, style: const TextStyle(fontSize: 12.5)),
                  ),
                ),
                PressScale(
                  child: TextButton(
                    onPressed: _submitting ? null : _useSitePage,
                    style: TextButton.styleFrom(overlayColor: Colors.transparent, foregroundColor: inkSubtle, padding: const EdgeInsets.symmetric(horizontal: 8)),
                    child: Text(l10n.loginUseSitePage, style: const TextStyle(fontSize: 12.5)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 人机验证那一块在网页画出来之前的占位：加载中的一句话，或加载失败的原因和重试。
  Widget _captchaStatus(BuildContext context, AppLocalizations l10n) {
    final inkSubtle = AppDesignTokens.inkSubtleOf(context);
    final error = Theme.of(context).colorScheme.error;
    final controller = _captcha;
    // 勾选框已经画出来：这一块完全交给网页。网页是透明的，底下再摆东西会透出来叠在勾选框上。
    // Cloudflare 挑战页同理：整块网页已经铺开，底下不能再垫一行加载提示。
    if ((controller.ready || controller.challengePage || controller.pendingChallenge) && !controller.failed) return const SizedBox.shrink();
    // 已经有站点会话时不需要验证：显示一句说明，不再转圈。
    // 失败时优先显示具体原因（超时 / 连不上），没有就退回一句通用说明。
    final message = controller.sessionActive
        ? l10n.loginCaptchaNotNeeded
        : controller.failed
            ? (controller.failureReason ?? l10n.loginCaptchaFailed)
            : l10n.loginCaptchaLoading;
    if (controller.sessionActive) {
      return Row(children: [
        Icon(Symbols.check_circle_rounded, size: 16, color: inkSubtle),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: TextStyle(fontSize: 12.5, height: 1.35, color: inkSubtle))),
      ]);
    }
    final textStyle = TextStyle(fontSize: 12.5, height: 1.35, color: controller.failed ? error : inkSubtle);
    return Semantics(
      label: message,
      child: Row(
        children: [
          if (controller.failed)
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Symbols.error_rounded, size: 16, color: error))
          else
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textStyle,
            ),
          ),
          if (controller.failed)
            PressScale(
              child: TextButton(
              onPressed: () => unawaitedRetry(),
              style: TextButton.styleFrom(
                overlayColor: Colors.transparent,
                foregroundColor: error,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(controller.sessionStale ? l10n.loginClearSessionRetry : l10n.retry, style: const TextStyle(fontSize: 12.5)),
              ),
            ),
        ],
      ),
    );
  }

  /// 重试加载人机验证：换一块新网页重新来，旧的（卡住的）那块直接丢掉。
  /// 会话由验证窗在每次建网页之前清，不用这里再交代。
  void unawaitedRetry() => _captcha.retry();

  Widget _closeButton({required bool onArt}) => PressScale(
        child: IconButton.filled(
          tooltip: AppLocalizations.of(context)!.close,
          onPressed: () => Navigator.of(context).maybePop(),
          style: IconButton.styleFrom(
            overlayColor: Colors.transparent,
            // 压在图片或主题色面板上时底色够深、再加一圈很淡的白描边，圆钮的边界才看得出来。
            backgroundColor: onArt ? Colors.black.withValues(alpha: .46) : AppDesignTokens.fieldFillOf(context),
            foregroundColor: onArt ? Colors.white : AppDesignTokens.inkOf(context),
            side: onArt ? BorderSide(color: Colors.white.withValues(alpha: .24)) : BorderSide.none,
            minimumSize: const Size(36, 36),
            fixedSize: const Size(36, 36),
            padding: EdgeInsets.zero,
            iconSize: 18,
          ),
          icon: const Icon(Symbols.close_rounded),
        ),
      );

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context)!;
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _submitting = true;
      _failure = null;
    });
    LoginAttempt attempt;
    try {
      attempt = await _signIn(_email.text.trim(), _password.text, l10n);
    } catch (error, stack) {
      AppLogger.instance.warning('登录失败: $error', tag: 'login');
      AppLogger.instance.debug('$stack', tag: 'login');
      attempt = const LoginAttempt(LoginOutcome.unknown, null);
    }
    if (!mounted) return;
    if (attempt.outcome == LoginOutcome.success) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _submitting = false;
      _failure = attempt;
    });
  }

  /// 提交登录。人机验证所在的页面能用时就在那个页面里提交，令牌、验证结果和会话才对得上；
  /// 那个页面建不出来时退回直连（不带验证结果，站点多半会要验证）。
  Future<LoginAttempt> _signIn(String email, String password, AppLocalizations l10n) async {
    final baseUrl = ref.read(settingsProvider).valueOrNull?.resolvedBaseUrl ?? 'https://hanime1.com';
    final captcha = _captcha;
    // 站点把登录页重定向走了：网页里已有有效会话，不需要账号密码也不需要验证，直接接住会话。
    if (captcha.sessionActive) {
      AppLogger.instance.info('检测到已有站点会话，直接完成登录', tag: 'login');
      return _adoptExistingSession(baseUrl, captcha, l10n);
    }
    if (!captcha.available) return ref.read(accountProvider.notifier).login(email, password);
    if (!captcha.solved) return const LoginAttempt(LoginOutcome.captchaPending, null);
    final attempt = await captcha.submitInPage(email, password);
    if (attempt.outcome != LoginOutcome.success) return attempt;
    // 登录成了：让那个页面走到首页读资料，再把会话接过来。
    final hint = await captcha.openHomeAndReadProfile(Uri.parse(baseUrl));
    final cookie = await ref.read(han1meHttpClientProvider).webViewCookiesFor(await _cookieUrls(baseUrl, captcha));
    final session = cookie.split(';').where((part) => part.trim().toLowerCase().split('=').first != 'cf_clearance').join(';').trim();
    if (session.isEmpty) return LoginAttempt(LoginOutcome.unknown, l10n.loginNoSession);
    await ref.read(accountProvider.notifier).saveCookie(cookie, hint: hint);
    return attempt;
  }

  /// 接住网页里已有的会话：读资料、保存 cookie。不需要提交账号密码。
  Future<LoginAttempt> _adoptExistingSession(String baseUrl, CaptchaController captcha, AppLocalizations l10n) async {
    final hint = await captcha.readProfileHere();
    final cookie = await ref.read(han1meHttpClientProvider).webViewCookiesFor(await _cookieUrls(baseUrl, captcha));
    final session = cookie.split(';').where((part) => part.trim().toLowerCase().split('=').first != 'cf_clearance').join(';').trim();
    if (session.isEmpty) return LoginAttempt(LoginOutcome.unknown, l10n.loginNoSession);
    await ref.read(accountProvider.notifier).saveCookie(cookie, hint: hint);
    return const LoginAttempt(LoginOutcome.success, null);
  }

  /// 采集会话时要查的地址：页面此刻的域名、设置里的域名、全部镜像域。
  ///
  /// 登录后页面可能停在镜像域或 www. 子域上，只查设置里那一个会什么都取不到。
  Future<Iterable<String>> _cookieUrls(String baseUrl, CaptchaController captcha) async {
    final urls = <String>{};
    final current = await captcha.currentOrigin();
    if (current != null) urls.add(current);
    final base = Uri.tryParse(baseUrl);
    if (base != null && base.host.isNotEmpty) urls.add('${base.scheme}://${base.authority}/');
    for (final host in WindowsConnectionFactory.hanimeHosts) {
      urls.add('https://$host/');
    }
    return urls;
  }

  /// 备用路线：换成站点的登录网页。那里带着人机验证控件，也过得了站点的防护。
  void _useSitePage() => context.pushReplacement('/login/web');
}

/// 一行失败提示。没有失败时占 0 高；出现时淡入。
///
///
/// 不做高度过渡：提示里带按钮时，那种过渡在这块内容上等不到稳定。
class _FailureLine extends StatelessWidget {
  const _FailureLine({required this.attempt, required this.onUseSitePage});

  final LoginAttempt? attempt;
  final VoidCallback onUseSitePage;

  @override
  Widget build(BuildContext context) {
    final current = attempt;
    final l10n = AppLocalizations.of(context)!;
    final error = Theme.of(context).colorScheme.error;
    // 要人机验证、或被站点防护拦下时，站点登录页是走得通的路：把入口摆在提示旁边。
    final offerSitePage = current != null && (current.outcome == LoginOutcome.captchaRequired || current.outcome == LoginOutcome.cloudflareBlocked);
    if (current == null) return const SizedBox(width: double.infinity);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: motionDuration(context, AppMotion.standard),
      curve: AppMotion.standardCurve,
      builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
      child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Symbols.error_rounded, size: 16, color: error)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_messageFor(current, l10n), style: TextStyle(fontSize: 13, height: 1.4, color: error)),
                  ),
                  if (offerSitePage)
                    PressScale(
                      child: TextButton(
                        onPressed: onUseSitePage,
                        style: TextButton.styleFrom(
                          overlayColor: Colors.transparent,
                          foregroundColor: error,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 30),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(l10n.loginUseSitePage, style: const TextStyle(fontSize: 12.5)),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  /// 只说用户能看懂的原因。接口给的原文（比如被拦的地址）不摆到界面上。
  String _messageFor(LoginAttempt attempt, AppLocalizations l10n) => switch (attempt.outcome) {
        LoginOutcome.wrongCredentials => l10n.loginWrongCredentials,
        LoginOutcome.captchaPending => l10n.loginCaptchaPending,
        LoginOutcome.captchaRequired => l10n.loginCaptchaRequired,
        LoginOutcome.cloudflareBlocked => l10n.loginBlocked,
        _ => l10n.loginFailed,
      };
}

/// 右栏：首页推荐里随机挑的一张封面，底部压暗后放字标。
///
/// 底下始终垫着品牌面板：没有数据、图还在路上、加载失败，右栏都不会空着。
class _ArtworkPane extends ConsumerWidget {
  const _ArtworkPane({required this.seed});

  final int seed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final covers = _coverCandidates(ref.watch(homeSectionsProvider).valueOrNull);
    final cover = covers.isEmpty ? null : covers[seed % covers.length];
    final fade = motionDuration(context, AppMotion.standard);
    return Stack(
      fit: StackFit.expand,
      children: [
        const BrandPanel(showWordmark: false),
        if (cover != null)
          Positioned.fill(
            // 右栏是 11:9 两栏里的那 9 份，宽度跟着对话框走（上限 880），
            // 所以必须取实际约束，写死常量的话窗口拉宽后封面会糊。
            child: LayoutBuilder(
              builder: (context, constraints) => AppCachedNetworkImage(
                imageUrl: cover,
                fit: BoxFit.cover,
                faceFocus: true,
                // 铺满右栏、没有额外放大，overscan 取 1。
                // 不给的话退回 1280 的兜底档，超采样 3 倍以上。
                memCacheWidth: DecodeSize.forCard(
                  constraints.maxWidth,
                  MediaQuery.devicePixelRatioOf(context),
                  overscan: 1,
                ),
                fadeInDuration: fade,
                placeholder: (_, __) => const SizedBox.shrink(),
                errorWidget: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ),
        // 底部压暗：字标压在图上也要读得清。
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xE6000000), Color(0x73000000), Color(0x00000000)],
              stops: [0, .5, 1],
            ),
          ),
        ),
        // 字标居中贴底，和左栏的下内边距同一条线。
        const Positioned(left: 24, right: 24, bottom: 28, child: BrandLockup()),
      ],
    );
  }

  /// 能拿来当背景的封面：首屏推荐位和各分区里带封面的影片，去重后按原顺序。
  List<String> _coverCandidates(HomeFeed? feed) {
    if (feed == null) return const [];
    return <String>{
      for (final video in [...feed.featured, ...feed.sections.expand((section) => section.videos)])
        if (video.coverUrl.trim().isNotEmpty) video.coverUrl.trim(),
    }.toList();
  }
}

