import 'dart:async';
import 'dart:convert';
import 'package:archive/archive.dart' as arc;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Collegamento al coach: lo storico va, compresso, nel repo GitHub privato del coach
/// (clienti/<id>.gz) e GymCoach lo legge in tempo reale. Il collegamento arriva nella scheda
/// del coach e resta solo in prefs (mai nella scheda: «Condividi scheda» non lo passa agli amici).
const kCoachSyncKey = 'coach_sync';

/// {'repo','token','id'} dalla busta della scheda coach ({'routine', 'sync'}), null se manca o è malformato.
Map<String, String>? coachLinkFrom(dynamic envelope) {
  if (envelope is! Map || envelope['sync'] is! Map) return null;
  final s = envelope['sync'] as Map;
  final repo = '${s['repo'] ?? ''}', token = '${s['token'] ?? ''}', id = '${s['id'] ?? ''}';
  if (!RegExp(r'^[\w-]+/[\w-][\w.-]*$').hasMatch(repo) || token.isEmpty || !RegExp(r'^[\w-]+$').hasMatch(id)) {
    return null;
  }
  return {'repo': repo, 'token': token, 'id': id};
}

Future<Map<String, String>?> coachLinkSaved() async {
  final raw = (await SharedPreferences.getInstance()).getString(kCoachSyncKey);
  return raw == null ? null : coachLinkFrom({'sync': jsonDecode(raw)});
}

Uri _fileUrl(Map<String, String> l) =>
    Uri.https('api.github.com', '/repos/${l['repo']}/contents/clienti/${l['id']}.gz');

Map<String, String> _headers(Map<String, String> l) => {
  'Authorization': 'Bearer ${l['token']}',
  'Accept': 'application/vnd.github+json',
};

Future<void> coachLinkSave(Map<String, String> link) async {
  final p = await SharedPreferences.getInstance();
  await p.setString(kCoachSyncKey, jsonEncode(link));
  for (final k in ['coach_sync_sha', 'coach_plan_at', 'coach_plan_etag']) {
    await p.remove(k);
  }
  await p.setBool('coach_sync_dirty', true);
  unawaited(coachSyncPush());
}

/// Scollega e cancella il file dal repo del coach (best effort: offline resta lì).
Future<void> coachLinkRemove() async {
  final p = await SharedPreferences.getInstance();
  final l = await coachLinkSaved();
  for (final k in [kCoachSyncKey, 'coach_sync_sha', 'coach_sync_dirty', 'coach_plan_at', 'coach_plan_etag']) {
    await p.remove(k);
  }
  if (l == null) return;
  try {
    final g = await http.get(_fileUrl(l), headers: _headers(l));
    if (g.statusCode != 200) return;
    final req = http.Request('DELETE', _fileUrl(l))
      ..headers.addAll(_headers(l))
      ..body = jsonEncode({'message': 'scollegato ${l['id']}', 'sha': jsonDecode(g.body)['sha']});
    await req.send();
  } catch (_) {}
}

Timer? _pushTimer;
bool _pushing = false, _again = false;

/// Dopo ogni salvataggio dello storico: segna da inviare e invia dopo 20 s di quiete
/// (durante l'allenamento non fa un commit a ogni serie).
Future<void> coachSyncSchedule() async {
  final p = await SharedPreferences.getInstance();
  if (p.getString(kCoachSyncKey) == null) return;
  await p.setBool('coach_sync_dirty', true);
  _pushTimer?.cancel();
  _pushTimer = Timer(const Duration(seconds: 20), coachSyncPush);
}

/// All'avvio: reinvia se l'ultimo invio non è riuscito (offline, app chiusa prima del timer).
Future<void> coachSyncResume() async {
  if ((await SharedPreferences.getInstance()).getBool('coach_sync_dirty') == true) await coachSyncPush();
}

/// Carica lo storico intero (stesso contenuto del .gymlog) su clienti/<id>.gz.
/// ponytail: file intero a ogni invio, ok finché lo storico gzip resta sotto qualche MB.
Future<void> coachSyncPush() async {
  if (_pushing) {
    _again = true;
    return;
  }
  _pushing = true;
  try {
    final p = await SharedPreferences.getInstance();
    final l = await coachLinkSaved();
    if (l == null) return;
    final name = (p.getString('athlete_name') ?? '').trim();
    final body = utf8.encode(jsonEncode({
      if (name.isNotEmpty) 'clientName': name,
      'syncedAt': DateTime.now().toIso8601String(),
      'logs': jsonDecode(p.getString('client_history') ?? '[]'),
    }));
    final content = base64Encode(arc.GZipEncoder().encode(body));
    Future<http.Response> put(String? sha) => http.put(
      _fileUrl(l),
      headers: _headers(l),
      body: jsonEncode({'message': 'sync ${l['id']}', 'content': content, if (sha != null) 'sha': sha}),
    );
    var r = await put(p.getString('coach_sync_sha'));
    if (r.statusCode == 409 || r.statusCode == 422) {
      // sha mancante o vecchio (reinstallazione, secondo telefono): rilegge quello attuale
      final g = await http.get(_fileUrl(l), headers: _headers(l));
      r = await put(g.statusCode == 200 ? jsonDecode(g.body)['sha'] as String? : null);
    }
    if (r.statusCode == 200 || r.statusCode == 201) {
      await p.setString('coach_sync_sha', jsonDecode(r.body)['content']['sha'] as String);
      await p.setBool('coach_sync_dirty', false);
    }
  } catch (_) {
    // offline o token scaduto: resta dirty, riprova al prossimo salvataggio o avvio
  } finally {
    _pushing = false;
    if (_again) {
      _again = false;
      unawaited(coachSyncPush());
    }
  }
}

/// Scheda aggiornata dal coach (schede/<id>.json, la scrive GymCoach): se è cambiata dall'ultima
/// applicata la passa ad [apply], che ritorna false per rimandare (es. allenamento in corso).
/// Con l'ETag la risposta 304 non consuma quota GitHub.
Future<void> coachPlanPull(Future<bool> Function(String json) apply) async {
  final l = await coachLinkSaved();
  if (l == null) return;
  final p = await SharedPreferences.getInstance();
  try {
    final etag = p.getString('coach_plan_etag');
    final r = await http.get(
      Uri.https('api.github.com', '/repos/${l['repo']}/contents/schede/${l['id']}.json'),
      headers: {..._headers(l), 'Accept': 'application/vnd.github.raw', if (etag != null) 'If-None-Match': etag},
    );
    if (r.statusCode != 200) return; // 304 invariata, 404 il coach non l'ha ancora inviata
    final body = utf8.decode(r.bodyBytes);
    final at = '${(jsonDecode(body) as Map)['updatedAt']}';
    if (at != p.getString('coach_plan_at') && !await apply(body)) return;
    await p.setString('coach_plan_at', at);
    final newTag = r.headers['etag'];
    if (newTag != null) await p.setString('coach_plan_etag', newTag);
  } catch (_) {
    // offline: riprova alla prossima apertura
  }
}
