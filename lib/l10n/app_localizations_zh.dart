// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'Han1meWinPlus';

  @override
  String get settings => '设置';

  @override
  String get language => '语言';

  @override
  String get systemDefault => '系统默认';

  @override
  String get simplifiedChinese => '简体中文';

  @override
  String get traditionalChinese => '繁體中文';

  @override
  String get english => 'English';

  @override
  String get keyframeSettings => '关键 H 帧设置';

  @override
  String get edit => '编辑';

  @override
  String get delete => '删除';

  @override
  String get cancel => '取消';

  @override
  String get save => '保存';

  @override
  String get keyframesEnabled => '启用关键 H 帧';

  @override
  String get keyframesEnabledDescription => '播放器中显示关键 H 帧入口与倒计时';

  @override
  String get keyframesDisabledDescription => '关键 H 帧功能已关闭';

  @override
  String get manage => '管理';

  @override
  String get noKeyframes => '还没有关键 H 帧';

  @override
  String get editVideoTitle => '修改影片标题';

  @override
  String get deleteVideoKeyframes => '删除该影片的关键 H 帧';

  @override
  String deleteVideoKeyframesConfirmation(Object title) {
    return '删除“$title”的全部关键 H 帧？';
  }

  @override
  String get editPosition => '修改时间点';

  @override
  String get deleteKeyframe => '删除关键 H 帧';

  @override
  String get deleteKeyframeTitle => '删除关键 H 帧';

  @override
  String get videoTitle => '影片标题';

  @override
  String get positionMilliseconds => '时间点（毫秒）';

  @override
  String get invalidKeyframe => '时间点无效或与其他关键帧间隔不足 10 秒';

  @override
  String get content => '内容';

  @override
  String get languageSettings => '语言';

  @override
  String get appearance => '外观';

  @override
  String get appearanceAndDisplay => '外观与显示';

  @override
  String get themeAndColor => '主题与色彩';

  @override
  String get interfaceLayout => '界面布局';

  @override
  String get wallpaperColors => '壁纸颜色';

  @override
  String get basicColors => '基本颜色';

  @override
  String get customAccentColor => '自定义强调色';

  @override
  String get invalidColor => '请输入六位十六进制颜色';

  @override
  String get playback => '播放';

  @override
  String get playerEngine => '播放器内核';

  @override
  String get preferredQuality => '优先清晰度';

  @override
  String get resumePlayback => '自动续播';

  @override
  String get resumePlaybackDescription => '再次播放时从上次退出的位置继续';

  @override
  String get autoPlayOnOpen => '即点即放';

  @override
  String get autoPlayOnOpenDescription => '打开视频页面后自动开始播放';

  @override
  String get site => '站点';

  @override
  String get network => '网络';

  @override
  String get networkSettings => '网络设置';

  @override
  String get useBuiltInHosts => '使用内置 Hosts';

  @override
  String get useBuiltInHostsDescription =>
      '为 Hanime1 域名使用内置的 Cloudflare 地址，并自动回退到系统 DNS';

  @override
  String get addressLatency => '地址延迟优选';

  @override
  String get addressLatencyDescription => '并发探测内置候选地址的建连耗时，按实测延迟优选；仅在不使用代理时生效';

  @override
  String get addressLatencyProxyNotice => '当前请求走代理，内置地址不参与，以下为直连探测结果，仅供参考';

  @override
  String get addressLatencyProbe => '重新测速';

  @override
  String get addressLatencyUnavailable => '不可用';

  @override
  String get addressLatencyNotProbed => '未探测';

  @override
  String addressLatencyLastProbed(Object time) {
    return '上次探测：$time';
  }

  @override
  String get addressLatencyDone => '测速完成';

  @override
  String get addressGroupSite => 'Hanime1 站点';

  @override
  String get addressGroupImageCdn => '图片 CDN';

  @override
  String get addressGroupGetchu => 'Getchu 预告源';

  @override
  String get addressGroupJav => 'AV 视频源';

  @override
  String get addressLatencyNoCandidates =>
      '这一组没有内置候选地址：该站点的边缘地址在直连下不可用，请求会走系统解析或代理，所以这里没有可测速的地址。';

  @override
  String get addressLatencyNoCandidatesTitle => '没有候选地址的站点';

  @override
  String addressProbeNoteHttp(int code) {
    return 'HTTP $code 拒绝';
  }

  @override
  String get addressProbeNoteNoBody => '未能测速';

  @override
  String get customMirrorSites => '镜像候选列表';

  @override
  String get customMirrorSitesHint => '每行一个地址。镜像站挂掉时可以直接在这里换，不用重新去别处找。';

  @override
  String get customMirrorSitesEmpty => '还没有添加任何镜像地址';

  @override
  String get customMirrorSiteActive => '当前使用';

  @override
  String get customMirrorSiteUse => '切换到这一个';

  @override
  String get customMirrorSiteRemove => '删除';

  @override
  String get dohTest => '测试端点';

  @override
  String get dohTesting => '测试中…';

  @override
  String dohTestOk(Object host, int count, int ms) {
    return '解析 $host 得到 $count 个地址，用时 $ms ms';
  }

  @override
  String dohTestFail(Object error) {
    return '解析失败：$error';
  }

  @override
  String get dohTestSample => 'example.com';

  @override
  String get siteDiagnostics => '站点诊断';

  @override
  String get siteDiagnosticsDescription =>
      '检测当前站点的 DNS、连接、证书、页面结构与登录状态，帮助定位常见问题';

  @override
  String get siteGroups => '站点分组';

  @override
  String get siteGroupsDescription => '给站点列表分组：可改名、调整顺序、把站点挪到别的分组；未设置时按类型自动归类';

  @override
  String get siteGroupAdd => '新增分组';

  @override
  String get siteGroupName => '分组名称';

  @override
  String get siteGroupNameHint => '留空则使用默认名称';

  @override
  String get siteGroupRename => '重命名分组';

  @override
  String get siteGroupMoveTo => '移动到';

  @override
  String get siteGroupEmpty => '这个分组里还没有站点';

  @override
  String siteGroupDeleteHint(Object name) {
    return '将删除「$name」，组内站点会并入第一个分组';
  }

  @override
  String siteHostsCount(int count) {
    return '$count 个站点';
  }

  @override
  String get diagnose => '开始诊断';

  @override
  String get diagnosticDns => 'DNS 解析';

  @override
  String get diagnosticConnectivity => '连接（HTTP）';

  @override
  String get diagnosticCertificate => '证书';

  @override
  String get diagnosticSite => '站点结构';

  @override
  String get diagnosticLogin => '登录';

  @override
  String get diagnosticOk => '正常';

  @override
  String get diagnosticFail => '异常';

  @override
  String get diagnosticSkipped => '跳过';

  @override
  String diagnosticDnsOk(Object host, Object addresses) {
    return '域名 $host 解析成功：$addresses';
  }

  @override
  String diagnosticDnsFail(Object host) {
    return '无法解析域名 $host';
  }

  @override
  String diagnosticHttpOk(int code) {
    return 'HTTP $code，站点可达';
  }

  @override
  String diagnosticHttpFail(int code) {
    return 'HTTP $code，访问被拒绝';
  }

  @override
  String diagnosticError(Object detail) {
    return '检测失败：$detail';
  }

  @override
  String diagnosticCertificateOk(Object issuer) {
    return '证书有效，颁发者：$issuer';
  }

  @override
  String get diagnosticCertificateNone => '未取得证书信息';

  @override
  String diagnosticSiteOk(Object url) {
    return '页面结构正常：$url';
  }

  @override
  String diagnosticSiteFail(int code) {
    return 'HTTP $code，站点异常';
  }

  @override
  String get diagnosticSiteStructure => '页面结构不符合预期，可能是镜像站已失效或站点改版';

  @override
  String diagnosticLoginSaved(Object name) {
    return '已保存账号：$name';
  }

  @override
  String get diagnosticLoginSkipped => '未登录，跳过登录检测';

  @override
  String get suggestionLabel => '建议';

  @override
  String get suggestionCloudflare =>
      '请求被服务端拒绝，可能是 Cloudflare 校验或地区限制，请切换网络环境或更换镜像站地址';

  @override
  String get suggestionCloudflareBlocked =>
      '当前网络出口已被 Cloudflare 封锁，站点不再提供验证入口。请更换网络（家宽直连通常可用；机房/代理 IP 容易被拦）或关闭代理后重试';

  @override
  String get suggestionDns => '系统 DNS 可能被污染，建议开启「使用内置 Hosts」或改用 DNS over HTTPS';

  @override
  String get suggestionTimeout => '服务器响应过慢或网络不通，请检查网络后重试';

  @override
  String get suggestionSite => '站点返回异常，请尝试更换镜像站地址';

  @override
  String addressLatencyPreferred(Object address, int ms) {
    return '当前优选：$address（$ms ms）';
  }

  @override
  String get proxy => '代理';

  @override
  String get proxyDescription => '跟随系统时使用系统代理；不使用代理时内置 Hosts 与 DoH 才会生效';

  @override
  String get proxySystem => '跟随系统';

  @override
  String get proxyDirect => '不使用代理';

  @override
  String get proxyCustom => '自定义代理';

  @override
  String get proxyCustomAddress => '代理地址';

  @override
  String get proxyCustomAddressHint => '例如 127.0.0.1:7897，可省略 http://';

  @override
  String get proxyDirectOnlyHint => '当前走了代理，内置 Hosts 不会生效';

  @override
  String get proxyAddressEmpty => '请输入代理地址';

  @override
  String get proxyAddressMissingPort => '地址需要包含端口，例如 127.0.0.1:7897';

  @override
  String get proxyAddressUnsupportedScheme =>
      '仅支持 http:// 与 https://，例如 http://127.0.0.1:7897';

  @override
  String get proxyAddressSocksUnsupported =>
      '播放器与网页组件均不支持 SOCKS 代理，请改用代理工具提供的 HTTP 混合端口（通常是 7897）';

  @override
  String proxyCurrent(String value) {
    return '当前生效：$value';
  }

  @override
  String get proxyCurrentDirect => '当前生效：直连';

  @override
  String get proxyPlayerCredentialsHint => '该地址带账号密码：浏览器请求会使用，视频播放器不支持带凭据的代理';

  @override
  String get doh => 'DNS over HTTPS';

  @override
  String get useDoh => '使用 DNS over HTTPS';

  @override
  String get dohSettings => 'DNS over HTTPS 设置';

  @override
  String get dohDisabled => '已关闭';

  @override
  String get dohPreset => '服务商';

  @override
  String get dohCustomUrl => '自定义 DoH 地址';

  @override
  String get dohBootstrapIps => 'Bootstrap IP 地址';

  @override
  String get dohBootstrapIpsDescription => '可使用逗号、空格或换行分隔';

  @override
  String get dohTimeoutSeconds => '超时秒数';

  @override
  String get dohTimeoutSecondsDescription => '范围为 1 至 60 秒';

  @override
  String get customMirrorSite => '自定义镜像站';

  @override
  String get customMirrorSiteHint =>
      '请输入与主站结构相同、直达主页的镜像站，例如 https://www.example.com/enter；主页会按输入原样请求';

  @override
  String get siteUnreachableHint => '连不上主站，当前代理设置可能不可用。';

  @override
  String get siteUnreachableAction => '打开网络设置';

  @override
  String get enableCustomMirrorSite => '启用自定义镜像站';

  @override
  String get customMirrorSiteInvalid =>
      '请输入有效且直达主页的 HTTPS 网址，例如 https://www.example.com/enter';

  @override
  String get customMirrorApiPathMode => '其他接口路径';

  @override
  String get customMirrorPathFollowHome => '跟随主页目录';

  @override
  String get customMirrorPathFollowHomeSummary =>
      '例如 https://www.example.com/enter/search';

  @override
  String get customMirrorPathRoot => '使用根域名';

  @override
  String get customMirrorPathRootSummary =>
      '例如 https://www.example.com/search；主页始终使用上方输入的网址';

  @override
  String get testConnection => '测试连接';

  @override
  String customMirrorTestSuccess(Object homeUrl, Object apiBase) {
    return '测试成功\n主页：$homeUrl\n其他接口基址：$apiBase';
  }

  @override
  String customMirrorTestJavSuccess(Object source, Object base, int count) {
    return '测试成功：识别为 $source 源\n请求地址：$base\n已解析 $count 条';
  }

  @override
  String customMirrorTestPartialSuccess(Object apiBase, int statusCode) {
    return '主页测试成功，但其他接口测试失败\n其他接口基址：$apiBase\n原因：HTTP $statusCode';
  }

  @override
  String customMirrorTestFailed(Object error) {
    return '测试失败：$error';
  }

  @override
  String customMirrorTestFailedHttp(int statusCode, Object url) {
    return '测试失败：HTTP $statusCode\n主页：$url';
  }

  @override
  String get customMirrorTestParseFailed => '已连接，但主页结构解析失败';

  @override
  String get customMirrorTestChallenge => '该站点受 Cloudflare 保护，可能无法使用';

  @override
  String get custom => '自定义';

  @override
  String get cloudflareVerification => 'Cloudflare 验证';

  @override
  String get cloudflareVerificationDescription => '访问受保护页面时完成验证';

  @override
  String get autoCheckUpdates => '自动检查更新';

  @override
  String get useUpdateMirror => '自动使用更新镜像';

  @override
  String get useUpdateMirrorDescription =>
      '优先走更新镜像下载（比直连 GitHub 快得多），镜像都失败时才回退到直连';

  @override
  String get checkUpdates => '检查更新';

  @override
  String get application => '应用';

  @override
  String get applicationSettings => '应用程序';

  @override
  String get applicationSettingsDescription => '修改应用程序相关设置';

  @override
  String get other => '其他';

  @override
  String get keyframeManagement => '关键 H 帧管理';

  @override
  String get about => '关于';

  @override
  String get aboutDescription => '版本与开源信息';

  @override
  String get explore => '探索';

  @override
  String get library => '收藏';

  @override
  String get cache => '缓存';

  @override
  String get storage => '存储';

  @override
  String get clearCache => '清除缓存';

  @override
  String get clearCacheDescription => '清除封面图片与列表信息的缓存，下载内容与观看记录不受影响';

  @override
  String cacheUsage(String size) {
    return '当前占用 $size';
  }

  @override
  String cacheCleared(String size) {
    return '已清理 $size';
  }

  @override
  String get more => '查看更多';

  @override
  String get logs => '日志';

  @override
  String get logsDescription => '记录应用的运行过程与错误，排查问题时导出给开发者';

  @override
  String logsUsage(String size, int count) {
    return '当前占用 $size，共 $count 个文件';
  }

  @override
  String get logFiles => '日志文件';

  @override
  String get exportLogs => '导出日志';

  @override
  String get copyAllLogs => '复制全部日志';

  @override
  String get copiedAllLogs => '已复制全部日志';

  @override
  String get openLogsFolder => '打开日志文件夹';

  @override
  String get clearLogs => '清空日志';

  @override
  String get clearLogsDescription => '删除全部日志文件，不影响设置与下载内容';

  @override
  String get logsExported => '日志已导出';

  @override
  String get logsCleared => '日志已清空';

  @override
  String get noLogsToExport => '还没有日志可导出';

  @override
  String get logsFolderUnavailable => '打不开日志文件夹，可在设置里查看路径';

  @override
  String get previousPage => '上一页';

  @override
  String get nextPage => '下一页';

  @override
  String get featured => '首页推荐';

  @override
  String get retry => '重试';

  @override
  String get videoSourceUnavailable => '没有可播放的视频源';

  @override
  String get videoPlaybackFailed => '视频加载失败';

  @override
  String get completeCloudflareVerification => '完成 Cloudflare 验证';

  @override
  String get searchHint => '搜索视频、作者、标签…';

  @override
  String get noSearchResults => '没有找到匹配的视频';

  @override
  String get javSourceSearchHint => 'AV 源只支持关键词搜索，请输入关键词';

  @override
  String get recommendedVideos => '推荐视频';

  @override
  String category(Object value) {
    return '分类：$value';
  }

  @override
  String sort(Object value) {
    return '排序：$value';
  }

  @override
  String releaseDate(Object value) {
    return '发布日期：$value';
  }

  @override
  String get releaseDateTitle => '发布日期';

  @override
  String duration(Object value) {
    return '时长：$value';
  }

  @override
  String get searchAuthors => '搜索作者';

  @override
  String tagsSelected(int count) {
    return '标签：已选 $count';
  }

  @override
  String get broadMatch => '广泛配对';

  @override
  String get broadMatchDescription => '匹配任一所选标签，结果更多但精度较低。';

  @override
  String get tagVideoAttributes => '影片属性';

  @override
  String get tagRelationships => '人物关系';

  @override
  String get tagCharacterSettings => '角色设定';

  @override
  String get tagAppearance => '外貌身材';

  @override
  String get tagSettings => '情境场所';

  @override
  String get tagStory => '故事剧情';

  @override
  String get tagPositions => '性交体位';

  @override
  String get dateRange => '大致范围';

  @override
  String get specificYearMonth => '具体年月';

  @override
  String get year => '年份';

  @override
  String get month => '月份';

  @override
  String get allYears => '全部年份';

  @override
  String get allMonths => '全部月份';

  @override
  String get apply => '应用';

  @override
  String get clear => '清除';

  @override
  String get all => '全部';

  @override
  String get defaultValue => '默认';

  @override
  String get comments => '评论';

  @override
  String get reload => '重新加载';

  @override
  String get noComments => '还没有人评论';

  @override
  String get previews => '新番预告';

  @override
  String get previewSource => '预告数据源';

  @override
  String get previewSourceAuto => '自动';

  @override
  String get previewSourceDefault => '默认站点';

  @override
  String get previewSourceGetchu => 'Getchu';

  @override
  String get previewSourceAutoDescription => '默认站点的预告不可用时自动改用 Getchu';

  @override
  String get previewSourceDefaultDescription => '只使用默认站点的预告表';

  @override
  String get previewSourceGetchuDescription => '只使用 Getchu 的预告表';

  @override
  String get previewSourceSwitched => '默认站点的预告暂不可用，已改用 Getchu';

  @override
  String get previewSwitchingSource => '正在改用 Getchu 预告源';

  @override
  String get previewSwitchingSourceDetail =>
      '默认站点的预告表取不到，正在换用 Getchu，这一步可能要几秒。';

  @override
  String get previewNoItems => '默认站点这个月没有返回预告条目';

  @override
  String get getchuPreviews => 'Getchu 新番预告';

  @override
  String getchuPreviewMonth(Object month) {
    return 'Getchu $month 新番表';
  }

  @override
  String get getchuPreviewUnavailable => 'Getchu 新番预告暂不可用';

  @override
  String get noGetchuPreviews => '这个月还没有 Getchu 新番预告';

  @override
  String get getchuPreviewDetail => 'Getchu 新番详情';

  @override
  String get openGetchu => '打开 Getchu';

  @override
  String get playTrailer => '播放预告片';

  @override
  String trailerNumber(int number) {
    return '预告片 $number';
  }

  @override
  String get productIntroduction => '商品介绍';

  @override
  String get story => '故事';

  @override
  String get staff => '制作人员';

  @override
  String get getchuSeries => '系列商品';

  @override
  String get getchuNotYetReleased => '尚未发售';

  @override
  String get overview => '概览';

  @override
  String get trailers => '预告片';

  @override
  String get gallery => '图集';

  @override
  String get basicInfo => '基本信息';

  @override
  String get startWatching => '开始观看';

  @override
  String totalEpisodeCount(int count) {
    return '共 $count 集';
  }

  @override
  String get searchEpisodes => '搜索剧集';

  @override
  String get noMatchingEpisodes => '没有匹配的剧集';

  @override
  String get rating => '评分';

  @override
  String get views => '播放量';

  @override
  String get commentCount => '评论数';

  @override
  String get durationLabel => '时长';

  @override
  String get categoryLabel => '分类';

  @override
  String get noInfo => '暂无信息';

  @override
  String get priceLabel => '价格';

  @override
  String get releaseDateLabel => '发售日';

  @override
  String seriesItemCount(int count) {
    return '$count 个';
  }

  @override
  String imageCount(int count) {
    return '$count 张';
  }

  @override
  String previewMonth(Object month) {
    return '$month 新番表';
  }

  @override
  String get previousMonth => '上个月';

  @override
  String get nextMonth => '下个月';

  @override
  String get previewUnavailable => '本月新番预告暂不可用';

  @override
  String get previewUnavailableDescription => '可以重新加载，或查看此前月份的新番预告。';

  @override
  String get noPreviews => '这个月还没有新番预告';

  @override
  String get noPreviewsDescription => '新番资料发布后会在这里显示，也可以先浏览此前月份。';

  @override
  String get watchVideo => '观看影片';

  @override
  String previewImages(int count) {
    return '预告图片（$count）';
  }

  @override
  String get statistics => '统计';

  @override
  String watchDuration(Object duration) {
    return '观看时长  $duration';
  }

  @override
  String get noWatchHistory => '暂无观看记录';

  @override
  String hoursMinutes(Object hours, Object minutes) {
    return '$hours时$minutes分';
  }

  @override
  String minutes(Object value) {
    return '$value分钟';
  }

  @override
  String seconds(Object value) {
    return '$value秒';
  }

  @override
  String get myLibrary => '我的收藏';

  @override
  String get watchLater => '稍后观看';

  @override
  String get favoriteVideos => '喜欢的影片';

  @override
  String get subscriptions => '我的订阅';

  @override
  String get noWatchLater => '暂无稍后观看影片';

  @override
  String get noFavoriteVideos => '暂无喜欢的影片';

  @override
  String get noSubscriptionVideos => '暂无订阅影片';

  @override
  String selectedItems(int count) {
    return '已选 $count 项';
  }

  @override
  String get select => '选择';

  @override
  String get deleteSelectedCache => '删除所选缓存';

  @override
  String deleteSelectedCacheConfirmation(int count) {
    return '删除所选的 $count 个缓存？本地文件会一并删除。';
  }

  @override
  String cacheSummary(int count, String size) {
    return '$count 个视频 · 共 $size';
  }

  @override
  String get groups => '分组';

  @override
  String get groupSettings => '分组设置';

  @override
  String get emptyCacheHint => '下载完成的视频会出现在这里';

  @override
  String get unpin => '取消固定';

  @override
  String get createGroup => '新建分组';

  @override
  String get noCache => '暂无缓存';

  @override
  String get cachedVideos => '已缓存视频';

  @override
  String get activeDownloads => '正在缓存';

  @override
  String get cacheEmptyActive => '当前没有正在缓存的任务';

  @override
  String get goToDetail => '前往详情页';

  @override
  String get startCache => '开始缓存';

  @override
  String folderContents(int count) {
    return '$count 个内容';
  }

  @override
  String get mainEpisodes => '正片';

  @override
  String folderSize(Object size) {
    return '共 $size';
  }

  @override
  String get taskSort => '任务排序';

  @override
  String get sortByDefault => '默认排序';

  @override
  String get sortByRecent => '最近更新';

  @override
  String get sortByName => '按名称';

  @override
  String get sortBySize => '按大小';

  @override
  String get moreActions => '更多操作';

  @override
  String get noGrouping => '不分组';

  @override
  String get startAll => '全部开始';

  @override
  String get pauseAll => '全部暂停';

  @override
  String get deleteAll => '全部删除';

  @override
  String get pause => '暂停';

  @override
  String get resume => '继续';

  @override
  String get paused => '已暂停';

  @override
  String get switchToGrid => '网格视图';

  @override
  String get switchToList => '列表视图';

  @override
  String get openFolder => '打开';

  @override
  String get backToCache => '全部下载';

  @override
  String get selectQuality => '当前画质';

  @override
  String get myDownloads => '我的下载';

  @override
  String downloadCountButton(int count) {
    return '下载($count)';
  }

  @override
  String get localVideoMissing => '本地视频文件不存在，请删除该缓存后重新下载';

  @override
  String get deleteCache => '删除缓存';

  @override
  String deleteCacheConfirmation(Object title) {
    return '删除“$title”的本地缓存？';
  }

  @override
  String deleteGroupTitle(Object name) {
    return '删除“$name”';
  }

  @override
  String get moveGroupCacheToDefault => '该分组中的缓存将移至默认分组。';

  @override
  String get groupName => '分组名称';

  @override
  String get confirm => '确定';

  @override
  String get confirmExitTitle => '真的要退出吗?';

  @override
  String get queued => '等待中';

  @override
  String get downloading => '下载中';

  @override
  String get completed => '已完成';

  @override
  String get failed => '失败';

  @override
  String downloadSpeed(Object speed) {
    return '$speed/s';
  }

  @override
  String downloadProgressFull(Object speed, Object downloaded, Object total) {
    return '$speed · $downloaded / $total';
  }

  @override
  String downloadProgressPartial(Object speed, Object downloaded) {
    return '$speed · $downloaded';
  }

  @override
  String commentsTitle(Object title) {
    return '$title 评论';
  }

  @override
  String date(int year, int month, int day) {
    return '$year年$month月$day日';
  }

  @override
  String get thirdPartyClient => '第三方 Hanime1 客户端';

  @override
  String get version => '版本';

  @override
  String get dataSource => '数据来源';

  @override
  String get dataSourceDescription => 'Hanime1 网站公开页面内容';

  @override
  String get githubRepository => 'GitHub 仓库';

  @override
  String get reportIssue => '反馈问题';

  @override
  String get submitGitHubIssue => '提交 GitHub Issue';

  @override
  String get openSourceLicense => '开源许可';

  @override
  String get verificationComplete => '验证完成';

  @override
  String get play => '播放';

  @override
  String get exitFullscreen => '退出全屏';

  @override
  String get fullscreenPlayback => '全屏播放';

  @override
  String get pauseBeforeAddingKeyframe => '请先暂停视频，再添加关键 H 帧';

  @override
  String get addKeyframe => '添加关键 H 帧';

  @override
  String addKeyframeConfirmation(int position) {
    return '将当前暂停位置加入关键 H 帧？\n\n当前时间：$position ms\n相邻关键帧至少间隔 10 秒。';
  }

  @override
  String get add => '添加';

  @override
  String get keyframeAdded => '已添加关键 H 帧';

  @override
  String get keyframeTooClose => '与已有关键帧间隔不足 10 秒';

  @override
  String get longPressAddKeyframe => '长按添加关键 H 帧';

  @override
  String get keyframes => '关键 H 帧';

  @override
  String get deleteCurrentVideoKeyframes => '删除当前影片的全部关键 H 帧';

  @override
  String get deleteCurrentVideoKeyframesConfirmation => '删除当前影片的全部关键 H 帧？';

  @override
  String get editKeyframe => '修改关键 H 帧';

  @override
  String keyframeCountdown(Object seconds) {
    return '关键 H 帧还有 $seconds 秒';
  }

  @override
  String get episodeList => '剧集列表';

  @override
  String get seriesVideos => '系列影片';

  @override
  String get relatedVideos => '相关推荐';

  @override
  String get studio => '厂商';

  @override
  String get subscribed => '已订阅';

  @override
  String get subscribe => '订阅';

  @override
  String get favorite => '收藏';

  @override
  String get download => '下载';

  @override
  String get share => '分享';

  @override
  String get selectDownloadQuality => '选择下载清晰度';

  @override
  String get startDownload => '开始下载';

  @override
  String get downloadQualitySection => '清晰度';

  @override
  String get downloadEpisodesSection => '集数';

  @override
  String get downloadGroupSection => '分组';

  @override
  String downloadEpisodeCount(int count) {
    return '$count 集';
  }

  @override
  String get downloadSelectAllEpisodes => '全选';

  @override
  String get downloadClearEpisodes => '清空';

  @override
  String get downloadCurrentOnly => '仅当前一集';

  @override
  String downloadPartialFailed(int count) {
    return '$count 集无法准备下载源';
  }

  @override
  String get downloadNothingSelected => '请至少选择一集';

  @override
  String get addedToDownloadQueue => '已加入下载队列';

  @override
  String get downloadHandedToMainWindow => '已交给主窗口下载，进度在「缓存」里查看';

  @override
  String get collapse => '收起';

  @override
  String get collapseSidebar => '收起侧边栏';

  @override
  String get expandSidebar => '展开侧边栏';

  @override
  String get expand => '展开';

  @override
  String get description => '简介';

  @override
  String get commentsLoadFailed => '评论加载失败';

  @override
  String keyframeCount(int count) {
    return '$count 个关键帧';
  }

  @override
  String get themeMode => '主题模式';

  @override
  String get followSystem => '跟随系统';

  @override
  String get light => '浅色';

  @override
  String get dark => '深色';

  @override
  String get themeColor => '主题色';

  @override
  String get rose => '玫红';

  @override
  String get blue => '蓝色';

  @override
  String get teal => '青绿';

  @override
  String get amber => '琥珀';

  @override
  String get forestGreen => '森林绿';

  @override
  String get orange => '橙色';

  @override
  String get indigo => '靛蓝';

  @override
  String get pink => '粉色';

  @override
  String get purple => '紫色';

  @override
  String get keyframeSettingsDescription => '管理开关及各影片的关键 H 帧';

  @override
  String get latestVersion => '当前已是最新版本';

  @override
  String newVersionAvailable(Object version) {
    return '发现新版本 $version';
  }

  @override
  String get newVersionReleased => '已发布新版本。';

  @override
  String get later => '稍后';

  @override
  String get updateNow => '现在更新';

  @override
  String get noInstallableApk => '当前版本没有可安装的 APK 文件';

  @override
  String get updateIncomplete => '更新未完成';

  @override
  String get downloadingUpdate => '正在下载更新';

  @override
  String get connecting => '正在连接...';

  @override
  String updateFailed(Object error) {
    return '更新失败：$error';
  }

  @override
  String get close => '关闭';

  @override
  String get networkErrorTitle => '网页打不开';

  @override
  String get networkUnreachableTitle => '这个站点连不上';

  @override
  String networkUnreachableDetail(String host, int attempts) {
    return '$host 的 $attempts 个候选地址都没连上';
  }

  @override
  String get networkUnreachableSuggestion =>
      '线路到该站点不通。在「网络设置」里改用代理，或换一个站点地址，通常就能恢复。';

  @override
  String get openNetworkSettings => '网络设置';

  @override
  String get loginLoadFailedHint =>
      '登录页连不上站点。若设置里的代理选了「不使用代理」，该站点通常直连打不开，请到「设置 → 网络」开启代理或切换站点地址后重试。';

  @override
  String get monetColors => '莫奈取色';

  @override
  String get monetColorsDescription => '使用系统壁纸动态配色';

  @override
  String get downloadSettings => '下载设置';

  @override
  String get downloadSettingsDescription => '速度与并发下载限制';

  @override
  String get downloadSpeedLimit => '下载速度限制';

  @override
  String get unlimited => '不限速';

  @override
  String get concurrentDownloads => '同时下载数量限制';

  @override
  String concurrentDownloadsDescription(int count) {
    return '同时下载 $count 个影片';
  }

  @override
  String get autoGroupDownloads => '自动创建系列分组';

  @override
  String get autoGroupDownloadsDescription => '把新下载的影片放进以影片命名的分组';

  @override
  String get groupNameFromSeries => '分组名使用系列名称';

  @override
  String get groupNameFromSeriesUnavailable => '未能从标题中识别系列名称';

  @override
  String get groupNameTraditional => '分组名使用繁体';

  @override
  String willUseExistingGroup(String name) {
    return '将使用已有分组「$name」';
  }

  @override
  String willCreateNewGroup(String name) {
    return '将创建新分组「$name」';
  }

  @override
  String get downloadPath => '下载路径';

  @override
  String get defaultDownloadPath =>
      '/storage/emulated/0/Android/data/com.liar.han1meplus/files/Download/';

  @override
  String get exportDownloads => '导出下载项';

  @override
  String get exportDownloadsDescription => '将私有下载目录中的所有已下载项目导出到自定义目录';

  @override
  String get exportCompleted => '下载项已导出';

  @override
  String get amoledMode => 'AMOLED 模式';

  @override
  String get amoledModeDescription => '深色主题使用纯黑背景';

  @override
  String get textSize => '文字大小';

  @override
  String get textSizePreview => '人生意义是什么？';

  @override
  String get preview => '预览';

  @override
  String get watchHistory => '观看历史';

  @override
  String get playlists => '播放清单';

  @override
  String get noPlaylists => '暂无播放清单';

  @override
  String get deletePlaylist => '删除播放清单';

  @override
  String deletePlaylistConfirmation(Object title) {
    return '确定删除“$title”吗？';
  }

  @override
  String videoCount(int count) {
    return '$count 部影片';
  }

  @override
  String loadFailed(Object error) {
    return '加载失败：$error';
  }

  @override
  String get playlistEmpty => '播放清单为空';

  @override
  String get writeComment => '发表评论';

  @override
  String get commentHint => '输入评论内容';

  @override
  String get latest => '最新';

  @override
  String get popular => '热门';

  @override
  String get oldest => '最早';

  @override
  String playlistCreatedBy(Object name) {
    return '由 $name 建立';
  }

  @override
  String playlistStats(int count, int views) {
    return '播放清单 • $count 部影片 • 观看次数：$views 次';
  }

  @override
  String get playAll => '全部播放';

  @override
  String get earliest => '最早';

  @override
  String get mostReplies => '回复最多';

  @override
  String get mostLikes => '最多点赞';

  @override
  String get mostDislikes => '最多点踩';

  @override
  String get viewReplies => '查看回复';

  @override
  String viewRepliesCount(int count) {
    return '查看回复 ($count)';
  }

  @override
  String get reply => '回复';

  @override
  String get replyComment => '回复评论';

  @override
  String get send => '发送';

  @override
  String get addToPlaylist => '加入清单';

  @override
  String get newPlaylist => '新建播放清单';

  @override
  String get name => '名称';

  @override
  String get create => '创建';

  @override
  String get account => '账户';

  @override
  String get logout => '退出登录';

  @override
  String get logoutConfirmation => '确定要退出当前账号吗？';

  @override
  String get accountProfile => '账户资料';

  @override
  String get signedIn => '已登录';

  @override
  String get signedOut => '未登录';

  @override
  String accountSummary(
    Object id,
    int subscriberCount,
    int videoCount,
    Object joined,
  ) {
    return '@$id\n$subscriberCount 位订阅者 · $videoCount 部影片\n$joined';
  }

  @override
  String subscriberVideoCount(int subscriberCount, int videoCount) {
    return '$subscriberCount 位订阅者 · $videoCount 部影片';
  }

  @override
  String joinedDate(Object date) {
    return '加入于 $date';
  }

  @override
  String get mine => '我的';

  @override
  String get watchStats => '观看统计';

  @override
  String get last30Days => '近 30 天';

  @override
  String get unitVideos => '部';

  @override
  String get topRating => '最高好评率';

  @override
  String get noRatingYet => '暂无评分';

  @override
  String get recentWatch => '最近观看';

  @override
  String totalRecordCount(int count) {
    return '共 $count 条';
  }

  @override
  String get viewAll => '全部';

  @override
  String get followUpdates => '关注更新';

  @override
  String get watched => '已看';

  @override
  String get followed => '关注';

  @override
  String get noFollowedArtists => '还没有关注任何作者';

  @override
  String get downloadManage => '下载管理';

  @override
  String get justNow => '刚刚';

  @override
  String minutesAgo(int count) {
    return '$count 分钟前';
  }

  @override
  String hoursAgo(int count) {
    return '$count 小时前';
  }

  @override
  String daysAgo(int count) {
    return '$count 天前';
  }

  @override
  String get tapToLogin => '点击前往登录';

  @override
  String get editProfile => '编辑个人资料';

  @override
  String get changePassword => '更改密码';

  @override
  String get username => '用户名';

  @override
  String get email => '邮箱';

  @override
  String get saveProfile => '保存资料';

  @override
  String get oldPassword => '旧密码';

  @override
  String get newPassword => '新密码';

  @override
  String get confirmNewPassword => '确认新密码';

  @override
  String get login => '登录';

  @override
  String get loginSubtitle => '用站点账号登录后即可同步收藏与观看记录';

  @override
  String get loginPrivacyHint => '登录信息仅保存在本机';

  @override
  String get loginWebHint => '下方打开的是站点的登录页，登录成功后会自动返回。';

  @override
  String get loginHeroTagline => '发现 · 追番 · 管理';

  @override
  String get loginSaveNow => '我已登录，保存并返回';

  @override
  String get loginNotDetected => '还没检测到登录。请先在站点页面里完成登录，再点这里。';

  @override
  String get loginOpening => '正在打开站点登录页…';

  @override
  String get loginEmailLabel => '邮箱';

  @override
  String get loginEmailHint => 'name@example.com';

  @override
  String get loginPasswordLabel => '密码';

  @override
  String get loginShowPassword => '显示密码';

  @override
  String get loginHidePassword => '隐藏密码';

  @override
  String get loginWrongCredentials => '邮箱或密码不对，请检查后重试。';

  @override
  String get loginCaptchaRequired => '站点要求先完成人机验证。请用站点登录页登录。';

  @override
  String get loginBlocked => '被站点的防护拦住了。请用站点登录页登录，或稍后再试。';

  @override
  String get loginFailed => '登录没有成功，请稍后再试。';

  @override
  String get loginUseSitePage => '用站点登录页';

  @override
  String get loginEmptyEmail => '请输入邮箱';

  @override
  String get loginEmptyPassword => '请输入密码';

  @override
  String get loginCaptchaLabel => '人机验证';

  @override
  String get loginCaptchaLoading => '正在加载人机验证…';

  @override
  String get loginCaptchaFailed => '人机验证加载失败。可以重试，或改用站点登录页。';

  @override
  String get loginCaptchaPending => '请先勾选下方的人机验证。';

  @override
  String get loginCaptchaNotNeeded => '已检测到站点登录状态，无需人机验证。';

  @override
  String get finishLogin => '完成登录';

  @override
  String get playbackSettings => '播放设置';

  @override
  String get playbackSettingsDescription => '倍数、长按倍数与控制器显示时间';

  @override
  String get defaultPlaybackSpeed => '默认播放倍数';

  @override
  String get longPressPlaybackSpeed => '默认长按倍数';

  @override
  String get playerControlsTimeout => '播放控制器消失时间';

  @override
  String get playerControlsTimeoutDescription => '不操作时自动隐藏播放控制器';

  @override
  String get privacySettings => '隐私设置';

  @override
  String get appLock => '使用应用锁定屏幕';

  @override
  String get appLockDescription => '开启后，进入应用时需验证屏幕锁，防止别人打开';

  @override
  String get emergencyExit => '紧急状况';

  @override
  String get emergencyExitDescription => '开启后，应用内连续按三次音量上键会停止播放并返回桌面';

  @override
  String get hideFromRecents => '从最近任务中隐藏';

  @override
  String get hideFromRecentsDescription => '应用在后台时，从最近任务中隐藏应用';

  @override
  String get commentSettings => '评论设置';

  @override
  String get enableComments => '启用评论区';

  @override
  String get commentsDisabled => '评论区已关闭';

  @override
  String get commentKeywordFilter => '关键词屏蔽';

  @override
  String get commentKeywordFilterDescription => '包含关键词的评论不会显示';

  @override
  String get keyword => '关键词';

  @override
  String get deepLinkSettings => '应用深层链接设置';

  @override
  String get deepLinkSettingsDescription => '打开相关网页后能快速跳转至本 App';

  @override
  String get openAppLinkSettings => '管理网页链接';

  @override
  String get openAppLinkSettingsDescription => '在系统设置中允许 Han1meWinPlus 打开支持的链接';

  @override
  String get playbackSpeed => '播放倍数';

  @override
  String get lockControls => '锁定播放面板';

  @override
  String get unlockControls => '解除播放面板锁定';

  @override
  String get brightness => '亮度';

  @override
  String get volume => '音量';

  @override
  String get comicMode => '观看漫画';

  @override
  String get compactSearchCards => '搜索部分分类使用新的影片卡片';

  @override
  String get compactSearchCardsDescription =>
      '开启后里番和泡面番分类使用紧凑的纵向影片卡片，封面在上标题在下，节省空间';

  @override
  String get expandHomeVideoCards => '展开首页影片卡片';

  @override
  String get expandHomeVideoCardsDescription =>
      '关闭时首页每个分类横向显示一行影片；开启后使用影片卡片每行数量设置';

  @override
  String get comicModeDescription => '开启后首页、收藏和缓存仅显示漫画内容';

  @override
  String get comicBrowse => '漫画筛选';

  @override
  String get trendingComics => '发烧漫画';

  @override
  String get latestComics => '最新上传';

  @override
  String get comicSearchUnavailable => '漫画不支持关键词搜索';

  @override
  String get comicDetails => '漫画详情';

  @override
  String get read => '阅读';

  @override
  String pageCount(int count) {
    return '$count 页';
  }

  @override
  String get tags => '标签';

  @override
  String get chapter => '目录';

  @override
  String get chapterOne => '第 1 章';

  @override
  String get addToLibrary => '添加到收藏';

  @override
  String get cacheComicConfirmation => '确定缓存整本漫画吗？';

  @override
  String get info => '信息';

  @override
  String get noComics => '暂无漫画';

  @override
  String get pageNumber => '页码';

  @override
  String get readingMode => '阅读模式';

  @override
  String get general => '常规';

  @override
  String get leftToRight => '单页式（从左到右）';

  @override
  String get rightToLeft => '单页式（从右到左）';

  @override
  String get topToBottom => '单页式（从上到下）';

  @override
  String get scroll => '条漫';

  @override
  String get scrollGap => '条漫（页间有空隙）';

  @override
  String get black => '黑色';

  @override
  String get gray => '灰色';

  @override
  String get white => '白色';

  @override
  String get cacheCategory => '缓存分类';

  @override
  String get newCategory => '新分类';

  @override
  String get navigationDrawer => '使用导航抽屉';

  @override
  String get colorScheme => '配色方案';

  @override
  String get colorRose => '玫瑰红';

  @override
  String get colorBlue => '蓝色';

  @override
  String get colorTeal => '青色';

  @override
  String get colorAmber => '琥珀色';

  @override
  String get colorGreen => '绿色';

  @override
  String get colorOrange => '橙色';

  @override
  String get colorIndigo => '靛蓝色';

  @override
  String get colorPink => '粉红色';

  @override
  String get colorPurple => '紫色';

  @override
  String get colorWhite => '白色';

  @override
  String get colorCustom => '自定义';

  @override
  String get colorCompassTitle => '主题色彩色罗盘';

  @override
  String get colorCompassGuide => '拖动罗盘选取色相与饱和度，再调整明暗。也可以直接输入色值。';

  @override
  String get colorHex => 'HEX 色值';

  @override
  String get colorHexInvalid => '请输入 6 位十六进制色值';

  @override
  String get colorPreview => '预览颜色';

  @override
  String get colorApply => '应用颜色';

  @override
  String get dynamicColor => '动态配色';

  @override
  String get display => '显示';

  @override
  String get window => '窗口';

  @override
  String get useSystemFont => '使用系统字体';

  @override
  String get useSystemFontDescription => '关闭后使用 HarmonyOS Sans 字体';

  @override
  String get useSystemTitleBar => '使用系统标题栏';

  @override
  String get useSystemTitleBarDescription => '关闭后改用应用内标题栏';

  @override
  String get minimizeToTray => '关闭时最小化到系统托盘';

  @override
  String get minimizeToTrayDescription => '关闭按钮不再退出应用，改为收进托盘常驻；托盘菜单可显示窗口或退出';

  @override
  String get openVideoInWindow => '在独立窗口播放视频';

  @override
  String get openVideoInWindowDescription => '点击封面时弹出独立播放窗口，关闭后在主窗口内跳转播放页';

  @override
  String get localMedia => '本地媒体库';

  @override
  String get localMediaDirectory => '本地媒体目录';

  @override
  String get localMediaPickDirectory => '选择目录';

  @override
  String get localMediaRescan => '重新扫描';

  @override
  String get localMediaHint => '选择一个目录，扫描其中的视频文件';

  @override
  String get localMediaEmpty => '还没有扫描到视频，先选个目录试试';

  @override
  String get gpuApi => '渲染后端（gpu-api）';

  @override
  String get gpuApiDescription =>
      '默认由播放器自选；Vulkan / D3D11 才支持计算着色器，改动在下一次播放时生效';

  @override
  String get gpuApiAuto => '自动';

  @override
  String get gpuApiVulkan => 'Vulkan';

  @override
  String get gpuApiD3d11 => 'D3D11';

  @override
  String get floatWindow => '弹出悬浮窗';

  @override
  String get notifications => '桌面通知';

  @override
  String get notificationsDescription => '下载完成、发现新版本时弹出系统通知';

  @override
  String get downloadComplete => '下载完成';

  @override
  String get updateAvailable => '发现新版本';

  @override
  String get windowBackdrop => '窗口背景材质';

  @override
  String get windowBackdropOff => '关闭（纯色）';

  @override
  String get windowBackdropMica => 'Mica（Windows 11）';

  @override
  String get windowBackdropAcrylic => 'Acrylic（Windows 10）';

  @override
  String get globalHotkeys => '全局热键';

  @override
  String get globalHotkeysDescription => '应用未激活时也生效，键位可在「快捷键」中修改';

  @override
  String get settingsHotkeys => '快捷键';

  @override
  String get hotkeyInAppSection => '应用内快捷键';

  @override
  String get hotkeyGlobalSection => '全局快捷键';

  @override
  String get hotkeyActionPlayPause => '播放 / 暂停';

  @override
  String get hotkeyActionSeekBackward => '快退 10 秒';

  @override
  String get hotkeyActionSeekForward => '快进 10 秒';

  @override
  String get hotkeyActionVolumeUp => '音量增大';

  @override
  String get hotkeyActionVolumeDown => '音量减小';

  @override
  String get hotkeyActionMute => '静音';

  @override
  String get hotkeyActionFullscreen => '全屏切换';

  @override
  String get hotkeyActionExitFullscreen => '退出全屏';

  @override
  String get hotkeyExitFullscreenFixed => '固定为 Esc，不可更改';

  @override
  String get hotkeyActionPreviousEpisode => '上一集';

  @override
  String get hotkeyActionNextEpisode => '下一集';

  @override
  String get historyPreviousVideo => '上一个看过的视频';

  @override
  String get historyNextVideo => '下一个看过的视频';

  @override
  String get hotkeyActionToggleWindow => '显示 / 隐藏窗口';

  @override
  String get hotkeyPressKeys => '按下新组合键（Esc 取消）';

  @override
  String hotkeyConflict(Object action) {
    return '与「$action」冲突';
  }

  @override
  String get hotkeyNeedModifier => '全局热键需要 Ctrl / Alt / Shift 等修饰键';

  @override
  String get hotkeyResetDefaults => '恢复默认键位';

  @override
  String get hotkeyRegisterFailed => '部分全局热键注册失败（可能被其他软件占用）';

  @override
  String get trayShowWindow => '显示窗口';

  @override
  String get trayExit => '退出';

  @override
  String get minimizeWindow => '最小化';

  @override
  String get maximizeWindow => '最大化';

  @override
  String get restoreWindow => '向下还原';

  @override
  String get pinWindow => '窗口置顶';

  @override
  String get unpinWindow => '取消置顶';

  @override
  String get backToMainWindow => '回到主界面';

  @override
  String get home => '主页';

  @override
  String get quality => '清晰度';

  @override
  String get anime4k => 'Anime4K';

  @override
  String get uploader => '上传者';

  @override
  String get seekSensitivity => '进度滑动灵敏度';

  @override
  String get seekSensitivityDescription => '调低可减少左右滑动时的跳转幅度';

  @override
  String seekSensitivityValue(int value) {
    return '$value%';
  }

  @override
  String get playerSettings => '解码与渲染';

  @override
  String get playerSettingsDescription => '解码器、渲染器及高级 libmpv 选项';

  @override
  String get hardwareDecode => '硬件解码';

  @override
  String get hardwareDecodeDescription => '使用硬件加速解码视频';

  @override
  String get hardwareDecoder => '硬件解码器';

  @override
  String get hardwareDecoderDescription => '仅在硬件解码启用时生效';

  @override
  String get hardwareDecoderHint => '选择不受支持的解码器将回退到软件解码';

  @override
  String get projectSection => '项目';

  @override
  String get openSourceSection => '开源';

  @override
  String get sourceCode => '源代码';

  @override
  String get upstreamProject => '来源项目';

  @override
  String get contributing => '贡献指南';

  @override
  String get acknowledgements => '致谢';

  @override
  String get acknowledgementsBody =>
      '本应用的基础代码来自 Han1mePlus，感谢原作者与所有贡献者。\n\n界面与播放能力来自 Flutter、media_kit（libmpv）、Riverpod、go_router 等开源项目。\n\n界面字体为 HarmonyOS Sans，由华为终端有限公司提供，依《HarmonyOS Sans 字体许可协议》免费使用。';

  @override
  String get agplLicense => 'AGPL-3.0 许可证';

  @override
  String get thirdPartyLicenses => '第三方许可证';

  @override
  String get changelog => '更新日志';

  @override
  String get changelogUnavailable => '暂时无法获取更新日志';

  @override
  String get openOnGitHub => '在 GitHub 打开';

  @override
  String get aboutTitle => '关于';

  @override
  String get updateCheckFailed => '检查更新失败，请稍后重试';

  @override
  String get javSources => 'AV 视频源';

  @override
  String get javSourceVerification => '需要先在应用内完成 Cloudflare 验证';

  @override
  String get javNew => '新作上市';

  @override
  String get javUncensored => '无码流出';

  @override
  String get javSubtitles => '中文字幕';

  @override
  String get javHot => '热门';

  @override
  String get javTopRated => '高评分';

  @override
  String get javByCategory => '分类精选';

  @override
  String get javAmateur => '素人';

  @override
  String get updateSection => '更新';

  @override
  String get decoder => '解码器';

  @override
  String get decoderSettings => '解码器设置';

  @override
  String get videoRenderer => '视频渲染器';

  @override
  String get viewSettings => '视图设置';

  @override
  String get customParameters => '自定义参数';

  @override
  String get customParametersDescription => '在默认参数之上叠加的 libmpv 参数';

  @override
  String get customParametersHint => '每行一个 key=value，例如 cache=yes';

  @override
  String get superResolution => '超分辨率';

  @override
  String get superResolutionDescription => '通过 libmpv 着色器或缩放器提升画质';

  @override
  String get availableOnlyForLibmpv => '仅在解码器为 libmpv 时可用';

  @override
  String get none => '无';

  @override
  String get libMpv => 'libmpv';

  @override
  String get exoPlayer => 'ExoPlayer';

  @override
  String get avPlayer => 'AVPlayer';

  @override
  String get rendererAuto => 'auto';

  @override
  String get rendererGpu => 'gpu';

  @override
  String get rendererGpuNext => 'gpu-next';

  @override
  String get rendererMediacodecEmbed => 'mediacodec_embed';

  @override
  String get viewPlatformView => 'PlatformView';

  @override
  String get viewSurfaceView => 'SurfaceView';

  @override
  String get superResolutionOff => '关闭';

  @override
  String get superResolutionOffDescription => '不处理画面，使用播放器默认缩放';

  @override
  String get superResolutionEfficiency => 'Anime4K 效率档';

  @override
  String get superResolutionEfficiencyDescription =>
      'Anime4K 轻量档：线条增强 + 放大，开销较低';

  @override
  String get superResolutionQuality => 'Anime4K 质量档';

  @override
  String get superResolutionQualityDescription =>
      'Anime4K 质量档：线条增强 + 放大，最吃 GPU';

  @override
  String get superResolutionNatural => '自然放大（EWA Lanczos）';

  @override
  String get superResolutionNaturalDescription =>
      '不使用着色器，只把放大滤镜换成 EWA Lanczos 锐化版';

  @override
  String get switchingQuality => '正在切换画质…';

  @override
  String get accountManage => '账号管理';

  @override
  String get accountManageSubtitleEmpty => '添加或切换此站点的账号';

  @override
  String accountManageSubtitleCount(int count) {
    return '此站点已保存 $count 个账号';
  }

  @override
  String get removeAccount => '移除账号';

  @override
  String get addAccount => '添加账号';

  @override
  String get defaultCategory => '默认';

  @override
  String get appLocked => '应用已锁定';

  @override
  String get unlocking => '解锁中…';

  @override
  String get unlock => '解锁';

  @override
  String get recommendationFilters => '推荐流设置';

  @override
  String get filters => '过滤器';

  @override
  String get videoTitleKeywordFilter => '影片标题关键词过滤';

  @override
  String get videoTitleKeywordFilterDescription => '隐藏标题包含关键词的影片';

  @override
  String get minimumVideoDuration => '视频时长过滤';

  @override
  String get minimumVideoViews => '播放量过滤';

  @override
  String get noFilter => '不过滤';

  @override
  String get value => '数值';

  @override
  String get authorFilter => '作者过滤';

  @override
  String get authorFilterDescription => '隐藏指定作者名称或 ID 的影片';

  @override
  String get author => '作者';

  @override
  String get videoTagFilter => '视频标签过滤';

  @override
  String get videoTagFilterDescription => '隐藏包含指定标签的视频';

  @override
  String get tag => '标签';

  @override
  String get exemptSubscribedAuthors => '已关注 UP 豁免推荐过滤';

  @override
  String get exemptSubscribedAuthorsDescription => '已订阅作者发布的内容不会被过滤';

  @override
  String get applyFiltersToRelated => '过滤器也应用于相关视频';

  @override
  String get applyFiltersToRelatedDescription => '过滤影片详情页中的相关视频';

  @override
  String get applyFiltersToSearch => '过滤器也应用于搜索';

  @override
  String get applyFiltersToSearchDescription => '过滤搜索结果中的影片';

  @override
  String get commentUserFilter => '评论用户过滤';

  @override
  String get commentUserFilterDescription => '隐藏指定用户名或 ID 的评论';

  @override
  String get incognitoPlayback => '隐身模式';

  @override
  String get incognitoPlaybackDescription => '不保留观看记录';

  @override
  String get autoPlayNext => '自动续播';

  @override
  String get autoPlayNextDescription => '当前视频播放完成后自动播放下一集';

  @override
  String get loopPlayback => '单片循环播放';

  @override
  String get loopPlaybackDescription => '当前视频播放完成后自动重新播放';

  @override
  String get autoPictureInPicture => '自动切入画中画';

  @override
  String get autoPictureInPictureDescription => '播放时退出应用自动进入画中画';

  @override
  String get webDavSettings => 'WebDAV 设置';

  @override
  String get webDav => 'WebDAV';

  @override
  String get webDavSync => 'WebDAV 同步';

  @override
  String get watchHistorySync => '观看记录同步';

  @override
  String get favoriteSync => '收藏同步';

  @override
  String get webDavConfiguration => 'WebDAV 配置';

  @override
  String get syncWatchHistoryNow => '立即同步观看记录';

  @override
  String get webDavDisabled => '请先开启 WebDAV 同步';

  @override
  String get syncQueued => '已加入观看记录同步队列';

  @override
  String get webDavUrl => 'WebDAV 地址';

  @override
  String get password => '密码';

  @override
  String get report => '举报';

  @override
  String get filter => '过滤';

  @override
  String get reportSubmitted => '举报已提交';

  @override
  String get castToDevice => '投屏';

  @override
  String get pictureInPicture => '画中画';

  @override
  String get videoAspectRatio => '视频比例';

  @override
  String get aspectAuto => '自动';

  @override
  String get aspectCrop => '裁切填充';

  @override
  String get aspectStretch => '拉伸填充';

  @override
  String get aspectFourThree => '4:3';

  @override
  String get searchHistory => '搜索历史';

  @override
  String get searchHistoryEmpty => '暂无搜索历史';

  @override
  String get searchHistoryAll => '全部';

  @override
  String searchHistoryTags(int count) {
    return '$count 个标签';
  }

  @override
  String get externalPlayback => '外部播放';

  @override
  String get addTags => '添加标签';

  @override
  String get removeTags => '移除标签';

  @override
  String get cachedDownloads => '已缓存';

  @override
  String get selectAll => '全选';

  @override
  String get pin => '固定';

  @override
  String get switchGroup => '切换分组';

  @override
  String get pinned => '已固定';

  @override
  String get sortOrder => '排序方式';

  @override
  String get recentlyUpdated => '最近更新';

  @override
  String get deleteGroup => '删除分组';

  @override
  String get deleteGroupDescription => '永久删除当前分组，影片缓存不会被删除';

  @override
  String get deleteGroupConfirmation => '确定要删除这个分组吗？删除后无法恢复。';

  @override
  String get backupSettings => '备份设置';

  @override
  String get backupSettingsDescription => '导入或导出应用数据备份';

  @override
  String get exportDataBackup => '导出数据备份';

  @override
  String get exportDataBackupDescription =>
      '导出设置、观看历史、下载分组与影片信息、H关键帧与打卡记录，方便换机还原。';

  @override
  String get importDataBackup => '导入数据备份';

  @override
  String get importDataBackupDescription =>
      '从备份文件还原设置、观看历史、下载分组与影片信息、H关键帧与打卡记录。';

  @override
  String get backupExported => '数据备份已导出';

  @override
  String get backupImported => '数据备份已导入';

  @override
  String get androidPrivateDownloadPath =>
      'Android 下载使用应用私有目录，可通过导出下载项保存到 SAF 目录';

  @override
  String get privateDownloadPath => '移动平台下载使用应用私有目录，可通过导出下载项保存到自定义目录';

  @override
  String get chooseFolder => '选择文件夹';

  @override
  String get manualCookieLogin => '手动录入 Cookies';

  @override
  String get cookies => 'Cookies';

  @override
  String get invalidCookies => '请输入有效的 Cookies';

  @override
  String get myListSection => '我的清单';

  @override
  String get videoSection => '影片';

  @override
  String get checkIn => '签到';

  @override
  String get checkInToday => '今日打卡';

  @override
  String get checkInNotYet => '今天还没打卡';

  @override
  String checkInTimes(int count) {
    return '已打卡 $count 次';
  }

  @override
  String get checkInNow => '打卡';

  @override
  String get checkInType => '类型';

  @override
  String get checkInTypeMasturbation => '自慰';

  @override
  String get checkInTypeWetDream => '湿梦';

  @override
  String get checkInTypeSex => '做爱';

  @override
  String get checkInTypeOral => '口交';

  @override
  String get checkInMonthDays => '本月打卡天数';

  @override
  String get checkInMonthTotal => '本月总次数';

  @override
  String get checkInBestStreak => '最佳连续';

  @override
  String get railPreviews => '新番';

  @override
  String get railWatchLater => '稍后';

  @override
  String get railFavorites => '喜欢';

  @override
  String get railPlaylists => '清单';

  @override
  String get railSubscriptions => '订阅';

  @override
  String get railHistory => '历史';

  @override
  String get homeQuickCategories => '首页快捷分类';

  @override
  String get homeQuickCategoriesDescription => '顶栏显示的六个常用分类，可自定义内容与顺序';

  @override
  String get homeQuickCategoriesSelected => '已选分类（拖动排序）';

  @override
  String homeQuickCategoriesHint(int max) {
    return '最多 $max 个，点右侧 ✕ 移除';
  }

  @override
  String get homeQuickCategoriesAvailable => '可选分类';

  @override
  String homeQuickCategoriesFull(int max) {
    return '已达上限（$max 个）';
  }

  @override
  String get homeQuickCategoriesNeedsNetwork => '需要先加载出首页分类（当前只能看到已保存的分类）';

  @override
  String get clearSearchHistory => '清空';

  @override
  String get searchPopularTags => '热门标签';

  @override
  String get searchSortGeneral => '综合排序';

  @override
  String get searchMoreFilters => '更多筛选';

  @override
  String get refresh => '刷新';

  @override
  String get backToTop => '顶部';

  @override
  String get dlnaReceiver => '投屏接收端';

  @override
  String get dlnaReceiverDescription => '开启后本机会在局域网里广播为 DLNA 渲染设备，手机可直接投屏到这里播放';

  @override
  String get dlnaReceiverRunning => '已在局域网广播，手机搜索到本设备即可投屏';

  @override
  String get castWaiting => '等待手机投屏…';

  @override
  String get castLoading => '正在载入投屏内容…';

  @override
  String get castDisconnect => '断开投屏';

  @override
  String castLoadFailed(Object error) {
    return '投屏内容载入失败：$error';
  }

  @override
  String get developerMode => '开发者模式';

  @override
  String get developerModeDescription =>
      '开启后视频封面以纯色代替，点视频只加载播放窗口而不播放，用于界面与窗口调试';
}

