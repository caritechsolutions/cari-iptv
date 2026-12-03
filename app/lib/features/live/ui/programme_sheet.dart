import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/widgets/cards.dart';
import '../../../models/channel.dart';
import '../../../models/epg.dart';
import '../../player/ui/play_helpers.dart';
import '../../player/ui/playback_request.dart';
import '../../repositories.dart';

/// Whether [p] can be played from its start on [channel] at [now].
bool canReplay(EpgProgramme p, Channel? channel, DateTime now) {
  final hours = channel?.timeshiftHours ?? 0;
  if (hours <= 0 || !p.hasTimes) return false;
  final oldest = now.subtract(Duration(hours: hours)).add(const Duration(minutes: 2));
  return p.start!.isBefore(now) && !p.start!.isBefore(oldest);
}

/// The player request for [p] on [channel] from the address the server gave.
/// It carries the programme's times so the player can mark it in the schedule.
PlaybackRequest replayRequest(Channel channel, EpgProgramme p, ({String url, String mode, List<String> fallbacks}) t) => PlaybackRequest(
      contentType: 'timeshift',
      contentId: channel.id,
      title: p.title,
      subtitle: channel.name,
      streamUrl: t.url,
      fallbackUrls: t.fallbacks,
      logoUrl: channel.logoUrl,
      channelId: channel.id,
      categoryId: channel.categoryId,
      replayStart: p.start,
      replayEnd: p.end,
      // start-over is a growing stream: ask for its beginning, not the live edge
      resumeFromSeconds: t.mode == 'startover' ? 1 : null,
    );

Future<void> _replay(BuildContext context, WidgetRef ref, Channel channel, EpgProgramme p, {required bool replace}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final t = await ref.read(epgRepositoryProvider).timeshift(channel.id, start: p.start!, end: p.end);
    if (t.url.isEmpty) throw StateError('no address');
    if (!context.mounted) return;
    await playWithGate(context, ref, replace: replace, card: channel.toCard(), request: replayRequest(channel, p, t));
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('That programme is not available to replay.')));
  }
}

/// Details of one guide block (real programme or placeholder): exact start and
/// end, duration, category, description, and "Watch now" while it airs.
///
/// This is the tap target for every block. Time-shifting (watch from this
/// block's start) plugs in here: the block already carries exact
/// `programme.start` / `programme.end`, so a future "Watch from HH:mm"
/// action only needs a stream URL with a start offset — the guide itself
/// does not change.
/// [showWatch] false hides "Watch now" (inside the player the channel is
/// already playing).
///
/// On a channel with timeshift, a block that has begun and is no older than
/// the channel keeps can be played from its start: "Restart" while it airs
/// (start-over), "Watch from the start" once it has finished (catch-up).
///
/// The player passes [onReplay] to play the block in place (the schedule
/// stays under the video), and [onWatchLive] while a replay is playing so the
/// airing block offers the way back to live TV.
///
/// The sheet is as tall as its content, never taller than most of the screen
/// (a long description scrolls), and its buttons stay above the system
/// navigation bar.
void showProgrammeSheet(
  BuildContext context,
  WidgetRef ref,
  EpgProgramme programme,
  Channel? channel, {
  bool showWatch = true,
  void Function(Channel channel, EpgProgramme programme)? onReplay,
  VoidCallback? onWatchLive,
}) {
  final p = programme;
  final now = DateTime.now().toUtc();
  final dayFmt = DateFormat('EEE d MMM');
  final timeFmt = DateFormat.Hm();
  final airing = p.isAiringAt(now);
  final replayable = canReplay(p, channel, now);
  final when = p.hasTimes ? '${dayFmt.format(p.start!.toLocal())} · ${timeFmt.format(p.start!.toLocal())} – ${timeFmt.format(p.end!.toLocal())} · ${p.duration.inMinutes} min' : null;

  void replay(BuildContext ctx) {
    Navigator.pop(ctx);
    if (onReplay != null) {
      onReplay(channel!, p);
    } else {
      _replay(context, ref, channel!, p, replace: !showWatch);
    }
  }

  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
        child: SingleChildScrollView(
          key: const Key('programme-sheet'),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.title, style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text([if (channel != null) channel.name, if (p.category != null && p.category!.isNotEmpty) p.category!].join(' · '), style: const TextStyle(color: Colors.white54, fontSize: 12)),
              if (when != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(when, key: const Key('programme-when'), style: const TextStyle(color: Colors.white70, fontSize: 13))),
              if (p.description != null && p.description!.isNotEmpty) ...[const SizedBox(height: 12), Text(p.description!, style: const TextStyle(color: Colors.white70, height: 1.4))],
              if (p.isPlaceholder) ...[
                const SizedBox(height: 8),
                const Text('No programme information for this slot.', style: TextStyle(color: Colors.white38, fontSize: 12)),
              ],
              if (showWatch && channel != null && airing) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    openCard(context, ref, channel.toCard());
                  },
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Watch now'),
                ),
              ],
              if (onWatchLive != null && airing) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('programme-live'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    onWatchLive();
                  },
                  icon: const Icon(Icons.sensors_rounded),
                  label: const Text('Watch live'),
                ),
              ],
              if (channel != null && replayable) ...[
                const SizedBox(height: 12),
                if (airing)
                  OutlinedButton.icon(key: const Key('programme-restart'), onPressed: () => replay(ctx), icon: const Icon(Icons.replay_rounded), label: const Text('Restart'))
                else
                  FilledButton.icon(key: const Key('programme-replay'), onPressed: () => replay(ctx), icon: const Icon(Icons.play_arrow_rounded), label: const Text('Watch from the start')),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
