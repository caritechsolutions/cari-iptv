import 'package:cari_tv/core/util/json.dart';
import 'package:cari_tv/features/live/ui/programme_sheet.dart';
import 'package:cari_tv/features/player/ui/playback_request.dart';
import 'package:cari_tv/models/channel.dart';
import 'package:cari_tv/models/epg.dart';
import 'package:flutter_test/flutter_test.dart';

Channel channel({Object? hours}) => Channel.fromJson({'id': 7, 'name': 'One', 'slug': 'one', 'stream_url': 'https://pack/one/live/master.m3u8', 'timeshift_hours': hours});

EpgProgramme programme(DateTime start, DateTime end) => EpgProgramme(id: 1, channelId: 7, title: 'News', description: null, start: start, end: end, category: null);

void main() {
  final now = DateTime.utc(2026, 12, 1, 20);

  test('a channel reports its timeshift hours, 0 when absent', () {
    expect(channel(hours: 24).timeshiftHours, 24);
    expect(channel(hours: '6').timeshiftHours, 6);
    expect(channel().timeshiftHours, 0);
  });

  test('a programme that has begun within the window can be replayed', () {
    final ch = channel(hours: 24);
    // on air
    expect(canReplay(programme(now.subtract(const Duration(minutes: 10)), now.add(const Duration(minutes: 20))), ch, now), isTrue);
    // finished an hour ago
    expect(canReplay(programme(now.subtract(const Duration(hours: 2)), now.subtract(const Duration(hours: 1))), ch, now), isTrue);
  });

  test('not yet started, too old, or no timeshift: no replay', () {
    final ch = channel(hours: 2);
    expect(canReplay(programme(now.add(const Duration(minutes: 5)), now.add(const Duration(minutes: 35))), ch, now), isFalse);
    expect(canReplay(programme(now.subtract(const Duration(hours: 3)), now.subtract(const Duration(hours: 2, minutes: 30))), ch, now), isFalse);
    expect(canReplay(programme(now.subtract(const Duration(minutes: 10)), now.add(const Duration(minutes: 20))), channel(), now), isFalse);
    expect(canReplay(programme(now.subtract(const Duration(minutes: 10)), now.add(const Duration(minutes: 20))), null, now), isFalse);
  });

  test('replayed TV is not live and keeps the channel id', () {
    const req = PlaybackRequest(contentType: 'timeshift', contentId: 7, title: 'News', streamUrl: 'https://pack/one/from-1/master.m3u8', channelId: 7);
    expect(req.isLive, isFalse);
    expect(req.copyWith(resumeFromSeconds: 1).resumeFromSeconds, 1);
  });

  test('a request carries the other edges and keeps them across copies', () {
    const req = PlaybackRequest(contentType: 'timeshift', contentId: 7, title: 'News', streamUrl: 'https://e1/t/x/one/from-1/master.m3u8', fallbackUrls: ['https://e2/t/x/one/from-1/master.m3u8']);
    expect(req.copyWith(resumeFromSeconds: 5).fallbackUrls, ['https://e2/t/x/one/from-1/master.m3u8']);
    final next = req.copyWith(streamUrl: req.fallbackUrls.first, fallbackUrls: req.fallbackUrls.sublist(1));
    expect(next.streamUrl, 'https://e2/t/x/one/from-1/master.m3u8');
    expect(next.fallbackUrls, isEmpty);
    expect(PlaybackRequest.channel(id: 1, title: 'One', streamUrl: 'https://x/live.m3u8').fallbackUrls, isEmpty);
  });

  test('fallback addresses from the server: only real, non-empty strings', () {
    expect(asStringList(['https://a', '', 5, null, 'https://b']), ['https://a', 'https://b']);
    expect(asStringList(null), isEmpty);
    expect(asStringList('https://a'), isEmpty);
  });
}
