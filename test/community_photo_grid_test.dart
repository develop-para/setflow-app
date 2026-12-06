import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:setflow/app_state.dart';
import 'package:setflow/data/community_repository.dart';
import 'package:setflow/screens/community_screen.dart';
import 'package:setflow/screens/member_social_detail_screens.dart';
import 'package:setflow/theme.dart';

void main() {
  for (final width in [320.0, 432.0, 800.0]) {
    testWidgets('photo grid keeps three or more square columns at $width', (
      tester,
    ) async {
      await _mount(tester, _posts(), size: Size(width, 900));
      final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(
        delegate.crossAxisCount,
        width < 800 ? 3 : greaterThanOrEqualTo(4),
      );
      final first = tester.getRect(_photo('0'));
      final third = tester.getRect(_photo('2'));
      expect(first.top, third.top);
      expect(first.width, closeTo(first.height, .01));
      expect(first.left, SetflowSpacing.gutter);
      expect(third.left, greaterThan(first.right));
      final images = tester.widgetList<Image>(find.byType(Image));
      expect(images, isNotEmpty);
      expect(images.every((image) => image.fit == BoxFit.contain), isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('photos have no visible labels even with saved overlays', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final first = _post(
      'first',
      metric: '12세트 · 4.2k kg·회',
      activeOverlays: const ['날짜', '시간', '완료 루틴'],
    );
    final second = _post('second', metric: '32분 유산소');
    final state = await _mount(tester, [first, second]);
    expect(state.todayWorkoutMetric, '오늘 운동 기록');
    for (final post in [first, second]) {
      final photo = _photo(post.id);
      expect(
        find.descendant(of: photo, matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: photo, matching: find.byType(Text)),
        findsNothing,
      );
      final label = tester.getSemantics(photo).label;
      final localTime = DateFormat(
        'yyyy년 M월 d일 HH:mm',
      ).format(post.createdAt.toLocal());
      expect(label, contains(post.author));
      expect(label, contains(post.metric));
      expect(label, contains('게시 $localTime'));
      expect(label, contains('상세 보기'));
    }
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets(
    'photo semantics describe missing and generic workout summaries',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await _mount(tester, [
        _post('daily', metric: '일상 기록'),
        _post('empty', metric: '  '),
        _post('generic', metric: '오늘 운동 기록'),
      ]);
      expect(tester.getSemantics(_photo('daily')).label, contains('운동 기록 미첨부'));
      expect(tester.getSemantics(_photo('empty')).label, contains('운동 기록 미첨부'));
      expect(
        tester.getSemantics(_photo('generic')).label,
        contains('첨부된 운동 수치 없음'),
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'long saved summaries stay accessible with 2x text in ${dark ? 'dark' : 'light'} mode',
      (tester) async {
        final semantics = tester.ensureSemantics();
        const metric = '근력 24세트 · 12.5k kg·회 · 120분 유산소 · 아주 긴 운동 기록';
        await _mount(
          tester,
          [_post('long', metric: metric), ..._posts()],
          size: const Size(320, 700),
          scale: 2,
          dark: dark,
        );
        expect(tester.getSemantics(_photo('long')).label, contains(metric));
        expect(find.text(metric), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tap(_photo('long'));
        await tester.pumpAndSettle();
        expect(find.byType(CommunityPostDetailScreen), findsOneWidget);
        expect(find.text(metric), findsOneWidget);
        expect(
          MediaQuery.textScalerOf(
            tester.element(find.byType(CommunityPostDetailScreen)),
          ).scale(11),
          22,
        );
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }
}

Finder _photo(String id) => find.byKey(ValueKey('community-photo-$id'));

CommunityPost _post(
  String id, {
  String metric = '8세트 · 1.2k kg·회',
  DateTime? createdAt,
  List<String> activeOverlays = const [],
}) => CommunityPost(
  id: id,
  author: '작성자 $id',
  content: '운동을 꾸준히 기록하고 있어요.',
  metric: metric,
  createdAt: createdAt ?? DateTime.utc(2026, 10, 24, 9, 32),
  visualKey: 'strength',
  color: SetflowColors.teal,
  imageUrl: 'https://example.com/photo-$id.jpg',
  activeOverlays: activeOverlays,
);

List<CommunityPost> _posts() => [
  for (var index = 0; index < 12; index++)
    _post('$index', createdAt: DateTime.utc(2026, 10, 24, 9, 32 - index)),
];

Future<AppState> _mount(
  WidgetTester tester,
  List<CommunityPost> posts, {
  Size size = const Size(432, 900),
  double scale = 1,
  bool dark = false,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final state = AppState(communityRepository: _PhotoRepository(posts));
  await state.initialize();
  addTearDown(state.dispose);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpWidget(
    AppScope(
      notifier: state,
      child: MaterialApp(
        theme: dark ? SetflowTheme.dark : SetflowTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            padding: const EdgeInsets.only(bottom: 28),
            viewPadding: const EdgeInsets.only(bottom: 28),
          ),
          child: child!,
        ),
        home: const CommunityScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

class _PhotoRepository implements CommunityRepository {
  _PhotoRepository(this.posts);

  final List<CommunityPost> posts;

  @override
  Future<CommunityFeedPage> listFeed({
    CommunityFeedOrder order = CommunityFeedOrder.latest,
    CommunityFeedMedia media = CommunityFeedMedia.photos,
    int limit = 24,
    int offset = 0,
  }) async => CommunityFeedPage.fromAllPosts(
    posts,
    order: order,
    media: media,
    limit: limit,
    offset: offset,
  );

  @override
  Future<List<CommunityPostRecord>> fetchPosts({
    int limit = 50,
    int offset = 0,
  }) async => posts
      .skip(offset)
      .take(limit)
      .map((post) => CommunityPostRecord(post: post, authorUserId: 'author'))
      .toList();

  @override
  Future<CommunityPostRecord> createPost(
    CreateCommunityPostInput input,
  ) async => throw const CommunityAuthenticationRequired();

  @override
  Future<CommunityLikeResult> toggleLike(String postId) async =>
      throw const CommunityAuthenticationRequired();

  @override
  Future<void> updatePostContent({
    required String postId,
    required String content,
  }) async =>
      throw UnsupportedError('Editing is outside this photo grid test.');

  @override
  Future<void> deletePost(String postId) async =>
      throw UnsupportedError('Deleting is outside this photo grid test.');

  @override
  Future<PostComment> addComment({
    required String postId,
    required String content,
    String? parentCommentId,
  }) async => throw const CommunityAuthenticationRequired();
}