/// The translations for Chinese, as used in Taiwan (`zh_TW`).
class AppLocalizationsZhTw extends AppLocalizationsZh {
  AppLocalizationsZhTw() : super('zh_TW');

  @override
  String get appTitle => 'Han1meWinPlus';

  @override
  String get settings => '設定';

  @override
  String get language => '語言';

  @override
  String get systemDefault => '系統預設';

  @override
  String get simplifiedChinese => '简体中文';

  @override
  String get traditionalChinese => '繁體中文';

  @override
  String get english => 'English';

  @override
  String get keyframeSettings => '關鍵 H 幀設定';

  @override
  String get edit => '編輯';

  @override
  String get delete => '刪除';

  @override
  String get cancel => '取消';

  @override
  String get save => '儲存';

  @override
  String get keyframesEnabled => '啟用關鍵 H 幀';

  @override
  String get keyframesEnabledDescription => '播放器中顯示關鍵 H 幀入口與倒數計時';

  @override
  String get keyframesDisabledDescription => '關鍵 H 幀功能已關閉';

  @override
  String get manage => '管理';

  @override
  String get noKeyframes => '還沒有關鍵 H 幀';

  @override
  String get editVideoTitle => '修改影片標題';

  @override
  String get deleteVideoKeyframes => '刪除該影片的關鍵 H 幀';

