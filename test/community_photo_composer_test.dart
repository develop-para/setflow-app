import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image_lib;
import 'package:setflow/app_state.dart';
import 'package:setflow/data/community_repository.dart';
import 'package:setflow/screens/member_social_detail_screens.dart';
import 'package:setflow/services/auth_service.dart';
import 'package:setflow/services/community_photo_renderer.dart';
import 'package:setflow/services/post_media_picker.dart';
import 'package:setflow/theme.dart';

void main() {
  for (final source in PostMediaSource.values) {
    testWidgets('$source previews and publishes the photo without overlays', (
      tester,
    ) async {
      final media = _photo();
      final picker = _Picker(media);
      final repository = _Repository();
      await _openComposer(tester, repository, picker: picker);

      await _pick(tester, source);
      expect(picker.sources, [source]);
      final preview = find.byType(Image);
      final previewImage = tester.widget<Image>(preview);
      expect(previewImage.fit, BoxFit.contain);
      expect(
        (previewImage.image as MemoryImage).bytes,
        orderedEquals(media.bytes),
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter is CommunityPhotoOverlayPainter,
        ),
        findsNothing,
      );
      expect(find.byType(FilterChip), findsNothing);
      expect(
        tester.getTopLeft(find.text('사진 변경')).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(preview).dy),
      );

      await tester.tap(find.text('게시'));
      await tester.pumpAndSettle();

      expect(repository.inputs, hasLength(1));
      final input = repository.inputs.single;
      expect(input.media, same(media));
      expect(input.activeOverlays, isEmpty);
      expect(find.byType(SocialPostComposerScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('replacing the preview publishes the newly selected photo', (
    tester,
  ) async {
    final media = _photo();
    final replacement = _photo(fileName: 'replacement.png', red: 100);
    final picker = _Picker(media);
    final repository = _Repository();
    await _openComposer(tester, repository, picker: picker);
    await _pick(tester, PostMediaSource.gallery);
    await tester.tap(find.text('사진 변경'));
    await tester.pumpAndSettle();
    picker.pending = Future.value(replacement);
    await tester.tap(find.text('카메라로 촬영'));
    await tester.pumpAndSettle();
    expect(picker.sources, [PostMediaSource.gallery, PostMediaSource.camera]);

    await tester.tap(find.text('게시'));
    await tester.pumpAndSettle();

    expect(repository.inputs.single.media, same(replacement));
    expect(repository.inputs.single.activeOverlays, isEmpty);
  });

  testWidgets('a pending photo selection cannot publish without that photo', (
    tester,
  ) async {
    final pending = Completer<CommunityPostMedia?>();
    final picker = _Picker(_photo())..pending = pending.future;
    final repository = _Repository();
    await _openComposer(tester, repository, picker: picker);
    await tester.enterText(find.byType(TextFormField), '사진과 함께 남길 기록');
    await tester.tap(find.text('촬영'));
    await tester.pump();
    await tester.tap(find.text('게시'));
    await tester.pump();
    expect(repository.inputs, isEmpty);

    pending.complete(picker.media);
    await tester.pumpAndSettle();
    await tester.tap(find.text('게시'));
    await tester.pumpAndSettle();
    expect(repository.inputs, hasLength(1));
    expect(repository.inputs.single.content, '사진과 함께 남길 기록');
    expect(repository.inputs.single.media, same(picker.media));
  });

  testWidgets('uploading locks the draft and prevents duplicate posts', (
    tester,
  ) async {
    final media = _photo();
    final pending = Completer<void>();
    final repository = _Repository()..pending = pending.future;
    await _openComposer(tester, repository, picker: _Picker(media));
    await _pick(tester, PostMediaSource.gallery);
    await tester.enterText(find.byType(TextFormField), '한 번만 게시할 기록');
    await tester.tap(find.text('게시'));
    await tester.pump();
    expect(repository.inputs.single.media, same(media));
    expect(
      tester.widget<TextFormField>(find.byType(TextFormField)).enabled,
      isFalse,
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
    expect(
      tester
          .widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>))
          .onSelectionChanged,
      isNull,
    );
    await tester.tap(find.text('게시'));
    await tester.pump();
    expect(repository.inputs, hasLength(1));

    pending.complete();
    await tester.pumpAndSettle();
    expect(repository.inputs, hasLength(1));
    expect(repository.inputs.single.content, '한 번만 게시할 기록');
  });

  testWidgets('an upload failure retains the photo and draft for retry', (
    tester,
  ) async {
    final media = _photo();
    final repository = _Repository()
      ..error = const CommunityOperationException('사진을 저장하지 못했어요.');
    await _openComposer(tester, repository, picker: _Picker(media));
    await _pick(tester, PostMediaSource.gallery);
    await tester.enterText(find.byType(TextFormField), '실패해도 보존할 운동 기록');
    await tester.tap(find.text('게시'));
    await tester.pump();
    expect(repository.inputs, hasLength(1));
    expect(find.text('사진을 저장하지 못했어요.'), findsOneWidget);
    expect(find.byType(SocialPostComposerScreen), findsOneWidget);
    expect(find.text('사진 변경'), findsOneWidget);
    expect(_draft(tester), '실패해도 보존할 운동 기록');

    repository.error = null;
    await tester.tap(find.text('게시'));
    await tester.pumpAndSettle();
    expect(repository.inputs, hasLength(2));
    expect(repository.inputs.last.content, '실패해도 보존할 운동 기록');
    expect(repository.inputs.last.media, same(media));
    expect(find.byType(SocialPostComposerScreen), findsNothing);
  });

  testWidgets('the post keeps the workout summary captured at submission', (
    tester,
  ) async {
    final media = _photo();
    final pending = Completer<void>();
    final repository = _Repository()..pending = pending.future;
    final state = await _openComposer(
      tester,
      repository,
      picker: _Picker(media),
    );
    final day = state.dateOnly(DateTime.now());
    final nextSet = WorkoutSetEntry(number: 2, weight: 50, reps: 10);
    state.sessions[day] = WorkoutSession(
      date: day,
      exercises: [
        WorkoutExercise(
          id: 'live-workout',
          template: state.exercises.firstWhere(
            (exercise) => !exercise.isCardio,
          ),
          sets: [
            WorkoutSetEntry(number: 1, weight: 50, reps: 10, completed: true),
            nextSet,
          ],
        ),
      ],
    );
    await _pick(tester, PostMediaSource.gallery);
    final snapshot = state.todayWorkoutMetric;
    await tester.tap(find.text('게시'));
    await tester.pump();
    expect(repository.inputs.single.metric, snapshot);
    expect(repository.inputs.single.media, same(media));
    expect(repository.inputs.single.activeOverlays, isEmpty);

    // A set completed during upload should not change the saved summary.
    nextSet.completed = true;
    expect(state.todayWorkoutMetric, isNot(snapshot));
    pending.complete();
    await tester.pumpAndSettle();

    expect(repository.inputs, hasLength(1));
    expect(state.communityPosts.single.metric, snapshot);
  });

  testWidgets(
    'changing accounts during selection cannot publish the previous draft',
    (tester) async {
      final media = _photo();
      final pending = Completer<CommunityPostMedia?>();
      final picker = _Picker(media)..pending = pending.future;
      final repository = _Repository();
      final state = await _openComposer(tester, repository, picker: picker);
      await tester.enterText(find.byType(TextFormField), '사진과 함께 남길 기록');
      await tester.tap(find.text('촬영'));
      await tester.pump();
      expect(picker.sources, [PostMediaSource.camera]);

      Auth.use(const _Auth('other-member'));
      state.handleExternalAuthSignedOut();
      await tester.pump();
      pending.complete(media);
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      await tester.tap(find.text('게시'));
      await tester.pump();
      expect(repository.inputs, isEmpty);
      expect(state.communityPosts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('turning off workout attachment keeps the same photo', (
    tester,
  ) async {
    final media = _photo();
    final repository = _Repository();
    await _openComposer(tester, repository, picker: _Picker(media));
    await _pick(tester, PostMediaSource.gallery);
    final attachment = find.byType(SwitchListTile);
    await tester.ensureVisible(attachment);
    await tester.tap(attachment);
    await tester.pump();
    await tester.tap(find.text('게시'));
    await tester.pumpAndSettle();
    final input = repository.inputs.single;
    expect(input.media, same(media));
    expect(input.metric, '일상 기록');
    expect(input.routineName, isNull);
    expect(input.activeOverlays, isEmpty);
  });

  testWidgets('changing accounts during upload keeps the new feed empty', (
    tester,
  ) async {
    final pending = Completer<void>();
    final repository = _Repository()..pending = pending.future;
    final state = await _openComposer(
      tester,
      repository,
      picker: _Picker(_photo()),
    );
    await _pick(tester, PostMediaSource.gallery);
    await tester.tap(find.text('게시'));
    await tester.pump();
    expect(repository.inputs, hasLength(1));

    Auth.use(const _Auth('other-member'));
    state.handleExternalAuthSignedOut();
    await tester.pump();
    pending.complete();
    await tester.pumpAndSettle();
    expect(repository.inputs, hasLength(1));
    expect(state.communityPosts, isEmpty);
    expect(find.byType(SocialPostComposerScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<AppState> _openComposer(
  WidgetTester tester,
  _Repository repository, {
  required PostMediaPicker picker,
}) async {
  Auth.use(const _Auth('photo-author'));
  addTearDown(Auth.reset);
  await tester.binding.setSurfaceSize(const Size(432, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final state = AppState(communityRepository: repository);
  await state.initialize();
  addTearDown(state.dispose);
  await tester.pumpWidget(
    AppScope(
      notifier: state,
      child: MaterialApp(
        theme: SetflowTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => SocialPostComposerScreen(mediaPicker: picker),
                ),
              ),
              child: const Text('사진 글 쓰기'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('사진 글 쓰기'));
  await tester.pumpAndSettle();
  return state;
}

Future<void> _pick(WidgetTester tester, PostMediaSource source) async {
  await tester.tap(find.text(source == PostMediaSource.camera ? '촬영' : '갤러리'));
  await tester.pumpAndSettle();
}

String _draft(WidgetTester tester) =>
    tester.widget<TextFormField>(find.byType(TextFormField)).controller!.text;

CommunityPostMedia _photo({String fileName = 'my-workout.png', int red = 170}) {
  final source = image_lib.Image(width: 640, height: 480);
  image_lib.fill(source, color: image_lib.ColorRgb8(red, 80, 50));
  return CommunityPostMedia(
    bytes: Uint8List.fromList(image_lib.encodePng(source)),
    fileName: fileName,
    contentType: 'image/png',
  );
}

class _Picker implements PostMediaPicker {
  _Picker(this.media);

  final CommunityPostMedia media;
  final sources = <PostMediaSource>[];
  Future<CommunityPostMedia?>? pending;

  @override
  Future<CommunityPostMedia?> pick(PostMediaSource source) async {
    sources.add(source);
    return pending == null ? media : await pending!;
  }

  @override
  Future<CommunityPostMedia?> recoverLostImage() async => null;
}

class _Repository implements CommunityRepository {
  final inputs = <CreateCommunityPostInput>[];
  Object? error;
  Future<void>? pending;

  @override
  Future<CommunityPostRecord> createPost(CreateCommunityPostInput input) async {
    inputs.add(input);
    if (error != null) throw error!;
    if (pending != null) await pending!;
    return CommunityPostRecord(
      post: CommunityPost(
        id: 'photo-${inputs.length}',
        author: '사진 작성자',
        content: input.content,
        metric: input.metric,
        createdAt: DateTime(2026, 10, 18),
        visualKey: input.visualKey,
        color: SetflowColors.teal,
        imageUrl: 'https://example.com/uploaded.jpg',
        activeOverlays: input.activeOverlays,
        isMine: true,
      ),
      authorUserId: 'photo-author',
    );
  }

  @override
  Future<List<CommunityPostRecord>> fetchPosts({
    int limit = 50,
    int offset = 0,
  }) async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Auth implements AuthService {
  const _Auth(this.id);

  final String id;

  @override
  AuthUser get currentUser => AuthUser(id: id, displayName: '사진 작성자');

  @override
  bool get hasAuthenticatedUser => true;

  @override
  String get currentDisplayName => currentUser.displayName;

  @override
  Stream<AuthChange> get authChanges => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
