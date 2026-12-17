import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'field_alerts.dart';
import 'field_log.dart';
import 'news_feed.dart';

const _feedPresets = {
  // The same six sources as the desktop app.
  'Al Jazeera': 'https://www.aljazeera.com/xml/rss/all.xml',
  'AP News':
      'https://news.google.com/rss/search?q=when:24h+site:apnews.com&hl=en-US&gl=US&ceid=US:en',
  'BBC World': 'https://feeds.bbci.co.uk/news/world/rss.xml',
  'Fox News': 'https://moxie.foxnews.com/google-publisher/latest.xml',
  'NPR News': 'https://feeds.npr.org/1001/rss.xml',
  'Reuters':
      'https://news.google.com/rss/search?q=when:24h+site:reuters.com&hl=en-US&gl=US&ceid=US:en',
};

class NewsMarquee extends ChangeNotifier {
  NewsMarquee(this.log);
  final FieldLog log;

  NewsFeed? feed;
  String? error;
  bool loading = false;
  bool ready = false;
  int _generation = 0;
  bool _closed = false, _visible = true;
  Timer? _refreshTimer;

  static const _wordsKey = 'news_keywords', _seenKey = 'news_alerted';

  /// Headlines containing one of these raise a notification.
  List<String> keywords = const [];

  Future<void> setKeywords(List<String> words) async {
    keywords = List.unmodifiable(words);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_wordsKey, keywords);
    if (keywords.isNotEmpty) await FieldAlerts().requestPermission();
    if (_closed) return;
    _scheduleRefresh();
    await _alert(feed?.headlines ?? const []);
  }

  Future<void> _alert(List<Headline> headlines) async {
    if (keywords.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final seen = <String>{...?prefs.getStringList(_seenKey)};
      final matches = keywordMatches(headlines, keywords, seen);
      if (matches.isEmpty) return;
      final kept = seen.toList();
      await prefs.setStringList(
        _seenKey,
        kept.sublist(kept.length > 200 ? kept.length - 200 : 0),
      );
      for (final (headline, word) in matches.take(3)) {
        await FieldAlerts().showNews(word, headline.title);
      }
    } catch (error) {
      debugPrint('CommStat Go news alert failed: ${error.runtimeType}');
    }
  }

  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    _scheduleRefresh();
  }

  Future<void> initialize() async {
    try {
      final saved = await log.loadNews();
      try {
        final prefs = await SharedPreferences.getInstance();
        keywords = prefs.getStringList(_wordsKey) ?? const [];
      } catch (_) {
        // The headlines still work without the alert words.
      }
      if (_closed) return;
      feed = saved;
      _scheduleRefresh();
    } catch (_) {
      error = 'Could not load the saved feed.';
    } finally {
      ready = true;
      if (!_closed) notifyListeners();
    }
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    if (feed == null || (!_visible && keywords.isEmpty) || _closed) return;
    _refreshTimer = Timer.periodic(
      const Duration(minutes: 15),
      (_) => unawaited(refresh()),
    );
    final updated = feed!.updated;
    if (updated == null ||
        DateTime.now().difference(updated) >= const Duration(minutes: 15)) {
      unawaited(refresh());
    }
  }

  Future<void> setSource(Uri? source) async {
    if (source == feed?.url) return;
    await log.setNewsSource(source);
    if (_closed) return;
    _generation++;
    feed = source == null ? null : NewsFeed(source, const [], null);
    loading = false;
    error = null;
    notifyListeners();
    _scheduleRefresh();
  }

  Future<void> refresh() async {
    final source = feed?.url;
    if (source == null || loading || _closed) return;
    final generation = _generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final headlines = await NewsFeed.fetch(source);
      if (_closed || generation != _generation) return;
      final updated = NewsFeed(source, headlines, DateTime.now().toUtc());
      await log.cacheNews(updated);
      if (!_closed && generation == _generation) {
        feed = updated;
        await _alert(headlines);
      }
    } catch (_) {
      if (!_closed && generation == _generation) {
        error = 'Could not refresh the news feed.';
      }
    } finally {
      if (!_closed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _refreshTimer?.cancel();
    super.dispose();
  }
}

class NewsBanner extends StatefulWidget {
  const NewsBanner({
    super.key,
    required this.news,
    required this.onTap,
    this.visible = true,
  });
  final NewsMarquee news;
  final VoidCallback onTap;
  final bool visible;

  @override
  State<NewsBanner> createState() => _NewsBannerState();
}