  @override
  String deleteVideoKeyframesConfirmation(Object title) {
    return '刪除「$title」的全部關鍵 H 幀？';
  }

  @override
  String get editPosition => '修改時間點';

  @override
  String get deleteKeyframe => '刪除關鍵 H 幀';

  @override
  String get deleteKeyframeTitle => '刪除關鍵 H 幀';

  @override
  String get videoTitle => '影片標題';

  @override
  String get positionMilliseconds => '時間點（毫秒）';

  @override
  String get invalidKeyframe => '時間點無效或與其他關鍵幀間隔不足 10 秒';

  @override
  String get content => '內容';

  @override
  String get languageSettings => '語言';

  @override
  String get appearance => '外觀';

  @override
  String get appearanceAndDisplay => '外觀與顯示';

  @override
  String get themeAndColor => '主題與色彩';

  @override
  String get interfaceLayout => '介面配置';

  @override
  String get wallpaperColors => '桌布顏色';

  @override
  String get basicColors => '基本顏色';

  @override
  String get customAccentColor => '自訂強調色';

  @override
  String get invalidColor => '請輸入六位十六進位顏色';

  @override
  String get playback => '播放';

  @override
  String get playerEngine => '播放器核心';

  @override
  String get preferredQuality => '優先畫質';

  @override
  String get resumePlayback => '自動續播';

