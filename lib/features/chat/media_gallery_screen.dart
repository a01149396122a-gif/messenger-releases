import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/chat_repository.dart';
import '../../data/media_service.dart';
import '../../data/models/message.dart';
import '../../design/numerals.dart';
import '../../theme/app_theme.dart';
import '../../theme/design_tokens.dart';
import '../settings/settings_widgets.dart';
import 'cached_media_image.dart';
import 'media_viewer.dart';
import 'video_player_screen.dart';

/// معرض وسائط المحادثة: صور، فيديو، ملفات، روابط، صوت.
///
/// كل تبويب بيقرأ صفحة واحدة من السيرفر ([_pageSize] عنصر) وبيزود لما
/// المستخدم ينزل — مش بيحمّل المحادثة كلها. محادثة فيها ٥٠٠٠ رسالة بتفتح
/// على أول صفحة بس، فالزمن مش بيكبر مع عدد الرسايل.
class ChatMediaGalleryScreen extends StatefulWidget {
  const ChatMediaGalleryScreen({
    super.key,
    required this.repository,
    required this.chatId,
    this.chatTitle = '',
  });

  final ChatRepository repository;
  final String chatId;
  final String chatTitle;

  static Route<void> route({
    required ChatRepository repository,
    required String chatId,
    String chatTitle = '',
  }) =>
      MaterialPageRoute<void>(
        builder: (_) => ChatMediaGalleryScreen(
          repository: repository,
          chatId: chatId,
          chatTitle: chatTitle,
        ),
      );

  @override
  State<ChatMediaGalleryScreen> createState() => _ChatMediaGalleryScreenState();
}