class _NewsBannerState extends State<NewsBanner> {
  Timer? _rotate;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    widget.news.addListener(_syncTimer);
    _syncTimer();
  }

  @override
  void didUpdateWidget(NewsBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.news != widget.news) {
      oldWidget.news.removeListener(_syncTimer);
      widget.news.addListener(_syncTimer);
    }
    _syncTimer();
  }

  void _syncTimer() {
    final shouldRotate =
        widget.visible && (widget.news.feed?.headlines.length ?? 0) > 1;
    if (!shouldRotate) {
      _rotate?.cancel();
      _rotate = null;
      return;
    }
    _rotate ??= Timer.periodic(const Duration(seconds: 12), (_) {
      if (mounted && (widget.news.feed?.headlines.length ?? 0) > 1) {
        setState(() => _index++);
      }
    });
  }

  @override
  void dispose() {
    widget.news.removeListener(_syncTimer);
    _rotate?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.news,
    builder: (context, _) {
      final feed = widget.news.feed;
      if (feed == null) return const SizedBox.shrink();
      final headlines = feed.headlines;
      final title = headlines.isNotEmpty
          ? headlines[_index % headlines.length].title
          : widget.news.loading
          ? 'Loading headlines…'
          : widget.news.error ?? 'No headlines in the feed';
      final colors = Theme.of(context).colorScheme;
      final style = Theme.of(context).textTheme;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
        child: Material(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: widget.onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.newspaper_outlined,
                      size: 18,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: style.bodyMedium,
                          ),
                          if (widget.news.error != null && headlines.isNotEmpty)
                            Text(
                              'Cached headline',
                              style: style.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class NewsScreen extends StatelessWidget {
  const NewsScreen({super.key, required this.news});
  final NewsMarquee news;

  Future<void> _open(BuildContext context, Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The app may be running without a browser installed.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the article.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: news,
    builder: (context, _) {
      final feed = news.feed;
      final updated = feed?.updated?.toLocal();
      return Scaffold(
        appBar: AppBar(
          title: const Text('Headline feed'),
          actions: [
            IconButton(
              tooltip: 'Refresh headlines',
              onPressed: feed == null || news.loading ? null : news.refresh,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'Feed settings',
              onPressed: news.ready
                  ? () => showDialog<void>(
                      context: context,
                      builder: (_) => _FeedSettings(news: news),
                    )
                  : null,
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
          children: [
            if (!news.ready || news.loading) const LinearProgressIndicator(),
            if (feed == null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  news.error ?? 'Choose an RSS or Atom feed to show headlines in Traffic.',
                ),
              ),
            if (feed != null) ...[
              ListTile(
                title: Text(feed.url.host),
                subtitle: updated == null
                    ? null
                    : Text(
                        'Last updated ${MaterialLocalizations.of(context).formatShortDate(updated)} '
                        '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(updated))}',
                      ),
              ),
              if (news.error case final error?) ListTile(title: Text(error)),
              for (final headline in feed.headlines)
                ListTile(
                  title: Text(headline.title),
                  trailing: headline.link == null
                      ? null
                      : const Icon(Icons.open_in_new),
                  onTap: headline.link == null
                      ? null
                      : () => _open(context, headline.link!),
                ),
            ],
          ],
        ),
      );
    },
  );
}

class _FeedSettings extends StatefulWidget {
  const _FeedSettings({required this.news});
  final NewsMarquee news;

  @override
  State<_FeedSettings> createState() => _FeedSettingsState();
}

class _FeedSettingsState extends State<_FeedSettings> {
  late final _url = TextEditingController(
    text: widget.news.feed?.url.toString(),
  );
  late final _words = TextEditingController(
    text: widget.news.keywords.join(', '),
  );
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _url.dispose();
    _words.dispose();
    super.dispose();
  }

  Future<void> _save({required bool enabled}) async {
    final source = enabled ? httpsAddress(_url.text) : null;
    if (enabled && source == null) {
      setState(() => _error = 'Enter an HTTPS RSS or Atom feed address.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.news.setKeywords([
        for (final word in _words.text.split(','))
          if (word.trim().isNotEmpty) word.trim(),
      ]);
      await widget.news.setSource(source);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save the feed settings.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Headline feed settings'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _url,
            enabled: !_saving,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Feed URL',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final preset in _feedPresets.entries)
                ActionChip(
                  label: Text(preset.key),
                  onPressed: _saving ? null : () => _url.text = preset.value,
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _words,
            enabled: !_saving,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Alert words',
              helperText:
                  'Notify me when a headline has one. Separate with commas.',
              helperMaxLines: 2,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      if (widget.news.feed != null)
        TextButton(
          onPressed: _saving ? null : () => _save(enabled: false),
          child: const Text('Disable'),
        ),
      FilledButton(
        onPressed: _saving ? null : () => _save(enabled: true),
        child: const Text('Save'),
      ),
    ],
  );
}
