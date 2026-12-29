// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Han1meWinPlus';

  @override
  String get settings => 'Settings';

  @override
  String get language => 'Language';

  @override
  String get systemDefault => 'System Default';

  @override
  String get simplifiedChinese => '简体中文';

  @override
  String get traditionalChinese => '繁體中文';

  @override
  String get english => 'English';

  @override
  String get keyframeSettings => 'Key H-Frame Settings';

  @override
  String get edit => 'Edit';

  @override
  String get delete => 'Delete';

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get keyframesEnabled => 'Enable Key H-Frames';

  @override
  String get keyframesEnabledDescription =>
      'Show key H-frame entries and countdown in the player';

  @override
  String get keyframesDisabledDescription => 'Key H-frames are disabled';

  @override
  String get manage => 'Manage';

  @override
  String get noKeyframes => 'No key H-frames yet';

  @override
  String get editVideoTitle => 'Edit Video Title';

  @override
  String get deleteVideoKeyframes => 'Delete this video\'s key H-frames';

  @override
  String deleteVideoKeyframesConfirmation(Object title) {
    return 'Delete all key H-frames for \"$title\"?';
  }

  @override
  String get editPosition => 'Edit Position';

  @override
  String get deleteKeyframe => 'Delete Key H-Frame';

  @override
  String get deleteKeyframeTitle => 'Delete Key H-Frame';

  @override
  String get videoTitle => 'Video Title';

  @override
  String get positionMilliseconds => 'Position (ms)';

  @override
  String get invalidKeyframe =>
      'Invalid position, or less than 10 seconds from another keyframe';

  @override
  String get content => 'Content';

  @override
  String get languageSettings => 'Language';

  @override
  String get appearance => 'Appearance';

  @override
  String get appearanceAndDisplay => 'Appearance & Display';

  @override
  String get themeAndColor => 'Theme & Color';

  @override
  String get interfaceLayout => 'Interface Layout';

  @override
  String get wallpaperColors => 'Wallpaper Colors';

  @override
  String get basicColors => 'Basic Colors';

  @override
  String get customAccentColor => 'Custom Accent Color';

  @override
  String get invalidColor => 'Enter a six-digit hex color';

  @override
  String get playback => 'Playback';

  @override
  String get playerEngine => 'Player Engine';

  @override
  String get preferredQuality => 'Preferred Quality';

  @override
  String get resumePlayback => 'Resume Playback';

  @override
  String get resumePlaybackDescription =>
      'Continue from the last position on next playback';

  @override
  String get autoPlayOnOpen => 'Play Immediately';

  @override
  String get autoPlayOnOpenDescription =>
      'Start playback automatically when a video page opens';

  @override
  String get site => 'Site';

  @override
  String get network => 'Network';

  @override
  String get networkSettings => 'Network Settings';

  @override
  String get useBuiltInHosts => 'Use Built-in Hosts';

  @override
  String get useBuiltInHostsDescription =>
      'Use built-in Cloudflare addresses for Hanime1 domains, falling back to system DNS automatically';

  @override
  String get addressLatency => 'Address Latency';

  @override
  String get addressLatencyDescription =>
      'Probes the built-in candidate addresses concurrently and prefers the fastest one; only applies when no proxy is used';

  @override
  String get addressLatencyProxyNotice =>
      'Requests currently go through a proxy, so the built-in addresses are not used; the figures below are direct-connection probes and for reference only';

  @override
  String get addressLatencyProbe => 'Test again';

  @override
  String get addressLatencyUnavailable => 'Unavailable';

  @override
  String get addressLatencyNotProbed => 'Not probed';

  @override
  String addressLatencyLastProbed(Object time) {
    return 'Last probed: $time';
  }

  @override
  String get addressLatencyDone => 'Speed test finished';

  @override
  String get addressGroupSite => 'Hanime1 site';

  @override
  String get addressGroupImageCdn => 'Image CDN';

  @override
  String get addressGroupGetchu => 'Getchu previews';

  @override
  String get addressGroupJav => 'AV video sources';

  @override
  String get addressLatencyNoCandidates =>
      'No built-in candidate addresses for this group: the site\'s edge addresses are unreachable over a direct connection, so requests fall back to system DNS or the proxy and there is nothing to measure here.';

  @override
  String get addressLatencyNoCandidatesTitle =>
      'Sites without candidate addresses';

  @override
  String addressProbeNoteHttp(int code) {
    return 'HTTP $code rejected';
  }

  @override
  String get addressProbeNoteNoBody => 'throughput not measurable';

  @override
  String get customMirrorSites => 'Mirror candidates';

  @override
  String get customMirrorSitesHint =>
      'One address per line. When a mirror goes down you can switch here instead of hunting for a new one.';

  @override
  String get customMirrorSitesEmpty => 'No mirror addresses added yet';

  @override
  String get customMirrorSiteActive => 'In use';

  @override
  String get customMirrorSiteUse => 'Switch to this one';

  @override
  String get customMirrorSiteRemove => 'Remove';

  @override
  String get dohTest => 'Test endpoint';

  @override
  String get dohTesting => 'Testing…';

  @override
  String dohTestOk(Object host, int count, int ms) {
    return 'Resolved $host to $count address(es) in $ms ms';
  }

  @override
  String dohTestFail(Object error) {
    return 'Resolution failed: $error';
  }

  @override
  String get dohTestSample => 'example.com';

  @override
  String get siteDiagnostics => 'Site Diagnostics';

  @override
  String get siteDiagnosticsDescription =>
      'Checks DNS, connectivity, certificate, page structure and login state of the current site to help locate common problems';

  @override
  String get siteGroups => 'Site Groups';

  @override
  String get siteGroupsDescription =>
      'Group the site list: rename groups, reorder them and move sites between groups; sites are categorised by type until you customise them';

  @override
  String get siteGroupAdd => 'Add group';

  @override
  String get siteGroupName => 'Group name';

  @override
  String get siteGroupNameHint => 'Leave empty to use the default name';

  @override
  String get siteGroupRename => 'Rename group';

  @override
  String get siteGroupMoveTo => 'Move to';

  @override
  String get siteGroupEmpty => 'No sites in this group yet';

  @override
  String siteGroupDeleteHint(Object name) {
    return '\"$name\" will be deleted and its sites merged into the first group';
  }

  @override
  String siteHostsCount(int count) {
    return '$count sites';
  }

  @override
  String get diagnose => 'Start diagnostics';

  @override
  String get diagnosticDns => 'DNS Lookup';

  @override
  String get diagnosticConnectivity => 'Connectivity';

  @override
  String get diagnosticCertificate => 'Certificate';

  @override
  String get diagnosticSite => 'Site Structure';

  @override
  String get diagnosticLogin => 'Login';

  @override
  String get diagnosticOk => 'OK';

  @override
  String get diagnosticFail => 'Failed';

  @override
  String get diagnosticSkipped => 'Skipped';

  @override
  String get diagnosticBlocked => 'Blocked';

  @override
  String diagnosticDnsOk(Object host, Object addresses) {
    return 'Resolved $host: $addresses';
  }

  @override
  String diagnosticDnsFail(Object host) {
    return 'Could not resolve $host';
  }

  @override
  String diagnosticHttpOk(int code) {
    return 'HTTP $code, the site is reachable';
  }

  @override
  String diagnosticHttpFail(int code) {
    return 'HTTP $code, access denied';
  }

  @override
  String diagnosticError(Object detail) {
    return 'Check failed: $detail';
  }

  @override
  String diagnosticCertificateOk(Object issuer) {
    return 'Certificate valid, issued by $issuer';
  }

  @override
  String get diagnosticCertificateNone =>
      'No certificate information available';

  @override
  String diagnosticSiteOk(Object url) {
    return 'Page structure looks correct: $url';
  }

  @override
  String diagnosticSiteFail(int code) {
    return 'HTTP $code, the site is unavailable';
  }

  @override
  String get diagnosticSiteStructure =>
      'Unexpected page structure; the mirror may be dead or the site was redesigned';

  @override
  String diagnosticLoginSaved(Object name) {
    return 'Saved account: $name';
  }

  @override
  String get diagnosticLoginSkipped =>
      'Not signed in, skipping the login check';

  @override
  String get suggestionLabel => 'Suggestion';

  @override
  String get suggestionCloudflare =>
      'The server rejected the request; this is usually a Cloudflare challenge or a region restriction — try another network or mirror address';

  @override
  String get suggestionCloudflareBlocked =>
      'Cloudflare has blocked this network\'s outbound IP and no longer offers a challenge page. Switch networks (a home connection usually works; datacenter/proxy IPs are often blocked) or turn off your proxy and retry';

  @override
  String get suggestionDns =>
      'System DNS may be poisoned; enable \"Use Built-in Hosts\" or switch to DNS over HTTPS';

  @override
  String get suggestionTimeout =>
      'The server is too slow or unreachable; check your network and retry';

  @override
  String get suggestionSite =>
      'The site responded abnormally; try another mirror address';

  @override
  String addressLatencyPreferred(Object address, int ms) {
    return 'Preferred: $address ($ms ms)';
  }

  @override
  String get proxy => 'Proxy';

  @override
  String get proxyDescription =>
      'Follow the system proxy, connect directly, or use a custom address; built-in hosts and DoH only apply when not using a proxy';

  @override
  String get proxySystem => 'Follow system';

  @override
  String get proxyDirect => 'No proxy (direct)';

  @override
  String get proxyCustom => 'Custom proxy';

  @override
  String get proxyCustomAddress => 'Proxy address';

  @override
  String get proxyCustomAddressHint => 'e.g. 127.0.0.1:7897 (http:// optional)';

  @override
  String get proxyDirectOnlyHint =>
      'A proxy is in use, so built-in hosts have no effect';

  @override
  String get proxyAddressEmpty => 'Enter a proxy address';

  @override
  String get proxyAddressMissingPort =>
      'The address needs a port, e.g. 127.0.0.1:7897';

  @override
  String get proxyAddressUnsupportedScheme =>
      'Only http:// and https:// are supported, e.g. http://127.0.0.1:7897';

  @override
  String get proxyAddressSocksUnsupported =>
      'Neither the player nor the web component supports SOCKS proxies; use the HTTP mixed port provided by your proxy tool instead (usually 7897)';

  @override
  String proxyCurrent(String value) {
    return 'Active: $value';
  }

  @override
  String get proxyCurrentDirect => 'Active: direct connection';

  @override
  String get proxyPlayerCredentialsHint =>
      'This address carries credentials: browser requests will use them, but the video player does not support authenticated proxies';

  @override
  String get doh => 'DNS over HTTPS';

  @override
  String get useDoh => 'Use DNS over HTTPS';

  @override
  String get dohSettings => 'DNS over HTTPS Settings';

  @override
  String get dohDisabled => 'Disabled';

  @override
  String get dohPreset => 'Provider';

  @override
  String get dohCustomUrl => 'Custom DoH URL';

  @override
  String get dohBootstrapIps => 'Bootstrap IP Addresses';

  @override
  String get dohBootstrapIpsDescription =>
      'Separated by comma, space, or newline';

  @override
  String get dohTimeoutSeconds => 'Timeout (seconds)';

  @override
  String get dohTimeoutSecondsDescription => 'Range from 1 to 60 seconds';

  @override
  String get customMirrorSite => 'Custom Mirror Site';

  @override
  String get customMirrorSiteHint =>
      'Enter a mirror site with the same structure as the main site that opens its homepage directly, e.g. https://www.example.com/enter; the homepage is requested exactly as entered';

  @override
  String get siteUnreachableHint =>
      'Cannot reach the main site. The current proxy setting may not be working.';

  @override
  String get siteUnreachableAction => 'Open network settings';

  @override
  String get siteUnreachableTitle => 'Cannot reach the site';

  @override
  String get siteBlockedTitle => 'Site verification required';

  @override
  String siteBlockedDialog(Object error) {
    return 'The site is behind a security challenge ($error). Your network itself is fine — reconnecting retries the challenge, or try a different network exit.';
  }

  @override
  String siteUnreachableDialog(Object error) {
    return 'The site cannot be reached with the current network settings ($error). Reconnect, or check your proxy and mirror settings.';
  }

  @override
  String get enableCustomMirrorSite => 'Enable custom mirror site';

  @override
  String get customMirrorSiteInvalid =>
      'Enter a valid HTTPS URL that opens the homepage directly, e.g. https://www.example.com/enter';

  @override
  String get customMirrorApiPathMode => 'Other API Path';

  @override
  String get customMirrorPathFollowHome => 'Follow Home Directory';

  @override
  String get customMirrorPathFollowHomeSummary =>
      'e.g. https://www.example.com/enter/search';

  @override
  String get customMirrorPathRoot => 'Use Root Domain';

  @override
  String get customMirrorPathRootSummary =>
      'e.g. https://www.example.com/search. The homepage always uses the URL entered above';

  @override
  String get testConnection => 'Test Connection';

  @override
  String customMirrorTestSuccess(Object homeUrl, Object apiBase) {
    return 'Test succeeded\nHomepage: $homeUrl\nOther API base: $apiBase';
  }

  @override
  String customMirrorTestJavSuccess(Object source, Object base, int count) {
    return 'Test succeeded: recognized as $source\nRequest base: $base\nParsed $count items';
  }

  @override
  String customMirrorTestPartialSuccess(Object apiBase, int statusCode) {
    return 'Homepage test succeeded, but other API test failed\nOther API base: $apiBase\nReason: HTTP $statusCode';
  }

  @override
  String customMirrorTestFailed(Object error) {
    return 'Test failed: $error';
  }

  @override
  String customMirrorTestFailedHttp(int statusCode, Object url) {
    return 'Test failed: HTTP $statusCode\nHomepage: $url';
  }

  @override
  String get customMirrorTestParseFailed =>
      'Connected, but failed to parse the homepage structure';

  @override
  String get customMirrorTestChallenge =>
      'The site is protected by Cloudflare and may not be usable';

  @override
  String get custom => 'Custom';

  @override
  String get cloudflareVerification => 'Cloudflare Verification';

  @override
  String get cloudflareVerificationDescription =>
      'Complete verification when visiting protected pages';

  @override
  String get autoCheckUpdates => 'Auto-check for updates';

  @override
  String get useUpdateMirror => 'Automatically use update mirrors';

  @override
  String get useUpdateMirrorDescription =>
      'Prefer update mirrors (much faster than GitHub direct), falling back to direct only if every mirror fails';

  @override
  String get checkUpdates => 'Check for Updates';

  @override
  String get application => 'App';

  @override
  String get applicationSettings => 'Application';

  @override
  String get applicationSettingsDescription => 'Modify app-related settings';

  @override
  String get other => 'Other';

  @override
  String get keyframeManagement => 'Key H-Frame Management';

  @override
  String get about => 'About';

  @override
  String get aboutDescription => 'Version and open-source info';

  @override
  String get explore => 'Explore';

  @override
  String get library => 'Library';

  @override
  String get cache => 'Cache';

  @override
  String get storage => 'Storage';

  @override
  String get clearCache => 'Clear cache';

  @override
  String get clearCacheDescription =>
      'Clears cached cover images and list metadata. Downloads and watch history are kept.';

  @override
  String cacheUsage(String size) {
    return 'Currently using $size';
  }

  @override
  String cacheCleared(String size) {
    return 'Cleared $size';
  }

  @override
  String get more => 'See More';

  @override
  String get logs => 'Logs';

  @override
  String get logsDescription =>
      'Records what the app does and what fails; export them when reporting a problem';

  @override
  String logsUsage(String size, int count) {
    return '$size in $count files';
  }

  @override
  String get logFiles => 'Log files';

  @override
  String get exportLogs => 'Export logs';

  @override
  String get copyAllLogs => 'Copy all logs';

  @override
  String get copiedAllLogs => 'All logs copied';

  @override
  String get openLogsFolder => 'Open logs folder';

  @override
  String get clearLogs => 'Clear logs';

  @override
  String get clearLogsDescription =>
      'Delete every log file; settings and downloads are not affected';

  @override
  String get logsExported => 'Logs exported';

  @override
  String get logsCleared => 'Logs cleared';

  @override
  String get noLogsToExport => 'No logs to export yet';

  @override
  String get logsFolderUnavailable =>
      'Could not open the logs folder; the path is shown in settings';

  @override
  String get previousPage => 'Previous page';

  @override
  String get nextPage => 'Next page';

  @override
  String get featured => 'Featured';

  @override
  String get retry => 'Retry';

  @override
  String get videoSourceUnavailable => 'No playable video source';

  @override
  String get videoPlaybackFailed => 'Failed to load video';

  @override
  String get completeCloudflareVerification =>
      'Complete Cloudflare Verification';

  @override
  String get searchHint => 'Search videos, authors, tags…';

  @override
  String get noSearchResults => 'No matching videos found';

  @override
  String get javSourceSearchHint =>
      'This AV source supports keyword search only — please type a keyword';

  @override
  String get recommendedVideos => 'Recommended';

  @override
  String category(Object value) {
    return 'Category: $value';
  }

  @override
  String sort(Object value) {
    return 'Sort: $value';
  }

  @override
  String releaseDate(Object value) {
    return 'Release date: $value';
  }

  @override
  String get releaseDateTitle => 'Release Date';

  @override
  String duration(Object value) {
    return 'Duration: $value';
  }

  @override
  String get searchAuthors => 'Search Authors';

  @override
  String tagsSelected(int count) {
    return 'Tags: $count selected';
  }

  @override
  String get broadMatch => 'Broad Match';

  @override
  String get broadMatchDescription =>
      'Matches any of the selected tags; more results but lower precision.';

  @override
  String get tagVideoAttributes => 'Video Attributes';

  @override
  String get tagRelationships => 'Relationships';

  @override
  String get tagCharacterSettings => 'Character Settings';

  @override
  String get tagAppearance => 'Appearance';

  @override
  String get tagSettings => 'Scenes & Places';

  @override
  String get tagStory => 'Story';

  @override
  String get tagPositions => 'Positions';

  @override
  String get dateRange => 'Date Range';

  @override
  String get specificYearMonth => 'Specific Year & Month';

  @override
  String get year => 'Year';

  @override
  String get month => 'Month';

  @override
  String get allYears => 'All Years';

  @override
  String get allMonths => 'All Months';

  @override
  String get apply => 'Apply';

  @override
  String get clear => 'Clear';

  @override
  String get all => 'All';

  @override
  String get defaultValue => 'Default';

  @override
  String get comments => 'Comments';

  @override
  String get reload => 'Reload';

  @override
  String get noComments => 'No comments yet';

  @override
  String get previews => 'Season Previews';

  @override
  String get previewSource => 'Previews source';

  @override
  String get previewSourceAuto => 'Automatic';

  @override
  String get previewSourceDefault => 'Default site';

  @override
  String get previewSourceGetchu => 'Getchu';

  @override
  String get previewSourceAutoDescription =>
      'Fall back to Getchu when the default site has no previews';

  @override
  String get previewSourceDefaultDescription =>
      'Only use the default site previews';

  @override
  String get previewSourceGetchuDescription => 'Only use the Getchu previews';

  @override
  String get previewSourceSwitched =>
      'Default site previews are unavailable, switched to Getchu';

  @override
  String get previewSwitchingSource => 'Switching to the Getchu preview source';

  @override
  String get previewSwitchingSourceDetail =>
      'The default site returned no preview table, so Getchu is being used instead. This can take a few seconds.';

  @override
  String get previewNoItems =>
      'The default site returned no preview entries for this month';

  @override
  String get getchuPreviews => 'Getchu Season Previews';

  @override
  String getchuPreviewMonth(Object month) {
    return 'Getchu $month Release Schedule';
  }

  @override
  String get getchuPreviewUnavailable =>
      'Getchu season previews are unavailable';

  @override
  String get noGetchuPreviews => 'No Getchu season previews this month';

  @override
  String get getchuPreviewDetail => 'Getchu Preview Details';

  @override
  String get openGetchu => 'Open Getchu';

  @override
  String get playTrailer => 'Play trailer';

  @override
  String trailerNumber(int number) {
    return 'Trailer $number';
  }

  @override
  String get productIntroduction => 'Product Introduction';

  @override
  String get story => 'Story';

  @override
  String get staff => 'Staff';

  @override
  String get getchuSeries => 'Series Products';

  @override
  String get getchuNotYetReleased => 'Not yet released';

  @override
  String get overview => 'Overview';

  @override
  String get trailers => 'Trailers';

  @override
  String get gallery => 'Gallery';

  @override
  String get basicInfo => 'Details';

  @override
  String get startWatching => 'Start Watching';

  @override
  String totalEpisodeCount(int count) {
    return '$count episodes in total';
  }

  @override
  String get searchEpisodes => 'Search episodes';

  @override
  String get noMatchingEpisodes => 'No matching episodes';

  @override
  String get rating => 'Rating';

  @override
  String get views => 'Views';

  @override
  String get commentCount => 'Comments';

  @override
  String get durationLabel => 'Duration';

  @override
  String get categoryLabel => 'Category';

  @override
  String get noInfo => 'No details available';

  @override
  String get priceLabel => 'Price';

  @override
  String get releaseDateLabel => 'Release';

  @override
  String seriesItemCount(int count) {
    return '$count items';
  }

  @override
  String imageCount(int count) {
    return '$count images';
  }

  @override
  String previewMonth(Object month) {
    return '$month Release Schedule';
  }

  @override
  String get previousMonth => 'Previous Month';

  @override
  String get nextMonth => 'Next Month';

  @override
  String get previewUnavailable => 'Season previews unavailable this month';

  @override
  String get previewUnavailableDescription =>
      'You can reload, or view previews from earlier months.';

  @override
  String get noPreviews => 'No season previews this month';

  @override
  String get noPreviewsDescription =>
      'Previews will appear here once released. You can also browse earlier months.';

  @override
  String get watchVideo => 'Watch Video';

  @override
  String previewImages(int count) {
    return 'Preview Images ($count)';
  }

  @override
  String get statistics => 'Statistics';

  @override
  String watchDuration(Object duration) {
    return 'Watch time  $duration';
  }

  @override
  String get noWatchHistory => 'No watch history';

  @override
  String hoursMinutes(Object hours, Object minutes) {
    return '${hours}h ${minutes}m';
  }

  @override
  String minutes(Object value) {
    return '$value min';
  }

  @override
  String seconds(Object value) {
    return '$value sec';
  }

  @override
  String get myLibrary => 'My Library';

  @override
  String get watchLater => 'Watch Later';

  @override
  String get favoriteVideos => 'Favorite Videos';

  @override
  String get subscriptions => 'Subscriptions';

  @override
  String get noWatchLater => 'No watch-later videos';

  @override
  String get noFavoriteVideos => 'No favorite videos';

  @override
  String get noSubscriptionVideos => 'No subscription videos';

  @override
  String selectedItems(int count) {
    return '$count selected';
  }

  @override
  String get select => 'Select';

  @override
  String get deleteSelectedCache => 'Delete Selected Cache';

  @override
  String deleteSelectedCacheConfirmation(int count) {
    return 'Delete $count selected caches? The local files will be deleted too.';
  }

  @override
  String cacheSummary(int count, String size) {
    return '$count videos · $size';
  }

  @override
  String get groups => 'Groups';

  @override
  String get groupSettings => 'Group settings';

  @override
  String get emptyCacheHint => 'Downloaded videos will appear here';

  @override
  String get unpin => 'Unpin';

  @override
  String get createGroup => 'Create Group';

  @override
  String get noCache => 'No cache';

  @override
  String get cachedVideos => 'Downloaded';

  @override
  String get activeDownloads => 'Downloading';

  @override
  String get cacheEmptyActive => 'Nothing is downloading';

  @override
  String get goToDetail => 'Go to details';

  @override
  String get startCache => 'Start download';

  @override
  String folderContents(int count) {
    return '$count items';
  }

  @override
  String get mainEpisodes => 'Main';

  @override
  String folderSize(Object size) {
    return 'Total $size';
  }

  @override
  String get taskSort => 'Sort';

  @override
  String get sortByDefault => 'Default order';

  @override
  String get sortByRecent => 'Newest first';

  @override
  String get sortByName => 'By name';

  @override
  String get sortBySize => 'By size';

  @override
  String get moreActions => 'More';

  @override
  String get noGrouping => 'No group';

  @override
  String get startAll => 'Start all';

  @override
  String get pauseAll => 'Pause all';

  @override
  String get deleteAll => 'Delete all';

  @override
  String get pause => 'Pause';

  @override
  String get resume => 'Resume';

  @override
  String get paused => 'Paused';

  @override
  String get switchToGrid => 'Grid view';

  @override
  String get switchToList => 'List view';

  @override
  String get openFolder => 'Open';

  @override
  String get backToCache => 'All downloads';

  @override
  String get selectQuality => 'Current quality';

  @override
  String get myDownloads => 'My downloads';

  @override
  String downloadCountButton(int count) {
    return 'Download ($count)';
  }

  @override
  String get localVideoMissing =>
      'Local video file not found. Delete this cache and re-download.';

  @override
  String get deleteCache => 'Delete Cache';

  @override
  String deleteCacheConfirmation(Object title) {
    return 'Delete the local cache for \"$title\"?';
  }

  @override
  String deleteGroupTitle(Object name) {
    return 'Delete \"$name\"';
  }

  @override
  String get moveGroupCacheToDefault =>
      'Caches in this group will move to the default group.';

  @override
  String get groupName => 'Group Name';

  @override
  String get confirm => 'Confirm';

  @override
  String get confirmExitTitle => 'Exit app?';

  @override
  String get queued => 'Queued';

  @override
  String get downloading => 'Downloading';

  @override
  String get completed => 'Completed';

  @override
  String get failed => 'Failed';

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
    return '$title Comments';
  }

  @override
  String date(int year, int month, int day) {
    return '$month/$day/$year';
  }

  @override
  String get thirdPartyClient => 'Third-party Hanime1 client';

  @override
  String get version => 'Version';

  @override
  String get dataSource => 'Data Source';

  @override
  String get dataSourceDescription =>
      'Public page content from the Hanime1 website';

  @override
  String get githubRepository => 'GitHub Repository';

  @override
  String get reportIssue => 'Report an Issue';

  @override
  String get submitGitHubIssue => 'Submit a GitHub Issue';

  @override
  String get openSourceLicense => 'Open Source License';

  @override
  String get verificationComplete => 'Verification Complete';

  @override
  String get play => 'Play';

  @override
  String get exitFullscreen => 'Exit Fullscreen';

  @override
  String get fullscreenPlayback => 'Fullscreen Playback';

  @override
  String get pauseBeforeAddingKeyframe =>
      'Pause the video before adding a key H-frame';

  @override
  String get addKeyframe => 'Add Key H-Frame';

  @override
  String addKeyframeConfirmation(int position) {
    return 'Add the current paused position as a key H-frame?\n\nCurrent time: $position ms\nAdjacent keyframes must be at least 10 seconds apart.';
  }

  @override
  String get add => 'Add';

  @override
  String get keyframeAdded => 'Key H-frame added';

  @override
  String get keyframeTooClose =>
      'Less than 10 seconds from an existing keyframe';

  @override
  String get longPressAddKeyframe => 'Long press to add a key H-frame';

  @override
  String get keyframes => 'Key H-Frames';

  @override
  String get deleteCurrentVideoKeyframes =>
      'Delete all key H-frames for the current video';

  @override
  String get deleteCurrentVideoKeyframesConfirmation =>
      'Delete all key H-frames for the current video?';

  @override
  String get editKeyframe => 'Edit Key H-Frame';

  @override
  String keyframeCountdown(Object seconds) {
    return 'Key H-frame in $seconds seconds';
  }

  @override
  String get episodeList => 'Episode List';

  @override
  String get seriesVideos => 'Series Videos';

  @override
  String get relatedVideos => 'Related Videos';

  @override
  String get studio => 'Studio';

  @override
  String get subscribed => 'Subscribed';

  @override
  String get subscribe => 'Subscribe';

  @override
  String get favorite => 'Favorite';

  @override
  String get download => 'Download';

  @override
  String get share => 'Share';

  @override
  String get selectDownloadQuality => 'Select Download Quality';

  @override
  String get startDownload => 'Start Download';

  @override
  String get downloadQualitySection => 'Quality';

  @override
  String get downloadEpisodesSection => 'Episodes';

  @override
  String get downloadGroupSection => 'Group';

  @override
  String downloadEpisodeCount(int count) {
    return '$count episodes';
  }

  @override
  String get downloadSelectAllEpisodes => 'Select all';

  @override
  String get downloadClearEpisodes => 'Clear';

  @override
  String get downloadCurrentOnly => 'Current episode only';

  @override
  String downloadPartialFailed(int count) {
    return '$count episodes could not be prepared';
  }

  @override
  String get downloadNothingSelected => 'Select at least one episode';

  @override
  String get addedToDownloadQueue => 'Added to download queue';

  @override
  String get downloadHandedToMainWindow =>
      'Handed to the main window — progress shows under Cache';

  @override
  String get collapse => 'Collapse';

  @override
  String get collapseSidebar => 'Collapse sidebar';

  @override
  String get expandSidebar => 'Expand sidebar';

  @override
  String get expand => 'Expand';

  @override
  String get description => 'Description';

  @override
  String get commentsLoadFailed => 'Failed to load comments';

  @override
  String keyframeCount(int count) {
    return '$count keyframes';
  }

  @override
  String get themeMode => 'Theme Mode';

  @override
  String get followSystem => 'Follow System';

  @override
  String get light => 'Light';

  @override
  String get dark => 'Dark';

  @override
  String get themeColor => 'Theme Color';

  @override
  String get rose => 'Rose';

  @override
  String get blue => 'Blue';

  @override
  String get teal => 'Teal';

  @override
  String get amber => 'Amber';

  @override
  String get forestGreen => 'Forest Green';

  @override
  String get orange => 'Orange';

  @override
  String get indigo => 'Indigo';

  @override
  String get pink => 'Pink';

  @override
  String get purple => 'Purple';

  @override
  String get keyframeSettingsDescription =>
      'Manage the toggle and per-video key H-frames';

  @override
  String get latestVersion => 'You\'re up to date';

  @override
  String newVersionAvailable(Object version) {
    return 'New version $version available';
  }

  @override
  String get newVersionReleased => 'A new version has been released.';

  @override
  String get updateManualHint =>
      'Automatic verification is unavailable. Open the release page to download the update manually.';

  @override
  String get updateOpenRelease => 'Open release page';

  @override
  String get updateOpeningRelease => 'Opening...';

  @override
  String get updateRetryOpen => 'Retry opening';

  @override
  String get updateStartError =>
      'Could not start the updater. Retry or download the installer from the release page.';

  @override
  String get updateRecovery =>
      'The previous update did not finish. Check for updates again in Settings → About.';

  @override
  String get updateTimedOut =>
      'The installer timed out. Check that it has exited before retrying.';

  @override
  String get later => 'Later';

  @override
  String get updateNow => 'Update Now';

  @override
  String get noInstallableApk => 'No installable APK for this version';

  @override
  String get checksumInfo => 'Checksums';

  @override
  String get openLinkFailed => 'Could not open the link';

  @override
  String get updateIncomplete => 'Update Incomplete';

  @override
  String get downloadingUpdate => 'Downloading Update';

  @override
  String get connecting => 'Connecting...';

  @override
  String updateFailed(Object error) {
    return 'Update failed: $error';
  }

  @override
  String get close => 'Close';

  @override
  String get networkErrorTitle => 'Page failed to load';

  @override
  String get networkUnreachableTitle => 'Cannot reach this site';

  @override
  String networkUnreachableDetail(String host, int attempts) {
    return 'None of the $attempts candidate addresses for $host responded';
  }

  @override
  String get networkUnreachableSuggestion =>
      'The route to this site is blocked. Switching to a proxy or another site address in Network settings usually fixes it.';

  @override
  String get openNetworkSettings => 'Network settings';

  @override
  String get loginLoadFailedHint =>
      'The login page cannot reach the site. If the proxy mode is set to \"No proxy\", this site usually cannot be opened directly. Enable a proxy or switch the site address in Settings → Network, then retry.';

  @override
  String get monetColors => 'Monet Colors';

  @override
  String get monetColorsDescription => 'Use dynamic system wallpaper colors';

  @override
  String get downloadSettings => 'Download Settings';

  @override
  String get downloadSettingsDescription =>
      'Speed and concurrent download limits';

  @override
  String get downloadSpeedLimit => 'Download Speed Limit';

  @override
  String get unlimited => 'Unlimited';

  @override
  String get concurrentDownloads => 'Concurrent Download Limit';

  @override
  String concurrentDownloadsDescription(int count) {
    return 'Download $count videos at the same time';
  }

  @override
  String get autoGroupDownloads => 'Auto-create series groups';

  @override
  String get autoGroupDownloadsDescription =>
      'Put a new download into a group named after the video';

  @override
  String get groupNameFromSeries => 'Name groups after the series';

  @override
  String get groupNameFromSeriesUnavailable =>
      'No series name detected in this title';

  @override
  String get groupNameTraditional => 'Use Traditional Chinese group names';

  @override
  String willUseExistingGroup(String name) {
    return 'Will use existing group \"$name\"';
  }

  @override
  String willCreateNewGroup(String name) {
    return 'Will create new group \"$name\"';
  }

  @override
  String get downloadPath => 'Download Path';

  @override
  String get defaultDownloadPath =>
      '/storage/emulated/0/Android/data/com.liar.han1meplus/files/Download/';

  @override
  String get exportDownloads => 'Export Downloads';

  @override
  String get exportDownloadsDescription =>
      'Export all downloaded items from the private download directory to a custom directory';

  @override
  String get exportCompleted => 'Downloads exported';

  @override
  String get amoledMode => 'AMOLED Mode';

  @override
  String get amoledModeDescription => 'Use pure black background in dark theme';

  @override
  String get textSize => 'Text Size';

  @override
  String get textSizePreview => 'What is the meaning of life?';

  @override
  String get preview => 'Preview';

  @override
  String get watchHistory => 'Watch History';

  @override
  String get playlists => 'Playlists';

  @override
  String get noPlaylists => 'No playlists';

  @override
  String get deletePlaylist => 'Delete Playlist';

  @override
  String deletePlaylistConfirmation(Object title) {
    return 'Delete \"$title\"?';
  }

  @override
  String videoCount(int count) {
    return '$count videos';
  }

  @override
  String loadFailed(Object error) {
    return 'Failed to load: $error';
  }

  @override
  String get playlistEmpty => 'Playlist is empty';

  @override
  String get writeComment => 'Write a Comment';

  @override
  String get commentHint => 'Enter your comment';

  @override
  String get latest => 'Latest';

  @override
  String get popular => 'Popular';

  @override
  String get oldest => 'Oldest';

  @override
  String playlistCreatedBy(Object name) {
    return 'Created by $name';
  }

  @override
  String playlistStats(int count, int views) {
    return 'Playlist • $count videos • $views views';
  }

  @override
  String get playAll => 'Play All';

  @override
  String get earliest => 'Earliest';

  @override
  String get mostReplies => 'Most Replies';

  @override
  String get mostLikes => 'Most Liked';

  @override
  String get mostDislikes => 'Most Disliked';

  @override
  String get viewReplies => 'View Replies';

  @override
  String viewRepliesCount(int count) {
    return 'View Replies ($count)';
  }

  @override
  String get reply => 'Reply';

  @override
  String get replyComment => 'Reply to Comment';

  @override
  String get send => 'Send';

  @override
  String get addToPlaylist => 'Add to Playlist';

  @override
  String get newPlaylist => 'New Playlist';

  @override
  String get name => 'Name';

  @override
  String get create => 'Create';

  @override
  String get account => 'Account';

  @override
  String get logout => 'Log Out';

  @override
  String get logoutConfirmation => 'Log out of the current account?';

  @override
  String get accountProfile => 'Account Profile';

  @override
  String get signedIn => 'Signed In';

  @override
  String get signedOut => 'Signed Out';

  @override
  String accountSummary(
    Object id,
    int subscriberCount,
    int videoCount,
    Object joined,
  ) {
    return '@$id\n$subscriberCount subscribers · $videoCount videos\n$joined';
  }

  @override
  String subscriberVideoCount(int subscriberCount, int videoCount) {
    return '$subscriberCount subscribers · $videoCount videos';
  }

  @override
  String joinedDate(Object date) {
    return 'Joined $date';
  }

  @override
  String get mine => 'Profile';

  @override
  String get watchStats => 'Watch Stats';

  @override
  String get last30Days => 'Last 30 days';

  @override
  String get unitVideos => 'videos';

  @override
  String get topRating => 'Highest rating';

  @override
  String get noRatingYet => 'No ratings yet';

  @override
  String get recentWatch => 'Recently Watched';

  @override
  String totalRecordCount(int count) {
    return '$count in total';
  }

  @override
  String get viewAll => 'All';

  @override
  String get followUpdates => 'Following Updates';

  @override
  String get watched => 'Watched';

  @override
  String get followed => 'Following';

  @override
  String get noFollowedArtists => 'Not following any artist yet';

  @override
  String get downloadManage => 'Download Manager';

  @override
  String get justNow => 'Just now';

  @override
  String minutesAgo(int count) {
    return '$count minutes ago';
  }

  @override
  String hoursAgo(int count) {
    return '$count hours ago';
  }

  @override
  String daysAgo(int count) {
    return '$count days ago';
  }

  @override
  String get tapToLogin => 'Tap to Log In';

  @override
  String get editProfile => 'Edit Profile';

  @override
  String get changePassword => 'Change Password';

  @override
  String get username => 'Username';

  @override
  String get email => 'Email';

  @override
  String get saveProfile => 'Save Profile';

  @override
  String get oldPassword => 'Old Password';

  @override
  String get newPassword => 'New Password';

  @override
  String get confirmNewPassword => 'Confirm New Password';

  @override
  String get login => 'Log In';

  @override
  String get loginSubtitle =>
      'Sign in with your site account to sync favorites and watch history';

  @override
  String get loginPrivacyHint =>
      'Login information is stored only on this device';

  @override
  String get loginWebHint =>
      'Below is the site\'s sign-in page. You return automatically once you are signed in.';

  @override
  String get loginHeroTagline => 'Discover · Track · Manage';

  @override
  String get loginSaveNow => 'I\'m signed in — save and go back';

  @override
  String get loginNotDetected =>
      'Sign-in wasn\'t detected yet. Finish signing in on the site page first, then try again.';

  @override
  String get loginOpening => 'Opening the site\'s sign-in page…';

  @override
  String get loginEmailLabel => 'Email';

  @override
  String get loginEmailHint => 'name@example.com';

  @override
  String get loginPasswordLabel => 'Password';

  @override
  String get loginShowPassword => 'Show password';

  @override
  String get loginHidePassword => 'Hide password';

  @override
  String get loginWrongCredentials =>
      'That email and password do not match. Check them and try again.';

  @override
  String get loginCaptchaRequired =>
      'The site asks for a human check first. Please sign in on the site page.';

  @override
  String get loginBlocked =>
      'The site protection blocked the request. Please sign in on the site page or try again later.';

  @override
  String get loginFailed =>
      'Sign-in did not go through. Please try again later.';

  @override
  String get loginUseSitePage => 'Sign in on the site page';

  @override
  String get loginEmptyEmail => 'Enter your email';

  @override
  String get loginEmptyPassword => 'Enter your password';

  @override
  String get loginCaptchaLabel => 'Human check';

  @override
  String get loginCaptchaLoading => 'Loading human check…';

  @override
  String get loginCaptchaFailed =>
      'The human check failed to load. Retry, or sign in on the site page.';

  @override
  String get loginCaptchaPending => 'Please tick the human check below first.';

  @override
  String get loginCaptchaNotNeeded =>
      'Already signed in on the site — no check needed.';

  @override
  String get finishLogin => 'Finish Log In';

  @override
  String get playbackSettings => 'Playback Settings';

  @override
  String get playbackSettingsDescription =>
      'Playback speed, long-press speed, and control display time';

  @override
  String get defaultPlaybackSpeed => 'Default Playback Speed';

  @override
  String get longPressPlaybackSpeed => 'Default Long-press Speed';

  @override
  String get playerControlsTimeout => 'Player Controls Auto-Hide';

  @override
  String get playerControlsTimeoutDescription =>
      'Automatically hide player controls when idle';

  @override
  String get privacySettings => 'Privacy Settings';

  @override
  String get appLock => 'App Lock';

  @override
  String get appLockDescription =>
      'When enabled, screen-lock verification is required to enter the app';

  @override
  String get emergencyExit => 'Emergency Exit';

  @override
  String get emergencyExitDescription =>
      'When enabled, pressing volume up three times stops playback and returns to the home screen';

  @override
  String get hideFromRecents => 'Hide from Recents';

  @override
  String get hideFromRecentsDescription =>
      'Hide the app from the recents screen when in the background';

  @override
  String get commentSettings => 'Comments';

  @override
  String get commentSettingsTitle => 'Comment Settings';

  @override
  String get enableComments => 'Enable Comments';

  @override
  String get commentsDisabled => 'Comments are disabled';

  @override
  String get commentKeywordFilter => 'Keyword Filter';

  @override
  String get commentKeywordFilterDescription =>
      'Comments containing a keyword will be hidden';

  @override
  String get keyword => 'Keyword';

  @override
  String get deepLinkSettings => 'Deep Link Settings';

  @override
  String get deepLinkSettingsDescription =>
      'Jump into this app quickly after opening related web pages';

  @override
  String get openAppLinkSettings => 'Manage Web Links';

  @override
  String get openAppLinkSettingsDescription =>
      'Allow Han1meWinPlus to open supported links in system settings';

  @override
  String get playbackSpeed => 'Playback Speed';

  @override
  String get lockControls => 'Lock Controls';

  @override
  String get unlockControls => 'Unlock Controls';

  @override
  String get brightness => 'Brightness';

  @override
  String get volume => 'Volume';

  @override
  String get comicMode => 'Comic Mode';

  @override
  String get compactSearchCards => 'Use New Cards for Some Categories';

  @override
  String get compactSearchCardsDescription =>
      'When enabled, Hentai and Short Anime categories use compact vertical cards with cover on top and title below';

  @override
  String get expandHomeVideoCards => 'Expand Home Video Cards';

  @override
  String get expandHomeVideoCardsDescription =>
      'When off, each home category shows a row of videos; when on, uses the videos-per-row setting';

  @override
  String get comicModeDescription =>
      'When enabled, home, library, and cache show comic content only';

  @override
  String get comicBrowse => 'Comic Filters';

  @override
  String get trendingComics => 'Trending Comics';

  @override
  String get latestComics => 'Latest Uploads';

  @override
  String get comicSearchUnavailable => 'Comics don\'t support keyword search';

  @override
  String get comicDetails => 'Comic Details';

  @override
  String get read => 'Read';

  @override
  String pageCount(int count) {
    return '$count pages';
  }

  @override
  String get tags => 'Tags';

  @override
  String get chapter => 'Chapters';

  @override
  String get chapterOne => 'Chapter 1';

  @override
  String get addToLibrary => 'Add to Library';

  @override
  String get cacheComicConfirmation => 'Cache the entire comic?';

  @override
  String get info => 'Info';

  @override
  String get noComics => 'No comics';

  @override
  String get pageNumber => 'Page Number';

  @override
  String get readingMode => 'Reading Mode';

  @override
  String get general => 'General';

  @override
  String get leftToRight => 'Single Page (Left to Right)';

  @override
  String get rightToLeft => 'Single Page (Right to Left)';

  @override
  String get topToBottom => 'Single Page (Top to Bottom)';

  @override
  String get scroll => 'Scroll';

  @override
  String get scrollGap => 'Scroll (with gaps)';

  @override
  String get black => 'Black';

  @override
  String get gray => 'Gray';

  @override
  String get white => 'White';

  @override
  String get cacheCategory => 'Cache Category';

  @override
  String get newCategory => 'New Category';

  @override
  String get navigationDrawer => 'Use Navigation Drawer';

  @override
  String get colorScheme => 'Color scheme';

  @override
  String get colorRose => 'Rose';

  @override
  String get colorBlue => 'Blue';

  @override
  String get colorTeal => 'Teal';

  @override
  String get colorAmber => 'Amber';

  @override
  String get colorGreen => 'Green';

  @override
  String get colorOrange => 'Orange';

  @override
  String get colorIndigo => 'Indigo';

  @override
  String get colorPink => 'Pink';

  @override
  String get colorPurple => 'Purple';

  @override
  String get colorWhite => 'White';

  @override
  String get colorCustom => 'Custom';

  @override
  String get colorCompassTitle => 'Theme color compass';

  @override
  String get colorCompassGuide =>
      'Drag the wheel to pick hue and saturation, then adjust brightness. You can also type a hex value.';

  @override
  String get colorHex => 'Hex value';

  @override
  String get colorHexInvalid => 'Enter a 6-digit hex value';

  @override
  String get colorPreview => 'Preview color';

  @override
  String get colorApply => 'Apply color';

  @override
  String get dynamicColor => 'Dynamic color';

  @override
  String get display => 'Display';

  @override
  String get window => 'Window';

  @override
  String get useSystemTitleBar => 'Use system title bar';

  @override
  String get useSystemTitleBarDescription =>
      'Turn off to use the title bar built into the app';

  @override
  String get minimizeToTray => 'Minimize to the system tray on close';

  @override
  String get minimizeToTrayDescription =>
      'The close button keeps the app running in the tray; use the tray menu to show the window or exit';

  @override
  String get localMedia => 'Local media library';

  @override
  String get localMediaDirectory => 'Local media folder';

  @override
  String get localMediaPickDirectory => 'Choose folder';

  @override
  String get localMediaRescan => 'Rescan';

  @override
  String get localMediaHint => 'Pick a folder and scan it for video files';

  @override
  String get localMediaEmpty => 'No videos scanned yet — pick a folder first';

  @override
  String get gpuApi => 'Render backend (gpu-api)';

  @override
  String get gpuApiDescription =>
      'Auto lets the player decide; only Vulkan and D3D11 support compute shaders. Applies from the next playback';

  @override
  String get gpuApiAuto => 'Auto';

  @override
  String get gpuApiVulkan => 'Vulkan';

  @override
  String get gpuApiD3d11 => 'D3D11';

  @override
  String get floatWindow => 'Pop out floating window';

  @override
  String get notifications => 'Desktop notifications';

  @override
  String get notificationsDescription =>
      'Notify when a download finishes or a new version is available';

  @override
  String get downloadComplete => 'Download complete';

  @override
  String get updateAvailable => 'New version available';

  @override
  String get windowBackdrop => 'Window backdrop';

  @override
  String get windowBackdropOff => 'Off (solid colour)';

  @override
  String get windowBackdropMica => 'Mica (Windows 11)';

  @override
  String get windowBackdropAcrylic => 'Acrylic (Windows 10)';

  @override
  String get globalHotkeys => 'Global shortcuts';

  @override
  String get globalHotkeysDescription =>
      'Work even when the window is not focused. Bindings can be customized in Shortcuts';

  @override
  String get settingsHotkeys => 'Shortcuts';

  @override
  String get hotkeyInAppSection => 'In-app shortcuts';

  @override
  String get hotkeyGlobalSection => 'Global shortcuts';

  @override
  String get hotkeyActionPlayPause => 'Play / pause';

  @override
  String get hotkeyActionSeekBackward => 'Rewind 10 seconds';

  @override
  String get hotkeyActionSeekForward => 'Forward 10 seconds';

  @override
  String get hotkeyActionVolumeUp => 'Volume up';

  @override
  String get hotkeyActionVolumeDown => 'Volume down';

  @override
  String get hotkeyActionMute => 'Mute';

  @override
  String get hotkeyActionFullscreen => 'Toggle full screen';

  @override
  String get hotkeyActionExitFullscreen => 'Exit fullscreen';

  @override
  String get hotkeyExitFullscreenFixed => 'Fixed to Esc, not customizable';

  @override
  String get hotkeyActionPreviousEpisode => 'Previous episode';

  @override
  String get hotkeyActionNextEpisode => 'Next episode';

  @override
  String get historyPreviousVideo => 'Previous video';

  @override
  String get historyNextVideo => 'Next video';

  @override
  String get hotkeyActionToggleWindow => 'Show / hide window';

  @override
  String get hotkeyPressKeys => 'Press a new key combo (Esc to cancel)';

  @override
  String hotkeyConflict(Object action) {
    return 'Conflicts with \"$action\"';
  }

  @override
  String get hotkeyNeedModifier =>
      'Global hotkeys require a Ctrl / Alt / Shift modifier';

  @override
  String get hotkeyResetDefaults => 'Reset to defaults';

  @override
  String get hotkeyRegisterFailed =>
      'Some global hotkeys failed to register (possibly taken by other apps)';

  @override
  String get trayShowWindow => 'Show Window';

  @override
  String get trayExit => 'Exit';

  @override
  String get minimizeWindow => 'Minimize';

  @override
  String get maximizeWindow => 'Maximize';

  @override
  String get restoreWindow => 'Restore';

  @override
  String get pinWindow => 'Keep on top';

  @override
  String get unpinWindow => 'Stop keeping on top';

  @override
  String get backToMainWindow => 'Back to main window';

  @override
  String get home => 'Home';

  @override
  String get quality => 'Quality';

  @override
  String get anime4k => 'Anime4K';

  @override
  String get uploader => 'Uploader';

  @override
  String get seekSensitivity => 'Seek Sensitivity';

  @override
  String get seekSensitivityDescription =>
      'Lower it to reduce the jump distance when swiping left or right';

  @override
  String seekSensitivityValue(int value) {
    return '$value%';
  }

  @override
  String get playerSettings => 'Decoder & Renderer';

  @override
  String get playerSettingsDescription =>
      'Decoder, renderer, and advanced libmpv options';

  @override
  String get hardwareDecode => 'Hardware Decode';

  @override
  String get hardwareDecodeDescription =>
      'Use hardware-accelerated video decoding';

  @override
  String get hardwareDecoder => 'Hardware decoder';

  @override
  String get hardwareDecoderDescription =>
      'Only effective when hardware decoding is enabled';

  @override
  String get hardwareDecoderHint =>
      'Unsupported decoders fall back to software decoding';

  @override
  String get projectSection => 'Project';

  @override
  String get openSourceSection => 'Open source';

  @override
  String get sourceCode => 'Source code';

  @override
  String get upstreamProject => 'Source project';

  @override
  String get contributing => 'Contributing';

  @override
  String get acknowledgements => 'Acknowledgements';

  @override
  String get acknowledgementsBody =>
      'This app is based on Han1mePlus. Thanks to the original author and every contributor.\n\nThe interface and playback are powered by Flutter, media_kit (libmpv), Riverpod, go_router and other open-source projects.\n\nThe UI uses the system default font.';

  @override
  String get agplLicense => 'AGPL-3.0 license';

  @override
  String get thirdPartyLicenses => 'Third-party licenses';

  @override
  String get changelog => 'Changelog';

  @override
  String get changelogUnavailable => 'Changelog is unavailable right now';

  @override
  String get openOnGitHub => 'Open on GitHub';

  @override
  String get aboutTitle => 'About';

  @override
  String get updateCheckFailed => 'Update check failed, please try again later';

  @override
  String get javSources => 'AV sources';

  @override
  String get javSourceVerification =>
      'Needs Cloudflare verification in the app';

  @override
  String get javNew => 'New Releases';

  @override
  String get javUncensored => 'Uncensored';

  @override
  String get javSubtitles => 'Chinese Subtitles';

  @override
  String get javHot => 'Hot';

  @override
  String get javTopRated => 'Top Rated';

  @override
  String get javByCategory => 'By Category';

  @override
  String get javAmateur => 'Amateur';

  @override
  String get updateSection => 'Updates';

  @override
  String get decoder => 'Decoder';

  @override
  String get decoderSettings => 'Decoder Settings';

  @override
  String get videoRenderer => 'Video Renderer';

  @override
  String get viewSettings => 'View Settings';

  @override
  String get customParameters => 'Custom Parameters';

  @override
  String get customParametersDescription =>
      'libmpv options applied on top of the defaults';

  @override
  String get customParametersHint => 'One key=value per line, e.g. cache=yes';

  @override
  String get superResolution => 'Super Resolution';

  @override
  String get superResolutionDescription =>
      'Enhance the picture with libmpv shaders or scalers';

  @override
  String get availableOnlyForLibmpv =>
      'Only available when the decoder is libmpv';

  @override
  String get none => 'None';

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
  String get superResolutionOff => 'Off';

  @override
  String get superResolutionOffDescription =>
      'No processing, player default scaler';

  @override
  String get superResolutionEfficiency => 'Anime4K Efficiency';

  @override
  String get superResolutionEfficiencyDescription =>
      'Anime4K lite tier: line enhancement plus upscaling, lower cost';

  @override
  String get superResolutionQuality => 'Anime4K Quality';

  @override
  String get superResolutionQualityDescription =>
      'Anime4K quality tier: line enhancement plus upscaling, heaviest load';

  @override
  String get superResolutionNatural => 'Natural Upscaling (EWA Lanczos)';

  @override
  String get superResolutionNaturalDescription =>
      'No shaders; only swaps the upscaling filter for sharpened EWA Lanczos';

  @override
  String get switchingQuality => 'Switching quality…';

  @override
  String get accountManage => 'Accounts';

  @override
  String get accountManageSubtitleEmpty =>
      'Add or switch accounts for this site';

  @override
  String accountManageSubtitleCount(int count) {
    return '$count account(s) saved for this site';
  }

  @override
  String get removeAccount => 'Remove Account';

  @override
  String get addAccount => 'Add Account';

  @override
  String get defaultCategory => 'Default';

  @override
  String get appLocked => 'App Locked';

  @override
  String get unlocking => 'Unlocking…';

  @override
  String get unlock => 'Unlock';

  @override
  String get recommendationFilters => 'Recommendation Filters';

  @override
  String get filters => 'Filters';

  @override
  String get videoTitleKeywordFilter => 'Video Title Keyword Filter';

  @override
  String get videoTitleKeywordFilterDescription =>
      'Hide videos whose titles contain a keyword';

  @override
  String get minimumVideoDuration => 'Minimum Video Duration';

  @override
  String get minimumVideoViews => 'Minimum Views';

  @override
  String get noFilter => 'No Filter';

  @override
  String get value => 'Value';

  @override
  String get authorFilter => 'Author Filter';

  @override
  String get authorFilterDescription => 'Hide videos by author name or ID';

  @override
  String get author => 'Author';

  @override
  String get videoTagFilter => 'Video Tag Filter';

  @override
  String get videoTagFilterDescription =>
      'Hide videos containing specified tags';

  @override
  String get tag => 'Tag';

  @override
  String get exemptSubscribedAuthors => 'Exempt Subscribed Authors';

  @override
  String get exemptSubscribedAuthorsDescription =>
      'Content from subscribed authors is not filtered';

  @override
  String get applyFiltersToRelated => 'Apply Filters to Related Videos';

  @override
  String get applyFiltersToRelatedDescription =>
      'Filter related videos on the video details page';

  @override
  String get applyFiltersToSearch => 'Apply Filters to Search';

  @override
  String get applyFiltersToSearchDescription =>
      'Filter videos in search results';

  @override
  String get commentUserFilter => 'Comment User Filter';

  @override
  String get commentUserFilterDescription => 'Hide comments by user name or ID';

  @override
  String get incognitoPlayback => 'Incognito Mode';

  @override
  String get incognitoPlaybackDescription => 'Do not retain watch history';

  @override
  String get autoPlayNext => 'Auto Play Next';

  @override
  String get autoPlayNextDescription =>
      'Play the next episode after the current video finishes';

  @override
  String get loopPlayback => 'Loop Playback';

  @override
  String get loopPlaybackDescription =>
      'Restart the current video automatically after it finishes';

  @override
  String get autoPictureInPicture => 'Auto Picture-in-Picture';

  @override
  String get autoPictureInPictureDescription =>
      'Enter picture-in-picture when leaving the app during playback';

  @override
  String get webDavSettings => 'WebDAV Settings';

  @override
  String get webDav => 'WebDAV';

  @override
  String get webDavSync => 'WebDAV Sync';

  @override
  String get watchHistorySync => 'Watch History Sync';

  @override
  String get favoriteSync => 'Favorite Sync';

  @override
  String get webDavConfiguration => 'WebDAV Configuration';

  @override
  String get syncWatchHistoryNow => 'Sync Watch History Now';

  @override
  String get webDavDisabled => 'Enable WebDAV sync first';

  @override
  String get syncQueued => 'Watch history sync is queued';

  @override
  String get webDavUrl => 'WebDAV URL';

  @override
  String get password => 'Password';

  @override
  String get report => 'Report';

  @override
  String get filter => 'Filter';

  @override
  String get reportSubmitted => 'Report submitted';

  @override
  String get castToDevice => 'Cast to Device';

  @override
  String get pictureInPicture => 'Picture-in-Picture';

  @override
  String get videoAspectRatio => 'Video Aspect Ratio';

  @override
  String get aspectAuto => 'Auto';

  @override
  String get aspectCrop => 'Crop to Fill';

  @override
  String get aspectStretch => 'Stretch to Fill';

  @override
  String get aspectFourThree => '4:3';

  @override
  String get searchHistory => 'Search History';

  @override
  String get searchHistoryEmpty => 'No search history';

  @override
  String get searchHistoryAll => 'All';

  @override
  String searchHistoryTags(int count) {
    return '$count tags';
  }

  @override
  String get externalPlayback => 'External Playback';

  @override
  String get addTags => 'Add Tags';

  @override
  String get removeTags => 'Remove Tags';

  @override
  String get cachedDownloads => 'Cached';

  @override
  String get selectAll => 'Select All';

  @override
  String get pin => 'Pin';

  @override
  String get switchGroup => 'Switch Groups';

  @override
  String get pinned => 'Pinned';

  @override
  String get sortOrder => 'Sort Order';

  @override
  String get recentlyUpdated => 'Recently Updated';

  @override
  String get deleteGroup => 'Delete Group';

  @override
  String get deleteGroupDescription =>
      'Permanently delete this group without deleting cached media';

  @override
  String get deleteGroupConfirmation =>
      'Delete this group? It will be gone forever!';

  @override
  String get backupSettings => 'Backup Settings';

  @override
  String get backupSettingsDescription =>
      'Import or export an application data backup';

  @override
  String get exportDataBackup => 'Export Data Backup';

  @override
  String get exportDataBackupDescription =>
      'Export settings, watch history, download groups and video information, key H-frames, and check-in records for device migration.';

  @override
  String get importDataBackup => 'Import Data Backup';

  @override
  String get importDataBackupDescription =>
      'Restore settings, watch history, download groups and video information, key H-frames, and check-in records from a backup file.';

  @override
  String get backupExported => 'Data backup exported';

  @override
  String get backupImported => 'Data backup imported';

  @override
  String get androidPrivateDownloadPath =>
      'Android downloads use the private app directory. Export downloads to save them through SAF.';

  @override
  String get privateDownloadPath =>
      'Mobile downloads use the private app directory. Export downloads to save them to a custom directory.';

  @override
  String get chooseFolder => 'Choose Folder';

  @override
  String get manualCookieLogin => 'Enter Cookies Manually';

  @override
  String get cookies => 'Cookies';

  @override
  String get invalidCookies => 'Enter valid cookies';

  @override
  String get myListSection => 'My Lists';

  @override
  String get videoSection => 'Videos';

  @override
  String get checkIn => 'Check-in';

  @override
  String get checkInToday => 'Today\'s check-ins';

  @override
  String get checkInNotYet => 'No check-ins today yet';

  @override
  String checkInTimes(int count) {
    return 'Checked in $count times';
  }

  @override
  String get checkInNow => 'Check in';

  @override
  String get checkInType => 'Type';

  @override
  String get checkInTypeMasturbation => 'Masturbation';

  @override
  String get checkInTypeWetDream => 'Wet dream';

  @override
  String get checkInTypeSex => 'Sex';

  @override
  String get checkInTypeOral => 'Oral';

  @override
  String get checkInMonthDays => 'Days this month';

  @override
  String get checkInMonthTotal => 'Times this month';

  @override
  String get checkInBestStreak => 'Best streak';

  @override
  String get railPreviews => 'Previews';

  @override
  String get railWatchLater => 'Later';

  @override
  String get railFavorites => 'Liked';

  @override
  String get railPlaylists => 'Lists';

  @override
  String get railSubscriptions => 'Subs';

  @override
  String get railHistory => 'History';

  @override
  String get homeQuickCategories => 'Home Shortcuts';

  @override
  String get homeQuickCategoriesDescription =>
      'Drag a category or use the arrows to reorder home sections.';

  @override
  String get homeQuickCategoriesEmpty =>
      'No shortcuts selected. Home shows all sections in site order.';

  @override
  String homeQuickCategoriesHint(int max) {
    return 'Select a category to add it to Home (up to $max).';
  }

  @override
  String get homeQuickCategoriesAvailable => 'Available';

  @override
  String homeQuickCategoriesFull(int max) {
    return 'All $max slots are full. Select a category to replace a shortcut.';
  }

  @override
  String get homeQuickCategoriesAllAdded => 'All categories added';

  @override
  String get homeQuickCategoriesReset => 'Restore defaults';

  @override
  String get homeQuickCategoriesRemove => 'Remove from Home';

  @override
  String get homeQuickCategoriesNeedsNetwork =>
      'More categories appear when Home loads. You can still reorder your shortcuts.';

  @override
  String get clearSearchHistory => 'Clear';

  @override
  String get searchPopularTags => 'Popular tags';

  @override
  String get searchSortGeneral => 'General';

  @override
  String get searchMoreFilters => 'More filters';

  @override
  String get refresh => 'Refresh';

  @override
  String get backToTop => 'Top';

  @override
  String get dlnaReceiver => 'Cast receiver';

  @override
  String get dlnaReceiverDescription =>
      'Broadcast this PC as a DLNA renderer on the local network so phones can cast to it';

  @override
  String get dlnaReceiverRunning =>
      'Broadcasting on the local network — pick this device from your phone to cast';

  @override
  String get castWaiting => 'Waiting for a phone to cast…';

  @override
  String get castLoading => 'Loading the cast media…';

  @override
  String get castDisconnect => 'Disconnect';

  @override
  String castLoadFailed(Object error) {
    return 'Failed to load the cast media: $error';
  }

  @override
  String get developerMode => 'Developer mode';

  @override
  String get developerModeDescription =>
      'Replace video covers with solid colors and load the player window without playing, for UI and window debugging';

  @override
  String get logsEnvironment => 'Environment';

  @override
  String get logsVersion => 'Version';

  @override
  String get logsSystem => 'System';

  @override
  String get logsEngine => 'Engine';

  @override
  String get logsNetwork => 'Network';

  @override
  String get logsRecent => 'Recent logs';

  @override
  String get logsMore => 'More';

  @override
  String get logsSearch => 'Search messages, modules or time';

  @override
  String get logsWarning => 'Warnings';

  @override
  String get logsError => 'Errors';

  @override
  String get logsTime => 'Time';

  @override
  String get logsSeverity => 'Level';

  @override
  String get logsModule => 'Module';

  @override
  String get logsMessage => 'Message';

  @override
  String get logsPause => 'Pause live updates';

  @override
  String get logsLive => 'Live';

  @override
  String get logsResume => 'Resume updates';

  @override
  String get logsNoMatch => 'No matching logs';

  @override
  String get logsReset => 'Clear filters';

  @override
  String get logsCopyEntry => 'Copy entry';

  @override
  String get logsCopied => 'Log copied';

  @override
  String get logsOnlyMatches => 'Copy filtered logs';

  @override
  String get logsActionFailed => 'Couldn’t complete the log operation';

  @override
  String get logsDetails => 'Log details';

  @override
  String get logsNewestFirst => 'Newest first';

  @override
  String get logsOldestFirst => 'Oldest first';

  @override
  String get logsHidePerf => 'Hide performance logs';

  @override
  String get logsShowPerf => 'Show performance logs';

  @override
  String get logsEmptyHint =>
      'No logs yet. Messages from the running app will appear here.';

  @override
  String get logsBuiltInHostsOn => 'Built-in Hosts on';

  @override
  String get logsBuiltInHostsOff => 'Built-in Hosts off';

  @override
  String get logsLocalData => 'Local data';

  @override
  String get logsFaceCache => 'Face cache';

  @override
  String get logsImageCache => 'Image cache';

  @override
  String logsEntryCount(int value) {
    return '$value entries';
  }

  @override
  String logsFileCount(int value) {
    return '$value files';
  }

  @override
  String get railHen => 'Hentai';

  @override
  String get railShort => 'Shorts';

  @override
  String get comicHome => 'Comic home';

  @override
  String get comicLibrary => 'Comic library';

  @override
  String downloadsCount(int value) {
    return '$value in progress';
  }

  @override
  String get languageSubtitle => 'Language for the interface and content';

  @override
  String get languageSwitchHint =>
      'The interface and content language update immediately after switching.';

  @override
  String get languageEnglishNative => 'English';

  @override
  String get languageSimplifiedNative => 'Simplified Chinese';

  @override
  String get languageTraditionalNative => 'Traditional Chinese';

  @override
  String joinedYearsAgo(int value) {
    return 'Joined $value years ago';
  }

  @override
  String joinedMonthsAgo(int value) {
    return 'Joined $value months ago';
  }

  @override
  String joinedDaysAgo(int value) {
    return 'Joined $value days ago';
  }

  @override
  String joinedHoursAgo(int value) {
    return 'Joined $value hours ago';
  }

  @override
  String joinedMinutesAgo(int value) {
    return 'Joined $value minutes ago';
  }

  @override
  String get continueWatching => 'Continue watching';

  @override
  String get sortGeneral => 'General';

  @override
  String get hotRecommend => 'Trending';

  @override
  String get watchNow => 'Watch';

  @override
  String get moreInfo => 'More info';

  @override
  String countVideos(int value) {
    return '$value titles';
  }

  @override
  String videoIndexLabel(int value) {
    return 'Title $value';
  }

  @override
  String ratingValue(String value) {
    return 'Rated $value';
  }

  @override
  String get newBadgeHen => 'NEW · Hen anime';

  @override
  String get checkInHeaderTitle => 'Check-in';

  @override
  String get checkInHeaderSubtitle => 'Daily check-in · stored locally';

  @override
  String checkInDateLabel(String value) {
    return 'Today · $value';
  }

  @override
  String get checkInMonthSection => 'This month';

  @override
  String get checkInCumulative => 'All time';

  @override
  String get checkInCumulativeHint => 'days · all records';

  @override
  String get checkInCumulativeCount => 'Total check-ins';

  @override
  String get checkInLegend => 'Legend';

  @override
  String get checkInLegendTwice => '2+ check-ins';

  @override
  String get checkInLegendOnce => '1 check-in';

  @override
  String get checkInLegendNone => 'No check-in';

  @override
  String get checkInTypeSection => 'This month by type';

  @override
  String daysCountShort(int value) {
    return '${value}d';
  }

  @override
  String timesCountShort(int value) {
    return '$value×';
  }

  @override
  String get scheduleTitle => 'Airing schedule';

  @override
  String get scheduleEmpty =>
      'Nothing from your list airs this week. Turn on the bell or add anime to your watchlist to see it here.';

  @override
  String get scheduleTimeline => 'Timeline';

  @override
  String get schedulePoster => 'Posters';

  @override
  String scheduleEpisodeCount(int value) {
    return '$value eps';
  }

  @override
  String scheduleNewTitles(int value) {
    return '$value new titles';
  }

  @override
  String get scheduleReserved => 'Upcoming';

  @override
  String get scheduleSearchHint => 'Search by title';

  @override
  String scheduleTotalWorks(int value) {
    return '$value loaded';
  }

  @override
  String get scheduleSortHint => 'Newest first · scroll down to load more';

  @override
  String get previewsUnavailable =>
      'The official schedule is unavailable right now. Use the browser button in the top right.';

  @override
  String previewsBrowserFailed(String value) {
    return 'Could not open the browser. Open this manually: $value';
  }

  @override
  String get previewsOpenInBrowser => 'Open the official schedule in a browser';

  @override
  String get previewsDefaultSourceDown =>
      'The default site\'s schedule is unavailable right now';

  @override
  String get previewsCloudflareBlocked =>
      'Cloudflare blocked this network\'s exit IP';

  @override
  String get previewsCloudflareVerify =>
      'Cloudflare verification is required first';

  @override
  String get comicSortRating => 'Top rated';

  @override
  String get comicSortUpdated => 'Recently updated';

  @override
  String get timeJustNow => 'Just now';

  @override
  String get timeYesterday => 'Yesterday';

  @override
  String timeMinutesAgo(int value) {
    return '$value min ago';
  }

  @override
  String timeHoursAgo(int value) {
    return '$value h ago';
  }

  @override
  String timeDaysAgo(int value) {
    return '$value d ago';
  }

  @override
  String get comicLoadingChapters => 'Loading chapters…';

  @override
  String get comicChapterFailed =>
      'Could not load chapters. Open the details page and try again.';

  @override
  String comicRefreshFailed(String value) {
    return 'Refresh failed: $value';
  }

  @override
  String get comicNoCategoryApi => 'This source has no category API';

  @override
  String get comicCategories => 'Comic categories';

  @override
  String comicCount(int value) {
    return '$value titles';
  }

  @override
  String comicShowingFirstN(int value) {
    return 'showing first $value';
  }

  @override
  String get comicNoMatch => 'No matching comics';

  @override
  String get comicLibraryEmpty =>
      'Nothing saved yet · add comics from the details page or the card\'s top-right corner';

  @override
  String get comicNotStarted => 'Not started';

  @override
  String comicReadToPage(int value) {
    return 'On page $value';
  }

  @override
  String get comicHistoryEmpty =>
      'No reading history yet · open a comic and it will show up here';

  @override
  String get comicChapterUnrecorded => 'No chapter recorded';

  @override
  String comicPageN(int value) {
    return 'Page $value';
  }

  @override
  String comicPageTotal(int value) {
    return '$value pages';
  }

  @override
  String get comicClearHistory => 'Clear reading history';

  @override
  String get comicClearHistoryDescription =>
      'Removes reading history and all progress; saved comics return to \"Not started\". Reader settings are kept.';

  @override
  String get comicNoRecommendations => 'No recommendations';

  @override
  String get comicSortTitle => 'Sort';

  @override
  String get comicAdvancedBrowse => 'Advanced browse';

  @override
  String get comicTabRecommend => 'For you';

  @override
  String get comicTabCategory => 'Categories';

  @override
  String get comicPopular => 'Popular comics';

  @override
  String get comicMyLibrary => 'My library';

  @override
  String get comicReadingHistory => 'Reading history';

  @override
  String get comicSearchHint => 'Search comics, artists, tags…';

  @override
  String get comicSearchAction => 'Search';

  @override
  String get comicNoSourceSelected => 'No source selected';

  @override
  String get comicBadgeLabel => 'Comic';

  @override
  String get comicHeroSubtitle => 'Popular and classic · tap to start reading';

  @override
  String get comicReadAction => 'Read';

  @override
  String get comicDetailAction => 'Details';

  @override
  String get comicLightNovelNotice =>
      'Light novels: MangaDex only indexes manga. AniList / Jikan are unreachable on this network, and the RoyalRoad / NovelFull pages Weebox uses are blocked by Cloudflare, so there is no light-novel source available at the moment.';

  @override
  String comicCountShort(int value) {
    return '$value saved';
  }

  @override
  String get comicViewAll => 'View all';

  @override
  String get clearAll => 'Clear all';

  @override
  String get browseCategories => 'Browse categories';

  @override
  String get browseDescription =>
      'Full catalogue: search by title, or let the filters recommend what to watch.';

  @override
  String get comicSourceLabel => 'Source';

  @override
  String comicSourceCount(int value) {
    return '$value comic sources';
  }

  @override
  String get comicSourceNotLoaded => 'No sources loaded';

  @override
  String get comicSourceSelect => 'Choose a source';

  @override
  String get sourceCapabilityList => 'List';

  @override
  String get sourceCapabilityDetail => 'Detail';

  @override
  String get sourceCapabilityChapterImages => 'Chapter images';

  @override
  String get sourceCapabilityLogin => 'Sign-in';

  @override
  String get sourceCapabilityConfigOnly => 'Config only';

  @override
  String get comicFilterLatest => 'Latest';

  @override
  String get comicFilterToday => 'Today';

  @override
  String get comicFilterWeek => 'This week';

  @override
  String get comicFilterAllHot => 'All-time';

  @override
  String get comicDimCircle => 'Circle';

  @override
  String get comicDimCategory => 'Category';

  @override
  String get comicDimLanguage => 'Language';

  @override
  String get comicDimAuthor => 'Author';

  @override
  String get comicDimTag => 'Tag';

  @override
  String get comicDimCharacter => 'Character';

  @override
  String get comicDimParody => 'Parody';

  @override
  String get comicNone => 'None';

  @override
  String get comicMenu => 'Menu';

  @override
  String get comicTapZoneHint =>
      'Tap a zone on the screen, then pick what it does in the sheet';

  @override
  String get comicRestoreDefaults => 'Restore defaults';

  @override
  String get comicDone => 'Done';

  @override
  String get comicBack => 'Back';

  @override
  String get comicStatusOngoing => 'Ongoing';

  @override
  String get comicStatusCompleted => 'Completed';

  @override
  String get comicStatusHiatus => 'On hiatus';

  @override
  String get comicStatusCancelled => 'Cancelled';

  @override
  String get comicSourceWord => 'Source';

  @override
  String get comicCurrentSource => 'Current';

  @override
  String comicChapterCount(int value) {
    return '$value chapters';
  }

  @override
  String comicSourcesLoaded(int value) {
    return '$value sources loaded';
  }

  @override
  String get comicSynopsis => 'Synopsis';

  @override
  String get comicExpandSynopsis => 'Show more';

  @override
  String get comicCollapseSynopsis => 'Show less';

  @override
  String get comicCollapse => 'Collapse';

  @override
  String get comicChapterFailedRetry => 'Could not load chapters. Try again.';

  @override
  String get comicChapterNoImages => 'This chapter has no images';

  @override
  String get comicDownloadStarting => 'Downloading this chapter…';

  @override
  String comicDownloadingProgress(String done, String total) {
    return 'Downloading $done / $total';
  }

  @override
  String get comicDownloadFailed => 'Download failed';

  @override
  String get comicChapterImageFailed =>
      'Could not load chapter images. Go back and try again.';

  @override
  String get comicDownloadThisChapter => 'Download this chapter';

  @override
  String get comicPrevChapter => 'Previous chapter';

  @override
  String get comicNextChapter => 'Next chapter';

  @override
  String get comicOutline => 'Contents';

  @override
  String get comicSettings => 'Settings';

  @override
  String get comicJoinPages => 'Spread';

  @override
  String get comicChapterFirst => 'Chapter 1';

  @override
  String get comicChapterWord => 'Chapter';

  @override
  String comicChapterN(String value) {
    return 'Chapter $value';
  }

  @override
  String comicChapterNWithTitle(String number, String title) {
    return 'Chapter $number · $title';
  }

  @override
  String get comicAddedToLibrary => 'Saved to library';

  @override
  String get comicReadingOptions => 'Reading options';

  @override
  String get comicGlobalSettingsHint => 'These apply to every comic';

  @override
  String get comicPerComicSettings => 'Per comic';

  @override
  String get comicGroupReading => 'Reading';

  @override
  String get comicGroupAction => 'Actions';

  @override
  String get comicGroupDisplay => 'Display';

  @override
  String get comicGroupMargin => 'Margin';

  @override
  String get comicConfirm => 'Confirm';

  @override
  String get comicHorizontalStrip => 'Horizontal strip';

  @override
  String get comicHorizontalHint =>
      'Pages fit the window height. Scroll or drag horizontally to read.';

  @override
  String get comicFlowDirection => 'Reading direction';

  @override
  String get comicFlowLTR => 'Left to right';

  @override
  String get comicFlowRTL => 'Right to left';

  @override
  String get comicPageEffect => 'Transition';

  @override
  String get comicPageCurl => 'Page curl';

  @override
  String get comicPageMargin => 'Page margin';

  @override
  String get comicSpreadGap => 'Page gap';

  @override
  String get comicSideMargin => 'Side margins';

  @override
  String get comicTopMargin => 'Top margin';

  @override
  String get comicBottomMargin => 'Bottom margin';

  @override
  String get comicOnlyThisBook => 'Apply to this comic only';

  @override
  String get comicNoPageGap => 'No gaps between pages';

  @override
  String get comicPageLayout => 'Page layout';

  @override
  String get comicSinglePage => 'Single page';

  @override
  String get comicScrollContinuous => 'Continuous scroll';

  @override
  String get comicDoublePage => 'Two pages';

  @override
  String get comicReadingMode => 'Reading mode';

  @override
  String get comicDirectionRL => 'Right to left';

  @override
  String get comicDirectionLR => 'Left to right';

  @override
  String get comicAnimDissolve => 'Dissolve';

  @override
  String get comicAnimNone => 'No animation';

  @override
  String get comicPreload => 'Preload';

  @override
  String get comicTurnTrigger => 'Page turn trigger';

  @override
  String get comicTapLeftRight => 'Tap left/right to turn';

  @override
  String get comicTapLeftRightHint => 'Left third previous, right third next';

  @override
  String get comicSwipeTurn => 'Swipe to turn';

  @override
  String get comicTapZone => 'Tap zones';

  @override
  String get comicTapZoneCustomHint =>
      'Assign each zone to previous, menu or next';

  @override
  String get comicOneHandMode => 'One-handed';

  @override
  String get comicOneHandHint => 'Tapping either side goes to the next page';

  @override
  String get comicReverseTap => 'Reverse tap';

  @override
  String get comicReverseTapHint => 'Swaps the left and right thirds';

  @override
  String get comicVolumeKeyTurn => 'Volume keys turn pages';

  @override
  String get comicVolumeKeyHint => 'Down = next, Up = previous';

  @override
  String get comicTapMiddleHint => 'Tap the middle to show or hide the bars';

  @override
  String get comicTurnDuration => 'Page turn duration';

  @override
  String get comicSpeedFast => 'Fast';

  @override
  String get comicSpeedNormal => 'Normal';

  @override
  String get comicSpeedSlow => 'Slow';

  @override
  String get comicReaderBackground => 'Reader background';

  @override
  String get comicKeepAwake => 'Keep screen on';

  @override
  String get comicKeepAwakeHint =>
      'Stops the screen from sleeping while reading';

  @override
  String get comicAutoTrim => 'Trim borders';

  @override
  String get comicAutoTrimHint =>
      'Crops the white borders and fills the screen';

  @override
  String get comicInkMode => 'E-ink mode';

  @override
  String get comicInkModeHint => 'Softer black and white, easier on the eyes';

  @override
  String get comicShowStatusBars => 'Show top and bottom bars';

  @override
  String get comicExpandToolbar => 'Expand toolbar by default';

  @override
  String get comicHeader => 'Header';

  @override
  String get comicFooter => 'Footer';

  @override
  String get comicTrimUnavailable =>
      'Border trimming needs native support and is not enabled in this build';

  @override
  String get comicBgPureWhite => 'Pure white';

  @override
  String get comicBgPaper => 'Paper';

  @override
  String get comicBgSepia => 'Sepia';

  @override
  String get comicBgNight => 'Night';

  @override
  String get comicBgBlack => 'Black';

  @override
  String get comicOrderAsc => 'Ascending';

  @override
  String get comicOrderDesc => 'Descending';

  @override
  String get comicBadgeComic => 'Comic';

  @override
  String get srcImportHint =>
      'Export a plain-text config from the original app first, or use a plain sources.json.';

  @override
  String get srcImportInvalid =>
      'No valid sources found: each source needs at least a name; web sources also need url (api sources use base)';

  @override
  String srcReadFailed(String value) {
    return 'Could not read the file: $value';
  }

  @override
  String get srcAddTitle => 'Add comic source';

  @override
  String get srcImportDuplicateHint =>
      'Duplicate sources are skipped; existing entries are not overwritten.';

  @override
  String get srcImportAction => 'Import';

  @override
  String get srcRepository => 'Comic sources';

  @override
  String srcLoadFailed(String value) {
    return 'Load failed: $value';
  }

  @override
  String get srcFilter => 'Filter sources';

  @override
  String get srcEmpty => 'No comic sources imported yet';

  @override
  String get srcNoMatch => 'No matching sources';

  @override
  String get srcEmptyHint =>
      'Switch comic sources from the source bar on the reading page';

  @override
  String get srcScriptUrl => 'Comic source script URL (.js)';

  @override
  String get srcIndexLibrary => 'Source index';

  @override
  String get srcUseConfigFile => 'Use a config file';

  @override
  String get srcCheckUpdates => 'Check for updates';

  @override
  String get srcConfirmRemote => 'Confirm remote comic source';

  @override
  String get srcTrustContinue => 'Trust and continue';

  @override
  String srcAdded(String value) {
    return 'Comic source added: $value';
  }

  @override
  String srcAddFailed(String value) {
    return 'Could not add: $value';
  }

  @override
  String get srcCheckingUpdates => 'Checking for updates…';

  @override
  String get srcIndexHint =>
      'Enter an index.json address to browse and add comic sources in bulk.';

  @override
  String get srcIndexInvalid => 'The source index format is invalid';

  @override
  String srcIndexFailed(String value) {
    return 'Could not load the source index: $value';
  }

  @override
  String get srcUnnamed => 'Untitled';

  @override
  String srcVersion(String value) {
    return 'Version $value';
  }

  @override
  String srcAddedCount(String value) {
    return 'Comic sources added: $value';
  }

  @override
  String get srcCloudRepository => 'Cloud repository';

  @override
  String get srcMergeHint =>
      'Imports are merged by address and deduplicated; existing sources are kept';

  @override
  String get srcImportFile => 'Import file';

  @override
  String get srcUpdateFromCloud => 'Update from cloud';

  @override
  String get srcNeedSourcesUrl => 'Enter a sources.json address first';

  @override
  String srcFetchFailed(String value) {
    return 'Fetch failed: $value';
  }

  @override
  String get srcAccountOrEmail => 'Account or email';

  @override
  String get srcLoginSuccess => 'Signed in and saved on this computer';

  @override
  String get srcDisabled => 'Disabled';

  @override
  String get srcSetCurrent => 'Set as current';

  @override
  String get srcDisable => 'Disable';

  @override
  String get srcEnable => 'Enable';

  @override
  String get srcConnectionAbnormal => 'Connection problem — tap to re-check';

  @override
  String get srcConnectionOk => 'Connection OK — tap to re-check';

  @override
  String get srcCheckConnection => 'Check connection';

  @override
  String get dlTypeSeries => 'Episodes';

  @override
  String get dlLocalMedia => 'Local media';

  @override
  String get dlChapterImages => 'Chapter images';

  @override
  String dlChapterCountSummary(int value) {
    return '$value chapters · ';
  }

  @override
  String get dlAggregateHint =>
      'Grouped automatically by comic; no manual grouping needed';

  @override
  String get dlAggregateExplain => 'About grouping';

  @override
  String get dlChooseFolder => 'Choose download folder';

  @override
  String get dlReading => 'Loading…';

  @override
  String get dlTryAgain => 'Try again';

  @override
  String get dlRemoveRecord => 'Remove record';

  @override
  String get dlMissingSourceUrl =>
      'The source image URL is missing; cache it again from the reader';

  @override
  String get dlDefaultGroup => 'Default';

  @override
  String get dlFileGone => 'The local file no longer exists';

  @override
  String get dlNoCachedChapters => 'No cached chapters yet';

  @override
  String get dlCacheHint => 'Tap Cache in the reader to download chapters';

  @override
  String get dlCompleted => 'Completed';

  @override
  String get dlStartReading => 'Start reading';

  @override
  String get dlOnlineDetail => 'Online details';

  @override
  String get dlNoDownloadedChapters => 'No downloaded chapters';

  @override
  String get dlDeleteChapter => 'Delete chapter';

  @override
  String get dlNothingCaching => 'Nothing is being cached right now';

  @override
  String get dlCacheWholeComic => 'Cache whole comic';

  @override
  String get dlCacheFailed => 'Caching failed';

  @override
  String dlPausedPages(String value) {
    return 'Paused · $value';
  }

  @override
  String dlCachingPages(String value) {
    return 'Caching · $value';
  }

  @override
  String get dlNoLocalComics => 'No local comics';

  @override
  String get dlNoLocalComicsHint =>
      'Tap Cache in the reader; chapters appear under the Cached tab';

  @override
  String get srcOpen => 'Open';

  @override
  String get selectUngrouped => 'Select all ungrouped videos';

  @override
  String get cacheMergeGroups => 'Merge groups';

  @override
  String get cacheMergeHint =>
      'Keep the destination group and all videos. The other selected groups will be removed.';

  @override
  String get cacheMergeTarget => 'Destination group';

  @override
  String get cacheGroupExists => 'This group name is already in use.';

  @override
  String downloadCachedCount(int count) {
    return 'Already cached episodes in your selection: $count.';
  }

  @override
  String get downloadAgain => 'Download again';

  @override
  String get skipCached => 'Skip cached';

  @override
  String get cacheMoveToGroup => 'Move to group';

  @override
  String get cacheNoGroupsYet => 'No groups yet — create one first';

  @override
  String get cacheVideoSection => 'Videos';

  @override
  String get cachePlayAll => 'Play all';

  @override
  String get cacheDownloadFolder => 'Download folder';

  @override
  String get cacheNotSet => 'Not set';

  @override
  String get cacheChangeFolder => 'Change folder';

  @override
  String get cacheCleanUp => 'Clean up';

  @override
  String get cacheAddFolder => 'Add folder';

  @override
  String get cacheLocalSection => 'Local';

  @override
  String cacheFailedCount(int value) {
    return '$value failed';
  }

  @override
  String cacheUsedSpace(String value) {
    return '$value used';
  }

  @override
  String get statsLast30Days => 'Last 30 days';

  @override
  String get statsTotalWatchTime => 'Total watch time';

  @override
  String get statsHoursUnit => 'hours';

  @override
  String get statsEpisodesWatched => 'Episodes watched';

  @override
  String get statsEpisodesUnit => 'episodes';

  @override
  String get statsAvgCompletion => 'Avg completion';

  @override
  String get statsAvgPerEpisode => 'Avg per episode';

  @override
  String get statsMinutesUnit => 'minutes';

  @override
  String get statsToday => 'Today';

  @override
  String get statsEarlier => 'Earlier';

  @override
  String get statsThisMonth => 'This month';

  @override
  String get statsNoData => 'No data';

  @override
  String get statsWatchTrend => 'Watch trend';

  @override
  String get statsDailyMinutes => 'Minutes watched per day';

  @override
  String get statsDistribution => 'Watch distribution';

  @override
  String get statsTimeOfDay => 'Time of day';

  @override
  String loginRedirectedStale(String value) {
    return 'The site redirected the sign-in page to $value; an old session may be the cause. Clear it and try again.';
  }

  @override
  String get loginPageNotReady => 'The verification page is not ready yet';

  @override
  String get loginFormMissing => 'No sign-in form found on the page';

  @override
  String get loginFieldsMissing =>
      'The sign-in form has no email or password field';

  @override
  String get loginForbidden403 =>
      'The sign-in page returned 403. Switch proxy nodes and try again, or use \"Enter cookies manually\" below.';

  @override
  String loginWebviewFailed(String value) {
    return 'Could not create the WebView2 environment: $value. Restart the app and try again, or use \"Enter cookies manually\" below.';
  }

  @override
  String get loginBlockedBySite =>
      'Blocked by the site\'s protection; use the site sign-in page later';

  @override
  String get loginOtherPage => 'Another page';

  @override
  String get loginCaptchaMissing => 'The CAPTCHA widget did not appear';

  @override
  String loginStatusRetry(String value) {
    return 'The sign-in page returned $value; try again or use the site sign-in page';
  }

  @override
  String get psPresetStandard => 'Standard';

  @override
  String get psPresetVivid => 'Vivid';

  @override
  String get psPresetSoft => 'Soft';

  @override
  String get psPresetBright => 'Bright';

  @override
  String get psPresetCinema => 'Cinema';

  @override
  String get psTitle => 'Settings';

  @override
  String get psOnlyThisPlayer => 'This player only';

  @override
  String get psGroupPlayback => 'Playback';

  @override
  String get psAutoNext => 'Autoplay next episode';

  @override
  String get psAutoNextHint => 'Starts the next episode when this one ends.';

  @override
  String get psGroupPicture => 'Picture';

  @override
  String get psFitContain => 'Fit';

  @override
  String get psFitCover => 'Crop';

  @override
  String get psFitFill => 'Stretch';

  @override
  String get psFitContainHint =>
      'Shows the whole frame; black bars appear when the ratio differs.';

  @override
  String get psRotation => 'Rotation';

  @override
  String get psRotationNone => 'No rotation';

  @override
  String get psColorAdjust => 'Picture adjustment';

  @override
  String get psBrightness => 'Brightness';

  @override
  String get psContrast => 'Contrast';

  @override
  String get psSaturation => 'Saturation';

  @override
  String get psGroupAudio => 'Audio';

  @override
  String get psDialogueEnhance => 'Dialogue boost';

  @override
  String get psDialogueEnhanceHint =>
      'Balances loud effects against quiet dialogue (night mode).';

  @override
  String get psDialogueEnhanceUnavailable =>
      'The installed libmpv lacks the speechnorm audio filter, so this feature is unavailable.';

  @override
  String get libToday => 'Today';

  @override
  String get libEarlier => 'Earlier';

  @override
  String get libSearchHistory => 'Search history';

  @override
  String get libClearHistory => 'Clear history';

  @override
  String get libContinue => 'Continue';

  @override
  String get libFollow => 'Follow';

  @override
  String libAuthorSummary(String total, String updated) {
    return '$total authors · $updated updated';
  }

  @override
  String get libSearchAuthors => 'Search authors';

  @override
  String get libRecentlyUpdated => 'Recently updated';

  @override
  String libAllCount(String value) {
    return 'All $value';
  }

  @override
  String libUpdatedCount(String value) {
    return '$value updated';
  }

  @override
  String get libFollowed => 'Following';

  @override
  String get nsDirectHint => 'Direct · ignores proxy and environment variables';

  @override
  String get nsCustomUnset => 'Custom proxy · not set';

  @override
  String get nsSystemHint => 'System · reads HTTPS_PROXY and the system proxy';

  @override
  String get nsConnectionTest => 'Connection test';

  @override
  String get nsSite => 'Sites & mirrors';

  @override
  String get nsDirect => 'Direct';

  @override
  String get nsFollowSystem => 'System';

  @override
  String get nsCustom => 'Custom';

  @override
  String get nsProxyMode => 'Proxy mode';

  @override
  String get nsNetworkAbnormal => 'Network problem';

  @override
  String get nsNetworkOk => 'Network OK';

  @override
  String get nsNetworkBlocked => 'Verification required';

  @override
  String get nsChecking => 'Checking…';

  @override
  String get nsNotEnabled => 'Not enabled';

  @override
  String get nsLatency => 'Latency';

  @override
  String get thMonetHint => 'Derive the theme colour from the wallpaper';

  @override
  String get thTextScaleHint => 'Interface text scale';

  @override
  String get thColorScheme => 'Colour scheme';

  @override
  String get thCustom => 'Custom…';

  @override
  String get thTapToChange =>
      'Tap to change the accent colour; applies everywhere immediately';

  @override
  String get thCurrentTheme => 'Current theme';

  @override
  String thThemeSummary(String value) {
    return 'Brand colour $value · radius 16 · Material 3';
  }

  @override
  String get thButtons => 'Buttons';

  @override
  String get thDynamicColor => 'Dynamic colour';

  @override
  String get thColorRose => 'Rose';

  @override
  String get thColorBlue => 'Blue';

  @override
  String get thColorCyan => 'Cyan';

  @override
  String get thColorGreen => 'Green';

  @override
  String get thColorOrange => 'Orange';

  @override
  String get thColorPurple => 'Purple';

  @override
  String get thColorBrown => 'Brown';

  @override
  String get thColorPink => 'Pink';

  @override
  String get thColorWhite => 'White';

  @override
  String get aboutLicense => 'Open-source licences';

  @override
  String get aboutHomepage => 'Project homepage';

  @override
  String get aboutUpstream => 'Upstream project';

  @override
  String get aboutReportIssue => 'Report an issue';

  @override
  String aboutVersion(String value) {
    return 'Version $value';
  }

  @override
  String get aboutDisclaimer => 'Disclaimer';

  @override
  String get aboutDisclaimerBody =>
      '· Follow the laws of your region; for personal study and research only.';

  @override
  String get aboutDeveloperOptions => 'Developer options';

  @override
  String get aboutFooter =>
      '© 2026 shilonyin · modified from Han1mePlus · AGPL-3.0';

  @override
  String get vpPrevEpisode => 'Previous episode';

  @override
  String get vpNextEpisode => 'Next episode';

  @override
  String get vpLoopPlayback => 'Loop';

  @override
  String get vpUnmute => 'Unmute';

  @override
  String get vpOff => 'Off';

  @override
  String get vpSrEfficiency => 'Efficient';

  @override
  String get vpSrQuality => 'Quality';

  @override
  String get vpSrSmooth => 'Smooth';

  @override
  String get vpAuto => 'Auto';

  @override
  String get vpCrop => 'Crop';

  @override
  String get vpStretch => 'Stretch';

  @override
  String get subLayout => 'Home section order and recommendation filters';

  @override
  String get subPlayback => 'Player and window behaviour';

  @override
  String get subHotkeys => 'In-app and global shortcuts';

  @override
  String get subNetwork => 'Proxy, hosts and connection diagnostics';

  @override
  String get subWebdav => 'Cloud sync and backup';

  @override
  String get subPreviews => 'Pick the source for new-episode previews';

  @override
  String get subComments => 'Comments and filter rules';

  @override
  String get subLanguage => 'Display language for UI and content';

  @override
  String get subStorage => 'Downloads, local media and backups';

  @override
  String get subLogs => 'Recent activity and diagnostics';

  @override
  String get layoutPreviewLabel => 'Current layout preview';

  @override
  String get navNewAnime => 'New anime';

  @override
  String get navHenAnime => 'Hentai anime';

  @override
  String get navShortAnime => 'Short anime';

  @override
  String get navCheckIn => 'Check-in';

  @override
  String get stDownloadsAndStorage => 'Downloads and storage';

  @override
  String get stConcurrentDownloads => 'Concurrent downloads';

  @override
  String stCacheUsed(String value) {
    return '$value used';
  }

  @override
  String get stSettingsFavouritesSubs =>
      'Settings, favourites and subscriptions';

  @override
  String get stStorageSpace => 'Storage';

  @override
  String get stCacheAndDownloads => 'Cache and download usage';

  @override
  String stDiskSummary(String total, String free) {
    return '$total total · $free free';
  }

  @override
  String get stLegendVideo => 'Videos';

  @override
  String get stLegendCover => 'Covers';

  @override
  String get stLegendOther => 'Other';

  @override
  String get auTabWorks => 'Works';

  @override
  String get auTabSeries => 'Series';

  @override
  String get auTabBio => 'Bio';

  @override
  String auFrequentUpdates(int value) {
    return 'Frequent updates · $value works';
  }

  @override
  String get auStatWorks => 'Works';

  @override
  String get auStatTotalPlays => 'Total plays';

  @override
  String get auStatFollowers => 'Followers';

  @override
  String get auNoBio => 'This author has not written a bio';

  @override
  String get seLoadFailedRetry => 'Failed to load — tap to retry';

  @override
  String get seSortComprehensive => 'All';

  @override
  String get seSortLatest => 'Latest';

  @override
  String get seSortPopular => 'Popular';

  @override
  String seYearLabel(String value) {
    return '$value';
  }

  @override
  String seMonthLabel(String value) {
    return 'Month $value';
  }

  @override
  String get seResults => 'Search results';

  @override
  String seResultCount(int value) {
    return '$value results';
  }

  @override
  String get seNoMatchHint => 'Try another keyword, or clear the filters';

  @override
  String statsDeltaHours(String value) {
    return '$value h';
  }

  @override
  String statsDeltaEpisodes(String value) {
    return '+$value episodes (last 15 days)';
  }

  @override
  String statsWatchingCount(int value) {
    return '$value in progress';
  }

  @override
  String statsAvgMinutesPerEpisode(String value) {
    return '$value min/episode';
  }

  @override
  String statsPeakHour(String value) {
    return 'Peak around $value:00';
  }

  @override
  String get statsVideoBadge => 'Video';

  @override
  String libTotalCount(int value) {
    return '$value in total';
  }

  @override
  String libGroupCount(String name, int value) {
    return '$name $value';
  }

  @override
  String libNewWorks(int value) {
    return '$value new works';
  }

  @override
  String libWorksCount(int value) {
    return '$value works';
  }

  @override
  String libWorksCountWithGenre(int value, String genre) {
    return '$value works · $genre';
  }

  @override
  String get diagSteps =>
      'DNS · connection · certificate · site structure · sign-in';

  @override
  String get diagStepsDesc =>
      'Checks DNS resolution, connectivity, the certificate, site structure and sign-in status in order';

  @override
  String get diagLocalOnly =>
      'Checks run locally in real time; nothing is uploaded';

  @override
  String get diagResults => 'Diagnostics';

  @override
  String get diagLatencyTitle => 'Measured latency';

  @override
  String get diagLatencyDesc =>
      'Handshake latency of each candidate address without a proxy';

  @override
  String get loginClearSessionRetry => 'Clear the old session and retry';

  @override
  String get loginNoSession => 'Could not obtain a session';

  @override
  String cacheDownloadingCount(int value) {
    return 'Downloading $value';
  }

  @override
  String cacheFailedCountLabel(int value) {
    return 'Failed ($value)';
  }

  @override
  String cacheFreeSpace(String value) {
    return '$value free';
  }

  @override
  String cacheLegendCover(String value) {
    return 'Covers $value';
  }

  @override
  String cacheLegendOther(String value) {
    return 'Other $value';
  }

  @override
  String dlChaptersCount(int value) {
    return '$value chapters';
  }

  @override
  String dlCompletedChapters(int value) {
    return '$value chapters';
  }

  @override
  String dlDeleteGroupConfirm(String value) {
    return 'Delete all downloaded chapters of \"$value\"?';
  }

  @override
  String dlPagesCount(int value) {
    return '$value pages';
  }

  @override
  String dlDeleteRecordConfirm(String title, String chapter) {
    return 'Delete the local files of \"$title · $chapter\"?';
  }

  @override
  String dlPagesProgress(int saved, int total) {
    return '$saved / $total pages';
  }

  @override
  String get aboutVersionNone => 'Version —';

  @override
  String get aboutDisclaimerItem1 =>
      '· This app neither stores nor hosts any video content; everything comes from third-party sites.';

  @override
  String get aboutDisclaimerItem2 =>
      '· This app is only a player and browser; you use it at your own risk.';

  @override
  String get cmFilterKeywords => 'Keywords';

  @override
  String get cmFilterUsers => 'Users';

  @override
  String get cmFilterActive => 'Filtering on';

  @override
  String get cmCommentsOff => 'Comments off';

  @override
  String get cmStateOn => 'On';

  @override
  String get cmStateOff => 'Off';

  @override
  String get hkGlobalSubtitle =>
      'Responds to playback controls even when another app is in front';

  @override
  String nsCustomProxyWith(String value) {
    return 'Custom proxy · $value';
  }

  @override
  String nsConnectionTestSubtitle(String value) {
    return 'Test connectivity to $value and open diagnostics';
  }

  @override
  String nsCurrentProxy(String value) {
    return 'Current proxy: $value';
  }

  @override
  String get nsBuiltInHostsEnabled => 'enabled';

  @override
  String get pbControlsBar => 'Control bar';

  @override
  String get selProxyHint =>
      'Each source can have its own proxy under Settings · Network.';

  @override
  String get thCustomShort => 'Custom';

  @override
  String get wdConnected => 'WebDAV connected';

  @override
  String get wdConfiguredNotSyncing => 'Configured, sync off';

  @override
  String get wdNotConfigured => 'WebDAV not configured';

  @override
  String get wdSetupHint =>
      'Enter the server address, account and password to sync across devices';

  @override
  String get aboutDisclaimerContent =>
      '· This app neither stores nor hosts any video content; everything comes from third-party sites.';

  @override
  String get aboutDisclaimerRisk =>
      '· This app is only a player and browser; you use it at your own risk.';

  @override
  String get builtInHosts => 'Built-in hosts';

  @override
  String get hkKeySpace => 'Space';

  @override
  String get useEch => 'TLS ECH encrypted direct connection';

  @override
  String get useEchDescription =>
      'Encrypts SNI via TLS 1.3 ECH and enables fallback image CDN; only applies without a proxy';

  @override
  String get echDirectOnlyHint =>
      'A proxy is active, so TLS ECH and the fallback image CDN are inactive';

  @override
  String get customHosts => 'Custom direct IPs';

  @override
  String get customHostsEmpty => 'Not set (uses built-in Cloudflare IPs)';

  @override
  String get customHostsHint => 'e.g. 104.26.8.104, 172.67.74.156';

  @override
  String get customHostsDescription =>
      'Cloudflare IPv4/IPv6 addresses preferred for direct connections, separated by commas, spaces or new lines. Leave empty to use built-in IPs; only applies without a proxy.';

  @override
  String customHostsInvalid(String value) {
    return 'Invalid IP address(es): $value';
  }

  @override
  String get siteHardBlockedTitle => 'Network exit blocked';

  @override
  String siteHardBlockedDialog(String error) {
    return 'This network exit is blocked by Cloudflare ($error) and no challenge is offered. Switch proxy nodes, or disable proxy/TUN and try direct connection with TLS ECH or custom direct IPs.';
  }
}