class _ChatMediaGalleryScreenState extends State<ChatMediaGalleryScreen>
    with SingleTickerProviderStateMixin {
  static const List<_GalleryTabSpec> _tabs = <_GalleryTabSpec>[
    _GalleryTabSpec(GalleryKind.image, 'صور', Icons.photo_outlined),
    _GalleryTabSpec(GalleryKind.video, 'فيديو', Icons.videocam_outlined),
    _GalleryTabSpec(GalleryKind.file, 'ملفات', Icons.insert_drive_file_outlined),
    _GalleryTabSpec(GalleryKind.link, 'روابط', Icons.link_rounded),
    _GalleryTabSpec(GalleryKind.voice, 'صوت', Icons.mic_none_rounded),
  ];

  late final TabController _tabsController =
      TabController(length: _tabs.length, vsync: this);

  /// عدد كل تبويب لما يوصف من أول تحميل — بيظهر جنب اسم التبويب.
  final Map<GalleryKind, int> _counts = <GalleryKind, int>{};

  @override
  void dispose() {
    _tabsController.dispose();
    super.dispose();
  }

  void _onTotal(GalleryKind kind, int total) {
    if (_counts[kind] == total) return;
    setState(() => _counts[kind] = total);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const SettingsAppBar('الوسائط والملفات'),
      body: Column(
        children: <Widget>[
          Material(
            color: context.colors.surface,
            child: TabBar(
              controller: _tabsController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: context.colors.primary,
              labelColor: context.colors.primary,
              unselectedLabelColor: context.colors.textSecondary,
              labelStyle: context.texts.labelLarge,
              tabs: <Widget>[
                for (final spec in _tabs)
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(spec.icon, size: context.sizes.iconSm),
                        SizedBox(width: context.spacing.xs),
                        Text(
                          _counts[spec.kind] == null
                              ? spec.label
                              : '${spec.label} ${Ar.number(_counts[spec.kind]!)}',
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabsController,
              children: <Widget>[
                for (final spec in _tabs)
                  _GalleryTab(
                    key: ValueKey<GalleryKind>(spec.kind),
                    repository: widget.repository,
                    chatId: widget.chatId,
                    kind: spec.kind,
                    onTotal: (total) => _onTotal(spec.kind, total),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GalleryTabSpec {
  const _GalleryTabSpec(this.kind, this.label, this.icon);

  final GalleryKind kind;
  final String label;
  final IconData icon;
}

/// تبويب واحد: بيحمّل صفحاته بنفسه وبيعيد المحاولة لو الشبكة فشلت.
class _GalleryTab extends StatefulWidget {
  const _GalleryTab({
    super.key,
    required this.repository,
    required this.chatId,
    required this.kind,
    required this.onTotal,
  });

  final ChatRepository repository;
  final String chatId;
  final GalleryKind kind;
  final ValueChanged<int> onTotal;

  @override
  State<_GalleryTab> createState() => _GalleryTabState();
}

class _GalleryTabState extends State<_GalleryTab>
    with AutomaticKeepAliveClientMixin {
  static const int _pageSize = 60;

  /// التحميل المسبق: بندور الصفحة اللي بعدها لما يفضل في الشاشة أقل من
  /// شاشتين تمرير، ولو المستخدم وصل لآخر ٦ عناصر محمّلة. المقاسين مع
  /// بعض عشان الترقيم ما يعلقش على فيزياء تمرير مختلفة (أندرويد/آيفون/ويب).
  static const double _prefetchScreens = 2;

  /// عدد العناصر الأخيرة اللي بتفعّل طلب الصفحة الجاية من غير انتظار التمرير.
  static const int _prefetchItems = 6;

  final ScrollController _scroll = ScrollController();
  final List<ChatMessage> _items = <ChatMessage>[];

  int _total = 0;
  bool _loading = false;
  bool _firstLoad = true;
  bool _failed = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    _load(reset: true);
  }

  @override
  void dispose() {
    _scroll.removeListener(_maybeLoadMore);
    _scroll.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (!_scroll.hasClients || _loading) return;
    if (_items.length >= _total) return;
    final position = _scroll.position;
    if (position.extentAfter <= position.viewportDimension * _prefetchScreens) {
      _load(reset: false);
    }
  }

  /// نفس الطلب بس من مكان العنصر نفسه: أول ما آخر [_prefetchItems] عنصر
  /// يتبني، بنطلب الصفحة اللي بعدها. ده بيمسك الحالة اللي فيزياء التمرير
  /// فيها بتوقف قبل آخر نقطة (أو التمرير بيحصل بزرار مش بسحب).
  void _prefetchFromIndex(int index) {
    if (index < _items.length - _prefetchItems) return;
    if (_loading || _items.length >= _total) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _loading) return;
      if (_items.length >= _total) return;
      _load(reset: false);
    });
  }

  Future<void> _load({required bool reset}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      if (reset) _failed = false;
    });
    try {
      final page = await widget.repository.loadGallery(
        chatId: widget.chatId,
        kind: widget.kind,
        offset: reset ? 0 : _items.length,
        limit: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(page.items);
        _total = page.total;
        _loading = false;
        _firstLoad = false;
      });
      widget.onTotal(page.total);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _firstLoad = false;
        _failed = true;
      });
    }
  }

  bool get _isGrid =>
      widget.kind == GalleryKind.image || widget.kind == GalleryKind.video;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_firstLoad) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      return _EmptyGallery(kind: widget.kind, failed: _failed, onRetry: () => _load(reset: true));
    }
    return _isGrid ? _buildGrid(context) : _buildList(context);
  }

  Widget _buildGrid(BuildContext context) {
    final images = _items
        .where((m) => m.attachmentPath != null)
        .toList(growable: false);
    return GridView.builder(
      controller: _scroll,
      padding: EdgeInsets.all(context.spacing.xs),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: context.spacing.xs,
        crossAxisSpacing: context.spacing.xs,
      ),
      itemCount: _items.length + (_loading ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _items.length) {
          return const Center(child: CircularProgressIndicator());
        }
        _prefetchFromIndex(index);
        final message = _items[index];
        final thumbPath = message.isVideo
            ? (message.thumbnailPath ?? message.attachmentPath)
            : message.attachmentPath;
        return GestureDetector(
          onTap: () => _open(context, message, images),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (thumbPath == null)
                ColoredBox(
                  color: context.colors.card,
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: context.colors.textDisabled,
                  ),
                )
              else
                // المقاس بيتبعت للفك: من غيره الصورة بتتفك بأبعادها
                // الأصلية (صورة 12 ميجابكسل = 48 ميجا) عشان تتعرض في
                // خانة ~120dp جوه الشبكة.
                LayoutBuilder(
                  builder: (context, tile) => CachedMediaImage(
                    path: thumbPath,
                    width: tile.maxWidth,
                    height: tile.maxHeight,
                    fit: BoxFit.cover,
                  ),
                ),
              if (message.isVideo)
                Align(
                  alignment: AlignmentDirectional.bottomStart,
                  child: Padding(
                    padding: EdgeInsets.all(context.spacing.xs),
                    child: _VideoBadge(seconds: message.videoSeconds),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildList(BuildContext context) {
    return ListView.separated(
      controller: _scroll,
      itemCount: _items.length + (_loading ? 1 : 0),
      separatorBuilder: (context, index) => Divider(
        height: context.sizes.dividerThickness,
        color: context.colors.border,
      ),
      itemBuilder: (context, index) {
        if (index >= _items.length) {
          return Padding(
            padding: EdgeInsets.all(context.spacing.lg),
            child: const Center(child: CircularProgressIndicator()),
          );
        }
        _prefetchFromIndex(index);
        final message = _items[index];
        return ListTile(
          leading: Icon(_iconFor(widget.kind), color: context.colors.textSecondary),
          title: Text(
            _titleFor(message),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.texts.bodyMedium,
          ),
          subtitle: Text(
            _subtitleFor(message),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.typography.meta,
          ),
          onTap: () => _open(context, message, const <ChatMessage>[]),
        );
      },
    );
  }

  String _titleFor(ChatMessage message) {
    switch (widget.kind) {
      case GalleryKind.link:
        return message.content.trim();
      case GalleryKind.voice:
        return 'رسالة صوتية · ${Ar.number(message.voiceSeconds)} ث';
      case GalleryKind.file:
        return message.attachmentName ?? message.content.trim();
      case GalleryKind.image:
      case GalleryKind.video:
        return message.attachmentName ?? 'وسائط';
    }
  }

  String _subtitleFor(ChatMessage message) {
    final parts = <String>[];
    final size = message.attachmentSize;
    if (size > 0) parts.add(_humanSize(size));
    parts.add(_dateLabel(message.createdAt));
    return parts.join(' · ');
  }

  String _dateLabel(DateTime at) {
    final local = at.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    return Ar.digits('$day/$month/${local.year}');
  }

  String _humanSize(int bytes) {
    if (bytes < 1024) return '${Ar.number(bytes)} بايت';
    if (bytes < 1024 * 1024) {
      return '${Ar.digits((bytes / 1024).toStringAsFixed(0))} ك.ب';
    }
    return '${Ar.digits((bytes / (1024 * 1024)).toStringAsFixed(1))} م.ب';
  }

  IconData _iconFor(GalleryKind kind) {
    switch (kind) {
      case GalleryKind.link:
        return Icons.link_rounded;
      case GalleryKind.voice:
        return Icons.graphic_eq_rounded;
      case GalleryKind.file:
        return Icons.insert_drive_file_outlined;
      case GalleryKind.image:
        return Icons.photo_outlined;
      case GalleryKind.video:
        return Icons.videocam_outlined;
    }
  }

  /// فتح العنصر: صور بفتحها العارض (وتقدر تمر بين الصور)، فيديو بمشغّله،
  /// وأي حاجة تانية بتفتح من لينك موقّع زي الشات.
  Future<void> _open(
    BuildContext context,
    ChatMessage message,
    List<ChatMessage> images,
  ) async {
    if (message.isImage && images.isNotEmpty) {
      final start = images.indexWhere((m) => m.id == message.id);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MediaViewer(
            initialIndex: start < 0 ? 0 : start,
            items: <MediaViewerItem>[
              for (final m in images)
                MediaViewerItem(
                  path: m.attachmentPath!,
                  width: (m.metadata?['width'] as num?)?.toDouble(),
                  height: (m.metadata?['height'] as num?)?.toDouble(),
                ),
            ],
          ),
        ),
      );
      return;
    }
    if (message.isVideo) {
      await showVideoPlayer(context, message);
      return;
    }
    final path = message.attachmentPath;
    if (path == null) return;
    final url = await MediaService.instance.signedUrl(path);
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null) return;
    if (!context.mounted) return;
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('مش قادر أفتح الملف')));
      }
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('مش قادر أفتح الملف')));
    }
  }
}