  @override
  String get resumePlaybackDescription => '再次播放時從上次退出的位置繼續';

  @override
  String get autoPlayOnOpen => '即點即播';

  @override
  String get autoPlayOnOpenDescription => '開啟影片頁面後自動開始播放';

  @override
  String get site => '網站';

  @override
  String get network => '網路';

  @override
  String get networkSettings => '網路設定';

  @override
  String get useBuiltInHosts => '使用內建 Hosts';

  @override
  String get useBuiltInHostsDescription =>
      '為 Hanime1 網域使用內建的 Cloudflare 位址，並自動回退到系統 DNS';

  @override
  String get addressLatency => '位址延遲優選';

  @override
  String get addressLatencyDescription => '並發探測內建候選位址的建連耗時，按實測延遲優選；僅在不使用代理時生效';

  @override
  String get addressLatencyProxyNotice => '目前請求走代理，內建位址不參與，以下為直連探測結果，僅供參考';

  @override
  String get addressLatencyProbe => '重新測速';

  @override
  String get addressLatencyUnavailable => '不可用';

  @override
  String get addressLatencyNotProbed => '未探測';

  @override
  String addressLatencyLastProbed(Object time) {
    return '上次探測：$time';
  }

  @override
  String get addressLatencyDone => '測速完成';

