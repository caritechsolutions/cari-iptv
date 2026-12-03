import 'package:intl/intl.dart';

import '../../../core/network/api_client.dart';
import '../../../core/util/json.dart';
import '../../../models/epg.dart';

/// `/epg` endpoints. Times are treated as UTC (docs/API_DISCOVERY.md §6).
class EpgRepository {
  EpgRepository(this._api);
  final ApiClient _api;

  static String formatDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  /// Grouped guide for all channels. Without [date]: −3 h … +24 h, or
  /// further back with [pastHours] (for replaying what has aired).
  Future<List<EpgChannelSchedule>> guide({DateTime? date, int limit = 2000, bool preferCache = false, int? pastHours}) async {
    final res = await _api.get('/epg', cacheScope: 'epg', preferCache: preferCache, query: {
      if (date != null) 'date': formatDate(date),
      'limit': limit,
      if (pastHours != null) 'past_hours': pastHours,
    });
    return res.envelope.dataAsList.map(EpgChannelSchedule.fromJson).toList(growable: false);
  }

  /// Where a channel plays from a past moment. The server chooses the mode:
  /// `startover` begins at [start] and carries on into live TV; `catchup` (an
  /// [end] that has passed) is a finished recording with a seek bar. The app
  /// never builds this address itself, so access control can live server-side.
  Future<({String url, String mode, List<String> fallbacks})> timeshift(int channelId, {required DateTime start, DateTime? end}) async {
    final res = await _api.get('/channels/$channelId/timeshift', query: {
      'start': start.toUtc().millisecondsSinceEpoch ~/ 1000,
      if (end != null) 'end': end.toUtc().millisecondsSinceEpoch ~/ 1000,
    });
    final j = res.envelope.dataAsJson;
    return (url: asString(j['url']), mode: asString(j['mode']), fallbacks: asUrlList(j['fallback_urls']));
  }

  /// Flat programme list for one channel (limit fixed at 200 server-side).
  Future<List<EpgProgramme>> channel(int channelId, {DateTime? date}) async {
    final res = await _api.get('/epg/$channelId', cacheScope: 'epg', query: {
      if (date != null) 'date': formatDate(date),
    });
    return res.envelope.dataAsList.map((p) => EpgProgramme.fromJson(p, channelId: channelId)).toList(growable: false);
  }
}