/// شارة مدة الفيديو على المصغّرة.
class _VideoBadge extends StatelessWidget {
  const _VideoBadge({required this.seconds});

  final int seconds;

  @override
  Widget build(BuildContext context) {
    if (seconds <= 0) return const SizedBox.shrink();
    final minutes = seconds ~/ 60;
    final rest = (seconds % 60).toString().padLeft(2, '0');
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.spacing.xs,
        vertical: Space.u2,
      ),
      decoration: BoxDecoration(
        color: context.colors.mediaScrim,
        borderRadius: BorderRadius.circular(context.radii.xs),
      ),
      child: Text(
        Ar.digits('$minutes:$rest'),
        style: context.typography.badge.copyWith(color: context.colors.onMedia),
      ),
    );
  }
}

/// حالة فاضية أو فشل تحميل — بنفس لغة باقي الشاشات.
class _EmptyGallery extends StatelessWidget {
  const _EmptyGallery({
    required this.kind,
    required this.failed,
    required this.onRetry,
  });

  final GalleryKind kind;
  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = failed
        ? 'مش قادر أجيب العناصر'
        : switch (kind) {
            GalleryKind.image => 'مفيش صور في المحادثة دي',
            GalleryKind.video => 'مفيش فيديو في المحادثة دي',
            GalleryKind.file => 'مفيش ملفات في المحادثة دي',
            GalleryKind.link => 'مفيش روابط في المحادثة دي',
            GalleryKind.voice => 'مفيش رسايل صوتية في المحادثة دي',
          };
    return Center(
      child: Padding(
        padding: EdgeInsets.all(context.spacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              failed ? Icons.cloud_off_rounded : Icons.inbox_outlined,
              color: context.colors.textDisabled,
            ),
            SizedBox(height: context.spacing.sm),
            Text(
              text,
              textAlign: TextAlign.center,
              style: context.texts.bodyMedium?.copyWith(
                color: context.colors.textSecondary,
              ),
            ),
            if (failed) ...<Widget>[
              SizedBox(height: context.spacing.md),
              TextButton(onPressed: onRetry, child: const Text('جرّب تاني')),
            ],
          ],
        ),
      ),
    );
  }
}