  @override
  String get addressGroupSite => 'Hanime1 站點';

  @override
  String get addressGroupImageCdn => '圖片 CDN';

  @override
  String get addressGroupGetchu => 'Getchu 預告源';

  @override
  String get addressGroupJav => 'AV 影片來源';

  @override
  String get addressLatencyNoCandidates =>
      '這一組沒有內建候選位址：該站點的邊緣位址在直連下不可用，請求會走系統解析或代理，所以這裡沒有可測速的位址。';

  @override
  String get addressLatencyNoCandidatesTitle => '沒有候選位址的站點';

  @override
  String addressProbeNoteHttp(int code) {
    return 'HTTP $code 拒絕';
  }

  @override
  String get addressProbeNoteNoBody => '未能測速';

  @override
  String get customMirrorSites => '鏡像候選清單';

  @override
  String get customMirrorSitesHint => '每行一個位址。鏡像站掛掉時可以直接在這裡換，不用重新去別處找。';

  @override
  String get customMirrorSitesEmpty => '還沒有新增任何鏡像位址';

  @override
  String get customMirrorSiteActive => '目前使用';

  @override
  String get customMirrorSiteUse => '切換到這一個';

  @override
  String get customMirrorSiteRemove => '刪除';

  @override
  String get dohTest => '測試端點';

  @override
  String get dohTesting => '測試中…';

  @override
  String dohTestOk(Object host, int count, int ms) {
    return '解析 $host 得到 $count 個位址，用時 $ms ms';
  }

  @override
  String dohTestFail(Object error) {
    return '解析失敗：$error';
  }

  @override
  String get dohTestSample => 'example.com';

  @override
  String get siteDiagnostics => '站點診斷';

  @override
  String get siteDiagnosticsDescription =>
      '檢測目前站點的 DNS、連線、憑證、頁面結構與登入狀態，協助定位常見問題';

  @override
  String get siteGroups => '站點分組';

  @override
  String get siteGroupsDescription => '給站點列表分組：可改名、調整順序、把站點移到別的分組；未設定時按類型自動歸類';

  @override
  String get siteGroupAdd => '新增分組';

  @override
  String get siteGroupName => '分組名稱';

  @override
  String get siteGroupNameHint => '留空則使用預設名稱';

  @override
  String get siteGroupRename => '重新命名分組';

  @override
  String get siteGroupMoveTo => '移動到';

  @override
  String get siteGroupEmpty => '這個分組裡還沒有站點';

  @override
  String siteGroupDeleteHint(Object name) {
    return '將刪除「$name」，組內站點會併入第一個分組';
  }

  @override
  String siteHostsCount(int count) {
    return '$count 個站點';
  }

  @override
  String get diagnose => '開始診斷';

  @override
  String get diagnosticDns => 'DNS 解析';

  @override
  String get diagnosticConnectivity => '連線（HTTP）';

  @override
  String get diagnosticCertificate => '憑證';

  @override
  String get diagnosticSite => '站點結構';

  @override
  String get diagnosticLogin => '登入';

  @override
  String get diagnosticOk => '正常';

  @override
  String get diagnosticFail => '異常';

  @override
  String get diagnosticSkipped => '跳過';

  @override
  String diagnosticDnsOk(Object host, Object addresses) {
    return '網域 $host 解析成功：$addresses';
  }

  @override
  String diagnosticDnsFail(Object host) {
    return '無法解析網域 $host';
  }

  @override
  String diagnosticHttpOk(int code) {
    return 'HTTP $code，站點可達';
  }

  @override
  String diagnosticHttpFail(int code) {
    return 'HTTP $code，存取被拒絕';
  }

  @override
  String diagnosticError(Object detail) {
    return '檢測失敗：$detail';
  }

  @override
  String diagnosticCertificateOk(Object issuer) {
    return '憑證有效，簽發者：$issuer';
  }

  @override
  String get diagnosticCertificateNone => '未取得憑證資訊';

  @override
  String diagnosticSiteOk(Object url) {
    return '頁面結構正常：$url';
  }

  @override
  String diagnosticSiteFail(int code) {
    return 'HTTP $code，站點異常';
  }

  @override
  String get diagnosticSiteStructure => '頁面結構不符預期，可能是鏡像站已失效或站點改版';

  @override
  String diagnosticLoginSaved(Object name) {
    return '已儲存帳號：$name';
  }

  @override
  String get diagnosticLoginSkipped => '未登入，跳過登入檢測';

  @override
  String get suggestionLabel => '建議';

  @override
  String get suggestionCloudflare =>
      '請求被伺服器拒絕，可能是 Cloudflare 驗證或地區限制，請切換網路環境或更換鏡像站位址';

  @override
  String get suggestionCloudflareBlocked =>
      '目前網路出口已被 Cloudflare 封鎖，站點不再提供驗證入口。請更換網路（家寬直連通常可用；機房/代理 IP 容易被攔）或關閉代理後重試';

  @override
  String get suggestionDns => '系統 DNS 可能被污染，建議開啟「使用內建 Hosts」或改用 DNS over HTTPS';

  @override
  String get suggestionTimeout => '伺服器回應過慢或網路不通，請檢查網路後重試';

  @override
  String get suggestionSite => '站點回應異常，請嘗試更換鏡像站位址';

  @override
  String addressLatencyPreferred(Object address, int ms) {
    return '目前優選：$address（$ms ms）';
  }

  @override
  String get proxy => '代理';

  @override
  String get proxyDescription => '跟隨系統時使用系統代理；不使用代理時內建 Hosts 與 DoH 才會生效';

  @override
  String get proxySystem => '跟隨系統';

  @override
  String get proxyDirect => '不使用代理';

  @override
  String get proxyCustom => '自訂代理';

  @override
  String get proxyCustomAddress => '代理位址';

  @override
  String get proxyCustomAddressHint => '例如 127.0.0.1:7897，可省略 http://';

  @override
  String get proxyDirectOnlyHint => '目前走了代理，內建 Hosts 不會生效';

  @override
  String get proxyAddressEmpty => '請輸入代理位址';

  @override
  String get proxyAddressMissingPort => '位址需要包含連接埠，例如 127.0.0.1:7897';

  @override
  String get proxyAddressUnsupportedScheme =>
      '僅支援 http:// 與 https://，例如 http://127.0.0.1:7897';

  @override
  String get proxyAddressSocksUnsupported =>
      '播放器與網頁元件均不支援 SOCKS 代理，請改用代理工具提供的 HTTP 混合埠（通常是 7897）';

  @override
  String proxyCurrent(String value) {
    return '目前生效：$value';
  }

  @override
  String get proxyCurrentDirect => '目前生效：直連';

  @override
  String get proxyPlayerCredentialsHint => '此位址帶帳號密碼：瀏覽器請求會使用，影片播放器不支援帶憑證的代理';

  @override
  String get doh => 'DNS over HTTPS';

  @override
  String get useDoh => '使用 DNS over HTTPS';

  @override
  String get dohSettings => 'DNS over HTTPS 設定';

  @override
  String get dohDisabled => '已關閉';

  @override
  String get dohPreset => '服務商';

  @override
  String get dohCustomUrl => '自訂 DoH 位址';

  @override
  String get dohBootstrapIps => 'Bootstrap IP 位址';

  @override
  String get dohBootstrapIpsDescription => '可使用逗號、空格或換行分隔';

  @override
  String get dohTimeoutSeconds => '逾時秒數';

  @override
  String get dohTimeoutSecondsDescription => '範圍為 1 至 60 秒';

  @override
  String get customMirrorSite => '自訂鏡像站';

  @override
  String get customMirrorSiteHint =>
      '請輸入與主站結構相同、直達首頁的鏡像站，例如 https://www.example.com/enter；首頁會依輸入原樣請求';

  @override
  String get siteUnreachableHint => '連不上主站，目前的代理設定可能不可用。';

  @override
  String get siteUnreachableAction => '開啟網路設定';

  @override
  String get enableCustomMirrorSite => '啟用自訂鏡像站';

  @override
  String get customMirrorSiteInvalid =>
      '請輸入有效且直達首頁的 HTTPS 網址，例如 https://www.example.com/enter';

  @override
  String get customMirrorApiPathMode => '其他介面路徑';

  @override
  String get customMirrorPathFollowHome => '跟隨首頁目錄';

  @override
  String get customMirrorPathFollowHomeSummary =>
      '例如 https://www.example.com/enter/search';

  @override
  String get customMirrorPathRoot => '使用根網域';

  @override
  String get customMirrorPathRootSummary =>
      '例如 https://www.example.com/search；首頁一律使用上方輸入的網址';

  @override
  String get testConnection => '測試連線';

  @override
  String customMirrorTestSuccess(Object homeUrl, Object apiBase) {
    return '測試成功\n首頁：$homeUrl\n其他介面基址：$apiBase';
  }

  @override
  String customMirrorTestJavSuccess(Object source, Object base, int count) {
    return '測試成功：識別為 $source 源\n請求位址：$base\n已解析 $count 條';
  }

  @override
  String customMirrorTestPartialSuccess(Object apiBase, int statusCode) {
    return '首頁測試成功，但其他介面測試失敗\n其他介面基址：$apiBase\n原因：HTTP $statusCode';
  }

  @override
  String customMirrorTestFailed(Object error) {
    return '測試失敗：$error';
  }

  @override
  String customMirrorTestFailedHttp(int statusCode, Object url) {
    return '測試失敗：HTTP $statusCode\n首頁：$url';
  }

  @override
  String get customMirrorTestParseFailed => '已連線，但首頁結構解析失敗';

  @override
  String get customMirrorTestChallenge => '該網站受 Cloudflare 保護，可能無法使用';

  @override
  String get custom => '自訂';

  @override
  String get cloudflareVerification => 'Cloudflare 驗證';

  @override
  String get cloudflareVerificationDescription => '存取受保護頁面時完成驗證';

  @override
  String get autoCheckUpdates => '自動檢查更新';

  @override
  String get useUpdateMirror => '自動使用更新鏡像';

  @override
  String get useUpdateMirrorDescription =>
      '優先走更新鏡像下載（比直連 GitHub 快得多），鏡像都失敗時才回退到直連';

  @override
  String get checkUpdates => '檢查更新';

  @override
  String get application => '應用程式';

  @override
  String get applicationSettings => '應用程式';

  @override
  String get applicationSettingsDescription => '修改應用程式相關設定';

  @override
  String get other => '其他';

  @override
  String get keyframeManagement => '關鍵 H 幀管理';

  @override
  String get about => '關於';

  @override
  String get aboutDescription => '版本與開源資訊';

  @override
  String get explore => '探索';

  @override
  String get library => '收藏';

  @override
  String get cache => '快取';

  @override
  String get storage => '儲存';

  @override
  String get clearCache => '清理快取';

  @override
  String get clearCacheDescription => '清除封面圖片與列表資訊的快取，下載內容與觀看記錄不受影響';

  @override
  String cacheUsage(String size) {
    return '目前佔用 $size';
  }

  @override
  String cacheCleared(String size) {
    return '已清理 $size';
  }

  @override
  String get more => '查看更多';

  @override
  String get logs => '日誌';

  @override
  String get logsDescription => '記錄應用程式的執行過程與錯誤，排查問題時匯出給開發者';

  @override
  String logsUsage(String size, int count) {
    return '目前佔用 $size，共 $count 個檔案';
  }

  @override
  String get logFiles => '日誌檔案';

  @override
  String get exportLogs => '匯出日誌';

  @override
  String get copyAllLogs => '複製全部日誌';

  @override
  String get copiedAllLogs => '已複製全部日誌';

  @override
  String get openLogsFolder => '開啟日誌資料夾';

  @override
  String get clearLogs => '清空日誌';

  @override
  String get clearLogsDescription => '刪除全部日誌檔案，不影響設定與下載內容';

  @override
  String get logsExported => '日誌已匯出';

  @override
  String get logsCleared => '日誌已清空';

  @override
  String get noLogsToExport => '還沒有日誌可匯出';

  @override
  String get logsFolderUnavailable => '無法開啟日誌資料夾，可在設定中查看路徑';

  @override
  String get previousPage => '上一頁';

  @override
  String get nextPage => '下一頁';

  @override
  String get featured => '首頁推薦';

  @override
  String get retry => '重試';

  @override
  String get videoSourceUnavailable => '沒有可播放的影片來源';

  @override
  String get videoPlaybackFailed => '影片載入失敗';

  @override
  String get completeCloudflareVerification => '完成 Cloudflare 驗證';

  @override
  String get searchHint => '搜尋影片、作者、標籤…';

  @override
  String get noSearchResults => '沒有找到符合的影片';

