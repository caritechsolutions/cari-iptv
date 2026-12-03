/// Pure model for the TV guide, mirroring the web player's live page
/// (`public/assets/js/player/app.js`: generatePlaceholderEpg, buildEpgMap,
/// renderEpgGrid):
///
/// - missing guide data is filled with one-hour placeholder blocks
///   `<Channel> Content` / `Regular programming on <Channel>` from three hours
///   ago (local, on the hour) to 24 hours ahead: a full schedule for channels
///   without data, and clipped blocks in every gap between real programmes,
///   so every channel has continuous coverage (the web only fills channels
///   without data);
/// - the grid window starts two hours ago, floored to :00/:30 local, and
///   spans [windowHours]; time columns are 30 minutes at [pxPerMinute]. When
///   channels keep recordings (timeshift) the window reaches back as far as
///   they can be replayed, up to a day ([guideBackHours]), like the web;
/// - now/next come from the same programme list, placeholders included.
///
/// Every programme, real or placeholder, carries exact start and end times so
/// time-shifting can later start from any block without reworking the guide.
library;

import '../../../models/channel.dart';
import '../../../models/epg.dart';

const int windowHours = 8;
const int slotMinutes = 30;
const double pxPerMinute = 7;

/// How far back the guide reaches without timeshift, and the most it ever does.
const int defaultBackHours = 2;
const int maxBackHours = 24;

/// How far back the guide should reach: two hours, or as far as a channel can
/// be replayed (up to a day). Same rule as the web player's epgBackHoursFor.
int guideBackHours(Iterable<Channel> channels) {
  var h = defaultBackHours;
  for (final c in channels) {
    if (c.timeshiftHours > h) h = c.timeshiftHours;
  }
  return h > maxBackHours ? maxBackHours : h;
}

/// Coverage range of placeholder blocks: three hours ago (local, on the
/// hour) to 24 hours ahead, as the web's 27 hourly blocks. With a longer
/// [backHours] it starts an hour before the guide window does.
({DateTime from, DateTime to}) placeholderRange(DateTime now, {int backHours = defaultBackHours}) {
  final local = now.toLocal();
  final back = backHours + 1 < 3 ? 3 : backHours + 1;
  final from = DateTime(local.year, local.month, local.day, local.hour - back);
  return (from: from, to: from.add(Duration(hours: back + 24)));
}

EpgProgramme _placeholder(Channel channel, DateTime start, DateTime end) => EpgProgramme(
      id: 0,
      channelId: channel.id,
      title: '${channel.name} Content',
      description: 'Regular programming on ${channel.name}',
      start: start.toUtc(),
      end: end.toUtc(),
      category: channel.categoryName ?? 'General',
      isPlaceholder: true,
    );

/// Hour-aligned placeholder blocks covering [from, to) (local times). The
/// first and last blocks are clipped to the range so a gap between two real
/// programmes is filled exactly, edge to edge.
List<EpgProgramme> placeholderBlocks(Channel channel, DateTime from, DateTime to) {
  final out = <EpgProgramme>[];
  var cursor = DateTime(from.year, from.month, from.day, from.hour);
  while (cursor.isBefore(to)) {
    final next = cursor.add(const Duration(hours: 1));
    final start = cursor.isBefore(from) ? from : cursor;
    final end = next.isAfter(to) ? to : next;
    if (end.isAfter(start)) out.add(_placeholder(channel, start, end));
    cursor = next;
  }
  return out;
}

/// 27 one-hour blocks from three hours ago (local time, on the hour), for a
/// channel with no guide data at all.
List<EpgProgramme> placeholderSchedule(Channel channel, DateTime now, {int backHours = defaultBackHours}) {
  final range = placeholderRange(now, backHours: backHours);
  return placeholderBlocks(channel, range.from, range.to);
}

/// Real programmes (sorted, with times) plus placeholder blocks in every gap
/// across [placeholderRange], so the channel has continuous coverage: before
/// the first programme, between programmes, and after the last one.
/// Overlapping real programmes are kept as they are.
List<EpgProgramme> fillGaps(Channel channel, List<EpgProgramme> real, DateTime now, {int backHours = defaultBackHours}) {
  final range = placeholderRange(now, backHours: backHours);
  final out = <EpgProgramme>[];
  var cursor = range.from;
  for (final p in real) {
    final start = p.start!.toLocal();
    final end = p.end!.toLocal();
    if (start.isAfter(cursor)) out.addAll(placeholderBlocks(channel, cursor, start.isBefore(range.to) ? start : range.to));
    out.add(p);
    if (end.isAfter(cursor)) cursor = end;
  }
  if (cursor.isBefore(range.to)) out.addAll(placeholderBlocks(channel, cursor, range.to));
  return out;
}

/// Programmes per channel id, sorted by start: real guide rows (with times)
/// with every gap filled by placeholder blocks, or a full placeholder
/// schedule for channels without any data.
Map<int, List<EpgProgramme>> buildGuideMap(List<Channel> channels, List<EpgChannelSchedule> guide, DateTime now, {int backHours = defaultBackHours}) {
  final byChannel = {for (final s in guide) s.channelId: s.programmes.where((p) => p.hasTimes).toList()..sort((a, b) => a.start!.compareTo(b.start!))};
  return {
    for (final ch in channels) ch.id: fillGaps(ch, byChannel[ch.id] ?? const [], now, backHours: backHours),
  };
}

/// Programme airing at [now] and the first one starting after it.
({EpgProgramme? now, EpgProgramme? next}) nowAndNext(List<EpgProgramme> programmes, DateTime now) {
  EpgProgramme? current;
  EpgProgramme? next;
  for (final p in programmes) {
    if (current == null && p.isAiringAt(now)) current = p;
    if (next == null && p.isFutureAt(now)) next = p;
  }
  return (now: current, next: next);
}

/// The visible time range of the grid and its pixel mapping.
class GuideWindow {
  GuideWindow._(this.start, this.end);

  /// [backHours] before [now] (two by default), floored to :00 / :30 local.
  /// It spans [hours] with the default reach; a longer reach back adds to the
  /// length, so the part ahead of now stays the same.
  factory GuideWindow.around(DateTime now, {int hours = windowHours, int backHours = defaultBackHours}) {
    final local = now.toLocal();
    final base = DateTime(local.year, local.month, local.day, local.hour, local.minute < 30 ? 0 : 30).subtract(Duration(hours: backHours));
    return GuideWindow._(base, base.add(Duration(hours: hours - defaultBackHours + backHours)));
  }

  /// Local times.
  final DateTime start;
  final DateTime end;

  Duration get length => end.difference(start);
  double get width => length.inMinutes * pxPerMinute;

  /// Column boundaries every [slotMinutes].
  List<DateTime> get slots => [for (var t = start; t.isBefore(end); t = t.add(const Duration(minutes: slotMinutes))) t];

  /// X position of a moment inside the window (clamped).
  double xFor(DateTime t) {
    final minutes = t.toLocal().difference(start).inSeconds / 60;
    return (minutes * pxPerMinute).clamp(0, width);
  }

  bool contains(EpgProgramme p) => p.hasTimes && p.end!.toLocal().isAfter(start) && p.start!.toLocal().isBefore(end);

  /// Left edge and width of a programme block, clipped to the window.
  ({double left, double width}) blockFor(EpgProgramme p) {
    final left = xFor(p.start!);
    final right = xFor(p.end!);
    return (left: left, width: right - left);
  }
}
