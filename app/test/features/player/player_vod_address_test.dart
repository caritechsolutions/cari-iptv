// Movies and episodes play from the address the server gives (an edge chosen
// for the viewer), not from the address in the listing.
import 'package:cari_tv/core/network/api_exception.dart';
import 'package:cari_tv/features/auth/state/auth_notifier.dart';
import 'package:cari_tv/features/player/ui/playback_request.dart';
import 'package:cari_tv/features/player/ui/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/test_harness.dart';

const _listed = 'https://vod1.example.com/content/movie-7/master.m3u8';
const _edge = 'https://edge1.example.com:8843/t/TOKEN/vod1_movie-7/master.m3u8';
const _edge2 = 'https://edge2.example.com:8843/t/TOKEN/vod1_movie-7/master.m3u8';

void main() {
  late FakeVideoPlayerPlatform video;
  late TestRepos repos;

  setUp(() {
    video = installPlatformFakes();
    repos = TestRepos();
    when(() => repos.userContent.saveProgress(
          contentType: any(named: 'contentType'),
          contentId: any(named: 'contentId'),
          progress: any(named: 'progress'),
          duration: any(named: 'duration'),
        )).thenAnswer((_) async {});
  });

  Future<void> open(WidgetTester tester, PlaybackRequest request) async {
    tester.view.physicalSize = const Size(400, 800); // a phone held upright
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: testOverrides(auth: const AuthSignedIn(testUser), repos: repos),
      child: MaterialApp(home: PlayerScreen(request: request)),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('a movie plays from the address the server gives', (tester) async {
    when(() => repos.content.playVod('movie', 7)).thenAnswer((_) async => (url: _edge, fallbacks: <String>[_edge2]));
    await open(tester, const PlaybackRequest(contentType: 'movie', contentId: 7, title: 'Test movie', streamUrl: _listed, durationHint: 5400));
    expect(video.createdUrls.last, _edge);
    verify(() => repos.content.playVod('movie', 7)).called(1);
  });

  testWidgets('an episode asks for its own address', (tester) async {
    when(() => repos.content.playVod('episode', 31)).thenAnswer((_) async => (url: _edge, fallbacks: <String>[]));
    await open(tester, const PlaybackRequest(contentType: 'episode', contentId: 31, title: 'Show', subtitle: 'S1E1', streamUrl: _listed));
    expect(video.createdUrls.last, _edge);
  });

  testWidgets('a server that cannot be asked: the address in the listing is played', (tester) async {
    when(() => repos.content.playVod('movie', 7)).thenThrow(const ApiException(code: ApiException.codeNetwork, message: 'offline'));
    await open(tester, const PlaybackRequest(contentType: 'movie', contentId: 7, title: 'Test movie', streamUrl: _listed));
    expect(video.createdUrls.last, _listed);
  });

  testWidgets('a movie the server refuses does not play and shows the server\'s sentence', (tester) async {
    when(() => repos.content.playVod('movie', 7)).thenThrow(const ApiException(code: 'GEO_BLOCKED', message: 'This is not available in your country.', statusCode: 403));
    await open(tester, const PlaybackRequest(contentType: 'movie', contentId: 7, title: 'Test movie', streamUrl: _listed));
    expect(video.createdUrls, isEmpty);
    expect(find.text('This is not available in your country.'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a trailer or a title with no address on a server is not asked about', (tester) async {
    await open(tester, const PlaybackRequest(contentType: 'trailer', contentId: 7, title: 'Trailer', streamUrl: 'https://example.com/trailer.mp4'));
    verifyNever(() => repos.content.playVod(any(), any()));
    expect(video.createdUrls.last, 'https://example.com/trailer.mp4');
  });
}