  @override
  String get javSourceSearchHint => 'AV 源只支援關鍵字搜尋，請輸入關鍵字';

  @override
  String get recommendedVideos => '推薦影片';

  @override
  String category(Object value) {
    return '分類：$value';
  }

  @override
  String sort(Object value) {
    return '排序：$value';
  }

  @override
  String releaseDate(Object value) {
    return '發布日期：$value';
  }

  @override
  String get releaseDateTitle => '發布日期';

  @override
  String duration(Object value) {
    return '時長：$value';
  }

  @override
  String get searchAuthors => '搜尋作者';

  @override
  String tagsSelected(int count) {
    return '標籤：已選 $count';
  }

  @override
  String get broadMatch => '廣泛配對';

  @override
  String get broadMatchDescription => '配對任一已選標籤，結果較多但精準度較低。';

  @override
  String get tagVideoAttributes => '影片屬性';

  @override
  String get tagRelationships => '人物關係';

  @override
  String get tagCharacterSettings => '角色設定';

  @override
  String get tagAppearance => '外貌身材';

  @override
  String get tagSettings => '情境場所';

  @override
  String get tagStory => '故事劇情';

  @override
  String get tagPositions => '性交體位';

  @override
  String get dateRange => '大致範圍';

  @override
  String get specificYearMonth => '具體年月';

  @override
  String get year => '年份';

  @override
  String get month => '月份';

  @override
  String get allYears => '全部年份';

  @override
  String get allMonths => '全部月份';

  @override
  String get apply => '套用';

  @override
  String get clear => '清除';

  @override
  String get all => '全部';

  @override
  String get defaultValue => '預設';

  @override
  String get comments => '評論';

  @override
  String get reload => '重新載入';

  @override
  String get noComments => '還沒有人評論';

  @override
  String get previews => '新番預告';

  @override
  String get previewSource => '預告資料來源';

  @override
  String get previewSourceAuto => '自動';

  @override
  String get previewSourceDefault => '預設站點';

  @override
  String get previewSourceGetchu => 'Getchu';

  @override
  String get previewSourceAutoDescription => '預設站點的預告無法使用時自動改用 Getchu';

  @override
  String get previewSourceDefaultDescription => '只使用預設站點的預告表';

  @override
  String get previewSourceGetchuDescription => '只使用 Getchu 的預告表';

  @override
  String get previewSourceSwitched => '預設站點的預告暫時無法使用，已改用 Getchu';

  @override
  String get previewSwitchingSource => '正在改用 Getchu 預告來源';

  @override
  String get previewSwitchingSourceDetail =>
      '預設站點的預告表取不到，正在換用 Getchu，這一步可能要幾秒。';

  @override
  String get previewNoItems => '預設站點這個月沒有回傳預告條目';

  @override
  String get getchuPreviews => 'Getchu 新番預告';

  @override
  String getchuPreviewMonth(Object month) {
    return 'Getchu $month 新番表';
  }

  @override
  String get getchuPreviewUnavailable => 'Getchu 新番預告暫時無法使用';

  @override
  String get noGetchuPreviews => '這個月還沒有 Getchu 新番預告';

  @override
  String get getchuPreviewDetail => 'Getchu 新番詳情';

  @override
  String get openGetchu => '開啟 Getchu';

  @override
  String get playTrailer => '播放預告片';

  @override
  String trailerNumber(int number) {
    return '預告片 $number';
  }

  @override
  String get productIntroduction => '商品介紹';

  @override
  String get story => '故事';

  @override
  String get staff => '製作人員';

  @override
  String get getchuSeries => '系列商品';

  @override
  String get getchuNotYetReleased => '尚未發售';

  @override
  String get overview => '概覽';

  @override
  String get trailers => '預告片';

  @override
  String get gallery => '圖集';

  @override
  String get basicInfo => '基本資訊';

  @override
  String get startWatching => '開始觀看';

  @override
  String totalEpisodeCount(int count) {
    return '共 $count 集';
  }

  @override
  String get searchEpisodes => '搜尋劇集';

  @override
  String get noMatchingEpisodes => '沒有符合的劇集';

  @override
  String get rating => '評分';

  @override
  String get views => '播放量';

  @override
  String get commentCount => '評論數';

  @override
  String get durationLabel => '時長';

  @override
  String get categoryLabel => '分類';

  @override
  String get noInfo => '暫無資訊';

  @override
  String get priceLabel => '價格';

  @override
  String get releaseDateLabel => '發售日';

  @override
  String seriesItemCount(int count) {
    return '$count 個';
  }

  @override
  String imageCount(int count) {
    return '$count 張';
  }

  @override
  String previewMonth(Object month) {
    return '$month 新番表';
  }

  @override
  String get previousMonth => '上個月';

  @override
  String get nextMonth => '下個月';

  @override
  String get previewUnavailable => '本月新番預告暫時無法使用';

  @override
  String get previewUnavailableDescription => '可以重新載入，或查看此前月份的新番預告。';

  @override
  String get noPreviews => '這個月還沒有新番預告';

  @override
  String get noPreviewsDescription => '新番資料發布後會在這裡顯示，也可以先瀏覽此前月份。';

  @override
  String get watchVideo => '觀看影片';

  @override
  String previewImages(int count) {
    return '預告圖片（$count）';
  }

  @override
  String get statistics => '統計';

  @override
  String watchDuration(Object duration) {
    return '觀看時長  $duration';
  }

  @override
  String get noWatchHistory => '暫無觀看紀錄';

  @override
  String hoursMinutes(Object hours, Object minutes) {
    return '$hours時$minutes分';
  }

  @override
  String minutes(Object value) {
    return '$value分鐘';
  }

  @override
  String seconds(Object value) {
    return '$value秒';
  }

  @override
  String get myLibrary => '我的收藏';

  @override
  String get watchLater => '稍後觀看';

  @override
  String get favoriteVideos => '喜歡的影片';

  @override
  String get subscriptions => '我的訂閱';

  @override
  String get noWatchLater => '暫無稍後觀看影片';

  @override
  String get noFavoriteVideos => '暫無喜歡的影片';

  @override
  String get noSubscriptionVideos => '暫無訂閱影片';

  @override
  String selectedItems(int count) {
    return '已選 $count 項';
  }

  @override
  String get select => '選擇';

  @override
  String get deleteSelectedCache => '刪除所選快取';

  @override
  String deleteSelectedCacheConfirmation(int count) {
    return '刪除所選的 $count 個快取？本機檔案會一併刪除。';
  }

  @override
  String cacheSummary(int count, String size) {
    return '$count 個影片 · 共 $size';
  }

  @override
  String get groups => '分組';

  @override
  String get groupSettings => '分組設定';

  @override
  String get emptyCacheHint => '下載完成的影片會出現在這裡';

  @override
  String get unpin => '取消固定';

  @override
  String get createGroup => '新增群組';

  @override
  String get noCache => '暫無快取';

  @override
  String get cachedVideos => '已快取影片';

  @override
  String get activeDownloads => '正在快取';

  @override
  String get cacheEmptyActive => '目前沒有正在快取的任務';

  @override
  String get goToDetail => '前往詳情頁';

  @override
  String get startCache => '開始快取';

  @override
  String folderContents(int count) {
    return '$count 個內容';
  }

  @override
  String get mainEpisodes => '正片';

  @override
  String folderSize(Object size) {
    return '共 $size';
  }

  @override
  String get taskSort => '任務排序';

  @override
  String get sortByDefault => '預設排序';

  @override
  String get sortByRecent => '最近更新';

  @override
  String get sortByName => '依名稱';

  @override
  String get sortBySize => '依大小';

  @override
  String get moreActions => '更多操作';

  @override
  String get noGrouping => '不分組';

  @override
  String get startAll => '全部開始';

  @override
  String get pauseAll => '全部暫停';

  @override
  String get deleteAll => '全部刪除';

  @override
  String get pause => '暫停';

  @override
  String get resume => '繼續';

  @override
  String get paused => '已暫停';

  @override
  String get switchToGrid => '網格檢視';

  @override
  String get switchToList => '清單檢視';

  @override
  String get openFolder => '開啟';

  @override
  String get backToCache => '全部下載';

  @override
  String get selectQuality => '目前畫質';

  @override
  String get myDownloads => '我的下載';

  @override
  String downloadCountButton(int count) {
    return '下載($count)';
  }

  @override
  String get localVideoMissing => '本機影片檔案不存在，請刪除該快取後重新下載';

  @override
  String get deleteCache => '刪除快取';

  @override
  String deleteCacheConfirmation(Object title) {
    return '刪除「$title」的本機快取？';
  }

  @override
  String deleteGroupTitle(Object name) {
    return '刪除「$name」';
  }

  @override
  String get moveGroupCacheToDefault => '該群組中的快取將移至預設群組。';

  @override
  String get groupName => '群組名稱';

  @override
  String get confirm => '確定';

  @override
  String get confirmExitTitle => '真的要退出嗎?';

  @override
  String get queued => '等待中';

  @override
  String get downloading => '下載中';

  @override
  String get completed => '已完成';

  @override
  String get failed => '失敗';

  @override
  String downloadSpeed(Object speed) {
    return '$speed/s';
  }

  @override
  String downloadProgressFull(Object speed, Object downloaded, Object total) {
    return '$speed · $downloaded / $total';
  }

  @override
  String downloadProgressPartial(Object speed, Object downloaded) {
    return '$speed · $downloaded';
  }

  @override
  String commentsTitle(Object title) {
    return '$title 評論';
  }

  @override
  String date(int year, int month, int day) {
    return '$year年$month月$day日';
  }

  @override
  String get thirdPartyClient => '第三方 Hanime1 用戶端';

  @override
  String get version => '版本';

  @override
  String get dataSource => '資料來源';

  @override
  String get dataSourceDescription => 'Hanime1 網站公開頁面內容';

  @override
  String get githubRepository => 'GitHub 儲存庫';

  @override
  String get reportIssue => '回報問題';

  @override
  String get submitGitHubIssue => '提交 GitHub Issue';

  @override
  String get openSourceLicense => '開源授權';

  @override
  String get verificationComplete => '驗證完成';

  @override
  String get play => '播放';

  @override
  String get exitFullscreen => '退出全螢幕';

  @override
  String get fullscreenPlayback => '全螢幕播放';

  @override
  String get pauseBeforeAddingKeyframe => '請先暫停影片，再新增關鍵 H 幀';

  @override
  String get addKeyframe => '新增關鍵 H 幀';

  @override
  String addKeyframeConfirmation(int position) {
    return '將目前暫停位置加入關鍵 H 幀？\n\n目前時間：$position ms\n相鄰關鍵幀至少間隔 10 秒。';
  }

  @override
  String get add => '新增';

  @override
  String get keyframeAdded => '已新增關鍵 H 幀';

  @override
  String get keyframeTooClose => '與已有關鍵幀間隔不足 10 秒';

  @override
  String get longPressAddKeyframe => '長按新增關鍵 H 幀';

  @override
  String get keyframes => '關鍵 H 幀';

  @override
  String get deleteCurrentVideoKeyframes => '刪除目前影片的全部關鍵 H 幀';

  @override
  String get deleteCurrentVideoKeyframesConfirmation => '刪除目前影片的全部關鍵 H 幀？';

  @override
  String get editKeyframe => '修改關鍵 H 幀';

  @override
  String keyframeCountdown(Object seconds) {
    return '關鍵 H 幀還有 $seconds 秒';
  }

  @override
  String get episodeList => '劇集清單';

  @override
  String get seriesVideos => '系列影片';

  @override
  String get relatedVideos => '相關推薦';

  @override
  String get studio => '廠商';

  @override
  String get subscribed => '已訂閱';

  @override
  String get subscribe => '訂閱';

  @override
  String get favorite => '收藏';

  @override
  String get download => '下載';

  @override
  String get share => '分享';

  @override
  String get selectDownloadQuality => '選擇下載畫質';

  @override
  String get startDownload => '開始下載';

  @override
  String get downloadQualitySection => '畫質';

  @override
  String get downloadEpisodesSection => '集數';

  @override
  String get downloadGroupSection => '分組';

  @override
  String downloadEpisodeCount(int count) {
    return '$count 集';
  }

  @override
  String get downloadSelectAllEpisodes => '全選';

  @override
  String get downloadClearEpisodes => '清空';

  @override
  String get downloadCurrentOnly => '僅目前這一集';

  @override
  String downloadPartialFailed(int count) {
    return '$count 集無法準備下載來源';
  }

  @override
  String get downloadNothingSelected => '請至少選擇一集';

  @override
  String get addedToDownloadQueue => '已加入下載佇列';

  @override
  String get downloadHandedToMainWindow => '已交給主視窗下載，進度在「快取」裡查看';

  @override
  String get collapse => '收起';

  @override
  String get collapseSidebar => '收起側邊欄';

  @override
  String get expandSidebar => '展開側邊欄';

  @override
  String get expand => '展開';

  @override
  String get description => '簡介';

  @override
  String get commentsLoadFailed => '評論載入失敗';

  @override
  String keyframeCount(int count) {
    return '$count 個關鍵幀';
  }

  @override
  String get themeMode => '主題模式';

  @override
  String get followSystem => '跟隨系統';

  @override
  String get light => '淺色';

  @override
  String get dark => '深色';

  @override
  String get themeColor => '主題色';

  @override
  String get rose => '玫紅';

  @override
  String get blue => '藍色';

  @override
  String get teal => '青綠';

  @override
  String get amber => '琥珀';

  @override
  String get forestGreen => '森林綠';

  @override
  String get orange => '橙色';

  @override
  String get indigo => '靛藍';

  @override
  String get pink => '粉色';

  @override
  String get purple => '紫色';

  @override
  String get keyframeSettingsDescription => '管理開關及各影片的關鍵 H 幀';

  @override
  String get latestVersion => '目前已是最新版本';

  @override
  String newVersionAvailable(Object version) {
    return '發現新版本 $version';
  }

  @override
  String get newVersionReleased => '已發布新版本。';

  @override
  String get later => '稍後';

  @override
  String get updateNow => '現在更新';

  @override
  String get noInstallableApk => '目前版本沒有可安裝的 APK 檔案';

  @override
  String get updateIncomplete => '更新未完成';

  @override
  String get downloadingUpdate => '正在下載更新';

  @override
  String get connecting => '正在連線...';

  @override
  String updateFailed(Object error) {
    return '更新失敗：$error';
  }

  @override
  String get close => '關閉';

  @override
  String get networkErrorTitle => '網頁打不開';

  @override
  String get networkUnreachableTitle => '這個站點連不上';

  @override
  String networkUnreachableDetail(String host, int attempts) {
    return '$host 的 $attempts 個候選位址都沒連上';
  }

  @override
  String get networkUnreachableSuggestion =>
      '線路到該站點不通。在「網路設定」裡改用代理，或換一個站點位址，通常就能恢復。';

  @override
  String get openNetworkSettings => '網路設定';

  @override
  String get loginLoadFailedHint =>
      '登入頁連不上站點。若設定裡的代理選了「不使用代理」，該站點通常直連打不開，請到「設定 → 網路」開啟代理或切換站點位址後重試。';

  @override
  String get monetColors => '莫內取色';

  @override
  String get monetColorsDescription => '使用系統桌布動態配色';

  @override
  String get downloadSettings => '下載設定';

  @override
  String get downloadSettingsDescription => '速度與同時下載數量限制';

  @override
  String get downloadSpeedLimit => '下載速度限制';

  @override
  String get unlimited => '不限速';

  @override
  String get concurrentDownloads => '同時下載數量限制';

  @override
  String concurrentDownloadsDescription(int count) {
    return '同時下載 $count 部影片';
  }

  @override
  String get autoGroupDownloads => '自動建立系列分組';

  @override
  String get autoGroupDownloadsDescription => '把新下載的影片放進以影片命名的分組';

  @override
  String get groupNameFromSeries => '分組名使用系列名稱';

  @override
  String get groupNameFromSeriesUnavailable => '未能從標題中識別系列名稱';

  @override
  String get groupNameTraditional => '分組名使用繁體';

  @override
  String willUseExistingGroup(String name) {
    return '將使用已有分組「$name」';
  }

  @override
  String willCreateNewGroup(String name) {
    return '將建立新分組「$name」';
  }

  @override
  String get downloadPath => '下載路徑';

  @override
  String get defaultDownloadPath =>
      '/storage/emulated/0/Android/data/com.liar.han1meplus/files/Download/';

  @override
  String get exportDownloads => '匯出下載項目';

  @override
  String get exportDownloadsDescription => '將私有下載目錄中的所有已下載項目匯出至自訂目錄';

  @override
  String get exportCompleted => '下載項目已匯出';

  @override
  String get amoledMode => 'AMOLED 模式';

  @override
  String get amoledModeDescription => '深色主題使用純黑背景';

  @override
  String get textSize => '文字大小';

  @override
  String get textSizePreview => '人生意義是什麼？';

  @override
  String get preview => '預覽';

  @override
  String get watchHistory => '觀看記錄';

  @override
  String get playlists => '播放清單';

  @override
  String get noPlaylists => '暫無播放清單';

  @override
  String get deletePlaylist => '刪除播放清單';

  @override
  String deletePlaylistConfirmation(Object title) {
    return '確定刪除「$title」嗎？';
  }

  @override
  String videoCount(int count) {
    return '$count 部影片';
  }

  @override
  String loadFailed(Object error) {
    return '載入失敗：$error';
  }

  @override
  String get playlistEmpty => '播放清單為空';

  @override
  String get writeComment => '發表評論';

  @override
  String get commentHint => '輸入評論內容';

  @override
  String get latest => '最新';

  @override
  String get popular => '熱門';

  @override
  String get oldest => '最早';

  @override
  String playlistCreatedBy(Object name) {
    return '由 $name 建立';
  }

  @override
  String playlistStats(int count, int views) {
    return '播放清單 • $count 部影片 • 觀看次數：$views 次';
  }

  @override
  String get playAll => '全部播放';

  @override
  String get earliest => '最早';

  @override
  String get mostReplies => '回覆最多';

  @override
  String get mostLikes => '最多讚';

  @override
  String get mostDislikes => '最多倒讚';

  @override
  String get viewReplies => '查看回覆';

  @override
  String viewRepliesCount(int count) {
    return '查看回覆 ($count)';
  }

  @override
  String get reply => '回覆';

  @override
  String get replyComment => '回覆評論';

  @override
  String get send => '傳送';

  @override
  String get addToPlaylist => '加入清單';

  @override
  String get newPlaylist => '新增播放清單';

  @override
  String get name => '名稱';

  @override
  String get create => '建立';

  @override
  String get account => '帳戶';

  @override
  String get logout => '登出';

  @override
  String get logoutConfirmation => '確定要登出目前帳戶嗎？';

  @override
  String get accountProfile => '帳戶資料';

  @override
  String get signedIn => '已登入';

  @override
  String get signedOut => '未登入';

  @override
  String accountSummary(
    Object id,
    int subscriberCount,
    int videoCount,
    Object joined,
  ) {
    return '@$id\n$subscriberCount 位訂閱者 · $videoCount 部影片\n$joined';
  }

  @override
  String subscriberVideoCount(int subscriberCount, int videoCount) {
    return '$subscriberCount 位訂閱者 · $videoCount 部影片';
  }

  @override
  String joinedDate(Object date) {
    return '加入於 $date';
  }

  @override
  String get mine => '我的';

  @override
  String get watchStats => '觀看統計';

  @override
  String get last30Days => '近 30 天';

  @override
  String get unitVideos => '部';

  @override
  String get topRating => '最高好評率';

  @override
  String get noRatingYet => '暫無評分';

  @override
  String get recentWatch => '最近觀看';

  @override
  String totalRecordCount(int count) {
    return '共 $count 條';
  }

  @override
  String get viewAll => '全部';

  @override
  String get followUpdates => '關注更新';

  @override
  String get watched => '已看';

  @override
  String get followed => '關注';

  @override
  String get noFollowedArtists => '還沒有關注任何作者';

  @override
  String get downloadManage => '下載管理';

  @override
  String get justNow => '剛剛';

  @override
  String minutesAgo(int count) {
    return '$count 分鐘前';
  }

  @override
  String hoursAgo(int count) {
    return '$count 小時前';
  }

  @override
  String daysAgo(int count) {
    return '$count 天前';
  }

  @override
  String get tapToLogin => '點擊前往登入';

  @override
  String get editProfile => '編輯個人資料';

  @override
  String get changePassword => '變更密碼';

  @override
  String get username => '使用者名稱';

  @override
  String get email => '電子郵件';

  @override
  String get saveProfile => '儲存資料';

  @override
  String get oldPassword => '舊密碼';

  @override
  String get newPassword => '新密碼';

  @override
  String get confirmNewPassword => '確認新密碼';

  @override
  String get login => '登入';

  @override
  String get loginSubtitle => '用站點帳號登入後即可同步收藏與觀看記錄';

  @override
  String get loginPrivacyHint => '登入資訊僅保存在本機';

  @override
  String get loginWebHint => '下方開啟的是站點的登入頁，登入成功後會自動返回。';

  @override
  String get loginHeroTagline => '發現 · 追番 · 管理';

  @override
  String get loginSaveNow => '我已登入，儲存並返回';

  @override
  String get loginNotDetected => '還沒偵測到登入。請先在站點頁面裡完成登入，再點這裡。';

  @override
  String get loginOpening => '正在開啟站點登入頁…';

  @override
  String get loginEmailLabel => '電子郵件';

  @override
  String get loginEmailHint => 'name@example.com';

  @override
  String get loginPasswordLabel => '密碼';

  @override
  String get loginShowPassword => '顯示密碼';

  @override
  String get loginHidePassword => '隱藏密碼';

  @override
  String get loginWrongCredentials => '電子郵件或密碼不對，請檢查後重試。';

  @override
  String get loginCaptchaRequired => '站點要求先完成人機驗證。請用站點登入頁登入。';

  @override
  String get loginBlocked => '被站點的防護攔住了。請用站點登入頁登入，或稍後再試。';

  @override
  String get loginFailed => '登入沒有成功，請稍後再試。';

  @override
  String get loginUseSitePage => '用站點登入頁';

  @override
  String get loginEmptyEmail => '請輸入電子郵件';

  @override
  String get loginEmptyPassword => '請輸入密碼';

  @override
  String get loginCaptchaLabel => '人機驗證';

  @override
  String get loginCaptchaLoading => '正在載入人機驗證…';

  @override
  String get loginCaptchaFailed => '人機驗證載入失敗。可以重試，或改用站點登入頁。';

  @override
  String get loginCaptchaPending => '請先勾選下方的人機驗證。';

  @override
  String get loginCaptchaNotNeeded => '已偵測到站點登入狀態，無需人機驗證。';

  @override
  String get finishLogin => '完成登入';

  @override
  String get playbackSettings => '播放設定';

  @override
  String get playbackSettingsDescription => '倍數、長按倍數與控制器顯示時間';

  @override
  String get defaultPlaybackSpeed => '預設播放倍數';

  @override
  String get longPressPlaybackSpeed => '預設長按倍數';

  @override
  String get playerControlsTimeout => '播放控制器消失時間';

  @override
  String get playerControlsTimeoutDescription => '不操作時自動隱藏播放控制器';

  @override
  String get privacySettings => '隱私設定';

  @override
  String get appLock => '使用應用鎖定螢幕';

  @override
  String get appLockDescription => '開啟後，進入應用時需驗證螢幕鎖，防止別人開啟';

  @override
  String get emergencyExit => '緊急狀況';

  @override
  String get emergencyExitDescription => '開啟後，應用內連續按三次音量上鍵會停止播放並返回桌面';

  @override
  String get hideFromRecents => '從最近工作中隱藏';

  @override
  String get hideFromRecentsDescription => '應用在背景時，從最近工作中隱藏應用';

  @override
  String get commentSettings => '評論設定';

  @override
  String get enableComments => '啟用評論區';

  @override
  String get commentsDisabled => '評論區已關閉';

  @override
  String get commentKeywordFilter => '關鍵詞屏蔽';

  @override
  String get commentKeywordFilterDescription => '包含關鍵詞的評論不會顯示';

  @override
  String get keyword => '關鍵詞';

  @override
  String get deepLinkSettings => '應用深層連結設定';

  @override
  String get deepLinkSettingsDescription => '開啟相關網頁後能快速跳轉至本 App';

  @override
  String get openAppLinkSettings => '管理網頁連結';

  @override
  String get openAppLinkSettingsDescription => '在系統設定中允許 Han1meWinPlus 開啟支援的連結';

  @override
  String get playbackSpeed => '播放倍數';

  @override
  String get lockControls => '鎖定播放面板';

  @override
  String get unlockControls => '解除播放面板鎖定';

  @override
  String get brightness => '亮度';

  @override
  String get volume => '音量';

  @override
  String get comicMode => '觀看漫畫';

  @override
  String get compactSearchCards => '搜尋部分分類使用新的影片卡片';

  @override
  String get compactSearchCardsDescription =>
      '開啟後裏番和泡麵番分類使用緊湊的縱向影片卡片，封面在上標題在下，節省空間';

  @override
  String get expandHomeVideoCards => '展開首頁影片卡片';

  @override
  String get expandHomeVideoCardsDescription =>
      '關閉時首頁每個分類橫向顯示一行影片；開啟後使用影片卡片每行數量設定';

  @override
  String get comicModeDescription => '開啟後首頁、收藏和快取僅顯示漫畫內容';

  @override
  String get comicBrowse => '漫畫篩選';

  @override
  String get trendingComics => '發燒漫畫';

  @override
  String get latestComics => '最新上傳';

  @override
  String get comicSearchUnavailable => '漫畫不支援關鍵字搜尋';

  @override
  String get comicDetails => '漫畫詳情';

  @override
  String get read => '閱讀';

  @override
  String pageCount(int count) {
    return '$count 頁';
  }

  @override
  String get tags => '標籤';

  @override
  String get chapter => '目錄';

  @override
  String get chapterOne => '第 1 章';

  @override
  String get addToLibrary => '加入收藏';

  @override
  String get cacheComicConfirmation => '確定快取整本漫畫嗎？';

  @override
  String get info => '資訊';

  @override
  String get noComics => '暫無漫畫';

  @override
  String get pageNumber => '頁碼';

  @override
  String get readingMode => '閱讀模式';

  @override
  String get general => '一般';

  @override
  String get leftToRight => '單頁式（從左到右）';

  @override
  String get rightToLeft => '單頁式（從右到左）';

  @override
  String get topToBottom => '單頁式（從上到下）';

  @override
  String get scroll => '條漫';

  @override
  String get scrollGap => '條漫（頁間有空隙）';

  @override
  String get black => '黑色';

  @override
  String get gray => '灰色';

  @override
  String get white => '白色';

  @override
  String get cacheCategory => '快取分類';

  @override
  String get newCategory => '新分類';

  @override
  String get navigationDrawer => '使用導覽抽屜';

  @override
  String get colorScheme => '配色方案';

  @override
  String get colorRose => '玫瑰紅';

  @override
  String get colorBlue => '藍色';

  @override
  String get colorTeal => '青色';

  @override
  String get colorAmber => '琥珀色';

  @override
  String get colorGreen => '綠色';

  @override
  String get colorOrange => '橙色';

  @override
  String get colorIndigo => '靛藍色';

  @override
  String get colorPink => '粉紅色';

  @override
  String get colorPurple => '紫色';

  @override
  String get colorWhite => '白色';

  @override
  String get colorCustom => '自訂';

  @override
  String get colorCompassTitle => '主題色彩色羅盤';

  @override
  String get colorCompassGuide => '拖動羅盤選取色相與飽和度，再調整明暗。也可以直接輸入色值。';

  @override
  String get colorHex => 'HEX 色值';

  @override
  String get colorHexInvalid => '請輸入 6 位十六進位色值';

  @override
  String get colorPreview => '預覽顏色';

  @override
  String get colorApply => '套用顏色';

  @override
  String get dynamicColor => '動態配色';

  @override
  String get display => '顯示';

  @override
  String get window => '視窗';

  @override
  String get useSystemFont => '使用系統字型';

  @override
  String get useSystemFontDescription => '關閉後使用 HarmonyOS Sans 字型';

  @override
  String get useSystemTitleBar => '使用系統標題列';

  @override
  String get useSystemTitleBarDescription => '關閉後改用應用內標題列';

  @override
  String get minimizeToTray => '關閉時最小化到系統托盤';

  @override
  String get minimizeToTrayDescription => '關閉按鈕不再退出應用，改為收進托盤常駐；托盤選單可顯示視窗或退出';

  @override
  String get openVideoInWindow => '在獨立視窗播放影片';

  @override
  String get openVideoInWindowDescription => '點擊封面時彈出獨立播放視窗，關閉後在主視窗內跳轉播放頁';

  @override
  String get localMedia => '本地媒體庫';

  @override
  String get localMediaDirectory => '本地媒體目錄';

  @override
  String get localMediaPickDirectory => '選擇目錄';

  @override
  String get localMediaRescan => '重新掃描';

  @override
  String get localMediaHint => '選擇一個目錄，掃描其中的影片檔案';

  @override
  String get localMediaEmpty => '還沒掃描到影片，先選個目錄試試';

  @override
  String get gpuApi => '渲染後端（gpu-api）';

  @override
  String get gpuApiDescription => '預設由播放器自選；Vulkan / D3D11 才支援計算著色器，改動在下次播放時生效';

  @override
  String get gpuApiAuto => '自動';

  @override
  String get gpuApiVulkan => 'Vulkan';

  @override
  String get gpuApiD3d11 => 'D3D11';

  @override
  String get floatWindow => '彈出懸浮視窗';

  @override
  String get notifications => '桌面通知';

  @override
  String get notificationsDescription => '下載完成、發現新版本時彈出系統通知';

  @override
  String get downloadComplete => '下載完成';

  @override
  String get updateAvailable => '發現新版本';

  @override
  String get windowBackdrop => '視窗背景材質';

  @override
  String get windowBackdropOff => '關閉（純色）';

  @override
  String get windowBackdropMica => 'Mica（Windows 11）';

  @override
  String get windowBackdropAcrylic => 'Acrylic（Windows 10）';

  @override
  String get globalHotkeys => '全域快捷鍵';

  @override
  String get globalHotkeysDescription => '應用未啟用時也生效，鍵位可在「快捷鍵」中修改';

  @override
  String get settingsHotkeys => '快捷鍵';

  @override
  String get hotkeyInAppSection => '應用內快捷鍵（播放頁）';

  @override
  String get hotkeyGlobalSection => '全域快捷鍵';

  @override
  String get hotkeyActionPlayPause => '播放 / 暫停';

  @override
  String get hotkeyActionSeekBackward => '快退 5 秒';

  @override
  String get hotkeyActionSeekForward => '快進 5 秒';

  @override
  String get hotkeyActionVolumeUp => '音量 +';

  @override
  String get hotkeyActionVolumeDown => '音量 −';

  @override
  String get hotkeyActionMute => '靜音 / 取消靜音';

  @override
  String get hotkeyActionFullscreen => '切換全螢幕';

  @override
  String get hotkeyActionExitFullscreen => '退出全螢幕';

  @override
  String get hotkeyExitFullscreenFixed => '固定為 Esc，不可更改';

  @override
  String get hotkeyActionPreviousEpisode => '上一集';

  @override
  String get hotkeyActionNextEpisode => '下一集';

  @override
  String get historyPreviousVideo => '上一個看過的影片';

  @override
  String get historyNextVideo => '下一個看過的影片';

  @override
  String get hotkeyActionToggleWindow => '顯示 / 隱藏視窗';

  @override
  String get hotkeyPressKeys => '按下新組合鍵（Esc 取消）';

  @override
  String hotkeyConflict(Object action) {
    return '與「$action」衝突';
  }

  @override
  String get hotkeyNeedModifier => '全域快捷鍵需要 Ctrl / Alt / Shift 等修飾鍵';

  @override
  String get hotkeyResetDefaults => '恢復預設鍵位';

  @override
  String get hotkeyRegisterFailed => '部分全域快捷鍵註冊失敗（可能被其他軟體佔用）';

  @override
  String get trayShowWindow => '顯示視窗';

  @override
  String get trayExit => '退出';

  @override
  String get minimizeWindow => '最小化';

  @override
  String get maximizeWindow => '最大化';

  @override
  String get restoreWindow => '向下還原';

  @override
  String get pinWindow => '視窗置頂';

  @override
  String get unpinWindow => '取消置頂';

  @override
  String get backToMainWindow => '回到主畫面';

  @override
  String get home => '首頁';

  @override
  String get quality => '畫質';

  @override
  String get anime4k => 'Anime4K';

  @override
  String get uploader => '上傳者';

  @override
  String get seekSensitivity => '進度滑動靈敏度';

  @override
  String get seekSensitivityDescription => '調低可減少左右滑動時的跳轉幅度';

  @override
  String seekSensitivityValue(int value) {
    return '$value%';
  }

  @override
  String get playerSettings => '解碼與算繪';

  @override
  String get playerSettingsDescription => '解碼器、渲染器及進階 libmpv 選項';

  @override
  String get hardwareDecode => '硬體解碼';

  @override
  String get hardwareDecodeDescription => '使用硬體加速解碼影片';

  @override
  String get hardwareDecoder => '硬體解碼器';

  @override
  String get hardwareDecoderDescription => '僅在硬體解碼啟用時生效';

  @override
  String get hardwareDecoderHint => '選擇不受支援的解碼器將回退到軟體解碼';

  @override
  String get projectSection => '專案';

  @override
  String get openSourceSection => '開源';

  @override
  String get sourceCode => '原始碼';

  @override
  String get upstreamProject => '來源專案';

  @override
  String get contributing => '貢獻指南';

  @override
  String get acknowledgements => '致謝';

  @override
  String get acknowledgementsBody =>
      '本應用基礎程式碼來自 Han1mePlus，感謝原作者與所有貢獻者。\n\n介面與播放能力來自 Flutter、media_kit（libmpv）、Riverpod、go_router 等開源專案。\n\n介面字型為 HarmonyOS Sans，由華為終端有限公司提供，依《HarmonyOS Sans 字體許可協議》免費使用。';

  @override
  String get agplLicense => 'AGPL-3.0 授權';

  @override
  String get thirdPartyLicenses => '第三方授權';

  @override
  String get changelog => '更新日誌';

  @override
  String get changelogUnavailable => '暫時無法取得更新日誌';

  @override
  String get openOnGitHub => '在 GitHub 開啟';

  @override
  String get aboutTitle => '關於';

  @override
  String get updateCheckFailed => '檢查更新失敗，請稍後重試';

  @override
  String get javSources => 'AV 視頻源';

  @override
  String get javSourceVerification => '需要先在應用內完成 Cloudflare 驗證';

  @override
  String get javNew => '新作上市';

  @override
  String get javUncensored => '無碼流出';

  @override
  String get javSubtitles => '中文字幕';

  @override
  String get javHot => '熱門';

  @override
  String get javTopRated => '高評分';

  @override
  String get javByCategory => '分類精選';

  @override
  String get javAmateur => '素人';

  @override
  String get updateSection => '更新';

  @override
  String get decoder => '解碼器';

  @override
  String get decoderSettings => '解碼器設定';

  @override
  String get videoRenderer => '影片渲染器';

  @override
  String get viewSettings => '檢視設定';

  @override
  String get customParameters => '自訂參數';

  @override
  String get customParametersDescription => '在預設參數之上疊加的 libmpv 參數';

  @override
  String get customParametersHint => '每行一個 key=value，例如 cache=yes';

  @override
  String get superResolution => '超解析度';

  @override
  String get superResolutionDescription => '透過 libmpv 著色器或縮放器提升畫質';

  @override
  String get availableOnlyForLibmpv => '僅在解碼器為 libmpv 時可用';

  @override
  String get none => '無';

  @override
  String get libMpv => 'libmpv';

  @override
  String get exoPlayer => 'ExoPlayer';

  @override
  String get avPlayer => 'AVPlayer';

  @override
  String get rendererAuto => 'auto';

  @override
  String get rendererGpu => 'gpu';

  @override
  String get rendererGpuNext => 'gpu-next';

  @override
  String get rendererMediacodecEmbed => 'mediacodec_embed';

  @override
  String get viewPlatformView => 'PlatformView';

  @override
  String get viewSurfaceView => 'SurfaceView';

  @override
  String get superResolutionOff => '關閉';

  @override
  String get superResolutionOffDescription => '不處理畫面，使用播放器預設縮放';

  @override
  String get superResolutionEfficiency => 'Anime4K 效率模式';

  @override
  String get superResolutionEfficiencyDescription =>
      'Anime4K 輕量模式：線條增強 + 放大，開銷較低';

  @override
  String get superResolutionQuality => 'Anime4K 品質模式';

  @override
  String get superResolutionQualityDescription =>
      'Anime4K 品質模式：線條增強 + 放大，最吃 GPU';

  @override
  String get superResolutionNatural => '自然放大（EWA Lanczos）';

  @override
  String get superResolutionNaturalDescription =>
      '不使用著色器，只把放大濾鏡換成 EWA Lanczos 銳化版';

  @override
  String get switchingQuality => '正在切換畫質…';

  @override
  String get accountManage => '帳號管理';

  @override
  String get accountManageSubtitleEmpty => '新增或切換此站點的帳號';

  @override
  String accountManageSubtitleCount(int count) {
    return '此站點已保存 $count 個帳號';
  }

  @override
  String get removeAccount => '移除帳號';

  @override
  String get addAccount => '新增帳號';

  @override
  String get defaultCategory => '預設';

  @override
  String get appLocked => '應用程式已鎖定';

  @override
  String get unlocking => '解鎖中…';

  @override
  String get unlock => '解鎖';

  @override
  String get recommendationFilters => '推薦流設定';

  @override
  String get filters => '篩選器';

  @override
  String get videoTitleKeywordFilter => '影片標題關鍵詞過濾';

  @override
  String get videoTitleKeywordFilterDescription => '隱藏標題包含關鍵詞的影片';

  @override
  String get minimumVideoDuration => '影片時長過濾';

  @override
  String get minimumVideoViews => '播放量過濾';

  @override
  String get noFilter => '不過濾';

  @override
  String get value => '數值';

  @override
  String get authorFilter => '作者過濾';

  @override
  String get authorFilterDescription => '隱藏指定作者名稱或 ID 的影片';

  @override
  String get author => '作者';

  @override
  String get videoTagFilter => '影片標籤過濾';

  @override
  String get videoTagFilterDescription => '隱藏包含指定標籤的影片';

  @override
  String get tag => '標籤';

  @override
  String get exemptSubscribedAuthors => '已關注 UP 豁免推薦過濾';

  @override
  String get exemptSubscribedAuthorsDescription => '已訂閱作者發佈的內容不會被過濾';

  @override
  String get applyFiltersToRelated => '篩選器也套用於相關影片';

  @override
  String get applyFiltersToRelatedDescription => '篩選影片詳情頁中的相關影片';

  @override
  String get applyFiltersToSearch => '篩選器也套用於搜尋';

  @override
  String get applyFiltersToSearchDescription => '篩選搜尋結果中的影片';

  @override
  String get commentUserFilter => '評論使用者過濾';

  @override
  String get commentUserFilterDescription => '隱藏指定使用者名稱或 ID 的評論';

  @override
  String get incognitoPlayback => '隱身模式';

  @override
  String get incognitoPlaybackDescription => '不保留觀看紀錄';

  @override
  String get autoPlayNext => '自動續播';

  @override
  String get autoPlayNextDescription => '目前影片播放完成後自動播放下一集';

  @override
  String get loopPlayback => '單片循環播放';

  @override
  String get loopPlaybackDescription => '目前影片播放完成後自動重新播放';

  @override
  String get autoPictureInPicture => '自動切入子母畫面';

  @override
  String get autoPictureInPictureDescription => '播放時離開應用程式自動進入子母畫面';

  @override
  String get webDavSettings => 'WebDAV 設定';

  @override
  String get webDav => 'WebDAV';

  @override
  String get webDavSync => 'WebDAV 同步';

  @override
  String get watchHistorySync => '觀看紀錄同步';

  @override
  String get favoriteSync => '收藏同步';

  @override
  String get webDavConfiguration => 'WebDAV 設定';

  @override
  String get syncWatchHistoryNow => '立即同步觀看紀錄';

  @override
  String get webDavDisabled => '請先開啟 WebDAV 同步';

  @override
  String get syncQueued => '已加入觀看紀錄同步佇列';

  @override
  String get webDavUrl => 'WebDAV 位址';

  @override
  String get password => '密碼';

  @override
  String get report => '檢舉';

  @override
  String get filter => '過濾';

  @override
  String get reportSubmitted => '檢舉已提交';

  @override
  String get castToDevice => '投放';

  @override
  String get pictureInPicture => '子母畫面';

  @override
  String get videoAspectRatio => '影片比例';

  @override
  String get aspectAuto => '自動';

  @override
  String get aspectCrop => '裁切填充';

  @override
  String get aspectStretch => '拉伸填充';

  @override
  String get aspectFourThree => '4:3';

  @override
  String get searchHistory => '搜尋歷史';

  @override
  String get searchHistoryEmpty => '暫無搜尋歷史';

  @override
  String get searchHistoryAll => '全部';

  @override
  String searchHistoryTags(int count) {
    return '$count 個標籤';
  }

  @override
  String get externalPlayback => '外部播放';

  @override
  String get addTags => '新增標籤';

  @override
  String get removeTags => '移除標籤';

  @override
  String get cachedDownloads => '已快取';

  @override
  String get selectAll => '全選';

  @override
  String get pin => '固定';

  @override
  String get switchGroup => '切換群組';

  @override
  String get pinned => '已固定';

  @override
  String get sortOrder => '排序方式';

  @override
  String get recentlyUpdated => '最近更新';

  @override
  String get deleteGroup => '刪除分組';

  @override
  String get deleteGroupDescription => '永久刪除目前分組，影片快取不會被刪除';

  @override
  String get deleteGroupConfirmation => '確定要刪除這個分組嗎？刪除後無法復原。';

  @override
  String get backupSettings => '備份設定';

  @override
  String get backupSettingsDescription => '匯入或匯出應用程式資料備份';

  @override
  String get exportDataBackup => '匯出資料備份';

  @override
  String get exportDataBackupDescription =>
      '匯出設定、觀看記錄、下載群組與影片資訊、H 關鍵幀與打卡記錄，方便換機還原。';

  @override
  String get importDataBackup => '匯入資料備份';

  @override
  String get importDataBackupDescription =>
      '從備份檔案還原設定、觀看記錄、下載群組與影片資訊、H 關鍵幀與打卡記錄。';

  @override
  String get backupExported => '資料備份已匯出';

  @override
  String get backupImported => '資料備份已匯入';

  @override
  String get androidPrivateDownloadPath =>
      'Android 下載使用應用程式私有目錄，可透過匯出下載項目儲存至 SAF 目錄';

  @override
  String get privateDownloadPath => '行動平台下載使用應用程式私有目錄，可透過匯出下載項目儲存至自訂目錄';

  @override
  String get chooseFolder => '選擇資料夾';

  @override
  String get manualCookieLogin => '手動輸入 Cookies';

  @override
  String get cookies => 'Cookies';

  @override
  String get invalidCookies => '請輸入有效的 Cookies';

  @override
  String get myListSection => '我的清單';

  @override
  String get videoSection => '影片';

  @override
  String get checkIn => '衝了麼';

  @override
  String get checkInToday => '今日打卡';

  @override
  String get checkInNotYet => '今天還沒打卡';

  @override
  String checkInTimes(int count) {
    return '已打卡 $count 次';
  }

  @override
  String get checkInNow => '打卡';

  @override
  String get checkInType => '類型';

  @override
  String get checkInTypeMasturbation => '自慰';

  @override
  String get checkInTypeWetDream => '濕夢';

  @override
  String get checkInTypeSex => '做愛';

  @override
  String get checkInTypeOral => '口交';

  @override
  String get checkInMonthDays => '本月打卡天數';

  @override
  String get checkInMonthTotal => '本月總次數';

  @override
  String get checkInBestStreak => '最佳連續';

  @override
  String get railPreviews => '新番';

  @override
  String get railWatchLater => '稍後';

  @override
  String get railFavorites => '喜歡';

  @override
  String get railPlaylists => '清單';

  @override
  String get railSubscriptions => '訂閱';

  @override
  String get railHistory => '歷史';

  @override
  String get homeQuickCategories => '首頁快捷分類';

  @override
  String get homeQuickCategoriesDescription => '頂欄顯示的六個常用分類，可自訂內容與順序';

  @override
  String get homeQuickCategoriesSelected => '已選分類（拖動排序）';

  @override
  String homeQuickCategoriesHint(int max) {
    return '最多 $max 個，點右側 ✕ 移除';
  }

  @override
  String get homeQuickCategoriesAvailable => '可選分類';

  @override
  String homeQuickCategoriesFull(int max) {
    return '已達上限（$max 個）';
  }

  @override
  String get homeQuickCategoriesNeedsNetwork => '需要先載入首頁分類（目前只能看到已儲存的分類）';

  @override
  String get clearSearchHistory => '清空';

  @override
  String get searchPopularTags => '熱門標籤';

  @override
  String get searchSortGeneral => '綜合排序';

  @override
  String get searchMoreFilters => '更多篩選';

  @override
  String get refresh => '重新整理';

  @override
  String get backToTop => '頂部';

  @override
  String get dlnaReceiver => '投屏接收端';

  @override
  String get dlnaReceiverDescription =>
      '開啟後本機會在區域網路中廣播為 DLNA 渲染裝置，手機可直接投屏到這裡播放';

  @override
  String get dlnaReceiverRunning => '已在區域網路廣播，手機搜尋到本裝置即可投屏';

  @override
  String get castWaiting => '等待手機投屏…';

  @override
  String get castLoading => '正在載入投屏內容…';

  @override
  String get castDisconnect => '中斷投屏';

  @override
  String castLoadFailed(Object error) {
    return '投屏內容載入失敗：$error';
  }

  @override
  String get developerMode => '開發者模式';

  @override
  String get developerModeDescription =>
      '開啟後影片封面以純色代替，點影片只載入播放視窗而不播放，用於介面與視窗除錯';
}
