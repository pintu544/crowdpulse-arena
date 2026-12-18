import 'dart:convert';
import 'dart:math';

import 'package:serverpod/serverpod.dart';

const reactionAllowlist = {'🔥', '👏', '😮', '❤️', '🎉'};
const moodAllowlist = {'🔥', '😀', '🤔', '😴'};
const idleExpiry = Duration(hours: 2);
const endedExpiry = Duration(minutes: 30);

String clip(String value, int maxRunes) =>
    String.fromCharCodes(value.runes.take(maxRunes));

class Room {
  Room(this.code, this.host, {DateTime? now})
    : lastActive = now ?? DateTime.now();

  final String code;
  final String host;
  String status = 'lobby';
  Map<String, int> scores = {};
  Map<String, String> moods = {};
  String question = '';
  List<String> options = [];
  int correct = -1;
  Map<String, int> answers = {};
  DateTime? launched;
  DateTime? deadline;
  bool deadlineExpired = false;
  DateTime lastActive;
  DateTime? endedAt;
  int round = 0;
  int burstSequence = 0;
  final Map<String, int> reactions = {};
  final List<Map<String, dynamic>> bursts = [];
}

final rooms = <String, Room>{};
final _rng = Random();

void revealIfPastDeadline(Room room, {DateTime? now}) {
  final instant = now ?? DateTime.now();
  if (room.status == 'live' &&
      room.deadline != null &&
      !instant.isBefore(room.deadline!)) {
    room.status = 'revealed';
    room.deadlineExpired = true;
  }
}

void sweepExpiredRooms(Map<String, Room> roomMap, {DateTime? now}) {
  final instant = now ?? DateTime.now();
  roomMap.removeWhere((_, room) {
    if (room.status == 'ended' && room.endedAt != null) {
      return instant.difference(room.endedAt!) > endedExpiry;
    }
    return instant.difference(room.lastActive) > idleExpiry;
  });
}

Map<String, dynamic> state(Room room, {DateTime? now}) {
  final instant = now ?? DateTime.now();
  revealIfPastDeadline(room, now: instant);
  room.lastActive = instant;
  return {
    'code': room.code,
    'host': room.host,
    'status': room.status,
    'participants':
        room.scores.entries
            .map(
              (entry) => {
                'name': entry.key,
                'score': entry.value,
                'mood': room.moods[entry.key] ?? '',
              },
            )
            .toList()
          ..sort((a, b) {
            final byScore = (b['score'] as int).compareTo(a['score'] as int);
            return byScore != 0
                ? byScore
                : (a['name'] as String).compareTo(b['name'] as String);
          }),
    'question': room.question,
    'options': room.options,
    'tally': List.generate(
      room.options.length,
      (i) => room.answers.values.where((value) => value == i).length,
    ),
    'answered': room.answers.length,
    'correct': room.status == 'revealed' || room.status == 'ended'
        ? room.correct
        : -1,
    'deadlineMs': room.deadline?.millisecondsSinceEpoch ?? 0,
    'durationMs': room.deadline == null || room.launched == null
        ? 0
        : room.deadline!.difference(room.launched!).inMilliseconds,
    'serverNowMs': instant.millisecondsSinceEpoch,
    'reactions': Map<String, int>.from(room.reactions),
    'bursts': room.bursts
        .map((burst) => Map<String, dynamic>.from(burst))
        .toList(),
    'round': room.round,
  };
}

void launchQuestion(
  Room room, {
  required String question,
  required List<String> options,
  required int correct,
  int seconds = 0,
  DateTime? now,
}) {
  final instant = now ?? DateTime.now();
  final clampedSeconds = seconds == 0 ? 0 : seconds.clamp(5, 120).toInt();
  room.question = clip(question.trim(), 200);
  room.options = options.take(6).toList().asMap().entries.map((entry) {
    final value = entry.value.trim();
    return clip(value.isEmpty ? 'Option ${entry.key + 1}' : value, 80);
  }).toList();
  while (room.options.length < 2) {
    room.options.add('Option ${room.options.length + 1}');
  }
  room.correct = correct >= -1 && correct < room.options.length ? correct : -1;
  room.answers = {};
  room.deadline = clampedSeconds == 0
      ? null
      : instant.add(Duration(seconds: clampedSeconds));
  room.deadlineExpired = false;
  room.status = 'live';
  room.launched = instant;
  room.round++;
}

String? answerQuestion(Room room, String name, int choice, {DateTime? now}) {
  final instant = now ?? DateTime.now();
  if (room.status == 'ended') return 'game ended';
  if (room.deadlineExpired) return 'time up';
  if (room.status == 'live' &&
      room.deadline != null &&
      !instant.isBefore(room.deadline!)) {
    revealIfPastDeadline(room, now: instant);
    return 'time up';
  }
  revealIfPastDeadline(room, now: instant);
  if (room.status != 'live') return 'not live';
  if (room.answers.containsKey(name)) return 'already answered';
  if (choice < 0 || choice >= room.options.length) return 'bad choice';
  room.answers[name] = choice;
  room.scores.putIfAbsent(name, () => 0);
  if (choice == room.correct) {
    final seconds = instant.difference(room.launched ?? instant).inSeconds;
    room.scores[name] = room.scores[name]! + max(100, 1000 - seconds * 50);
  }
  return null;
}

String? react(Room room, String emoji, {DateTime? now}) {
  final instant = now ?? DateTime.now();
  if (room.status == 'ended') return 'game ended';
  final normalized = emoji == '❤' ? '❤️' : emoji;
  if (!reactionAllowlist.contains(normalized)) return 'bad reaction';
  room.reactions[normalized] = (room.reactions[normalized] ?? 0) + 1;
  room.burstSequence++;
  room.bursts.add({
    'e': normalized,
    't': instant.millisecondsSinceEpoch,
    'i': room.burstSequence,
  });
  if (room.bursts.length > 24) {
    room.bursts.removeRange(0, room.bursts.length - 24);
  }
  return null;
}

String? endGame(Room room, {DateTime? now}) {
  if (room.status == 'ended') return null;
  final instant = now ?? DateTime.now();
  room.status = 'ended';
  room.endedAt = instant;
  room.deadline = null;
  return null;
}

Response json(Object o, [int code = 200]) => Response(
  code,
  body: Body.fromString(jsonEncode(o), mimeType: MimeType.json),
);

Response error(String message, [int code = 400]) =>
    json({'error': message}, code);

String boundedName(Object? value, {required String fallback}) {
  final name = (value is String ? value : '').trim();
  return clip(name.isEmpty ? fallback : name, 40);
}

class ArenaRoute extends Route {
  ArenaRoute() : super(methods: {Method.get, Method.post});

  @override
  Future<Result> handleCall(Session session, Request request) async {
    final now = DateTime.now();
    if (request.method == Method.get) {
      sweepExpiredRooms(rooms, now: now);
      final code = request.url.queryParameters['code'] ?? '';
      final room = rooms[code.toUpperCase()];
      if (room == null) return error('room not found', 404);
      return json(state(room, now: now));
    }

    Object? decoded;
    try {
      decoded = jsonDecode(await request.readAsString());
    } on FormatException {
      return error('bad json');
    }
    if (decoded is! Map<String, dynamic>) return error('bad json');
    final data = decoded;
    final action = data['action'] is String ? data['action'] as String : '';
    final fallback = action == 'create' ? 'Host' : 'Guest';
    final name = boundedName(data['name'], fallback: fallback);
    if (action == 'create') {
      sweepExpiredRooms(rooms, now: now);
      var code = '';
      do {
        code = List.generate(
          5,
          (_) => 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'[_rng.nextInt(31)],
        ).join();
      } while (rooms.containsKey(code));
      final room = Room(code, name, now: now)..scores[name] = 0;
      rooms[code] = room;
      return json(state(room, now: now));
    }

    sweepExpiredRooms(rooms, now: now);
    final room =
        rooms[(data['code'] is String ? data['code'] as String : '')
            .toUpperCase()];
    if (room == null) return error('room not found', 404);
    if (action != 'answer') revealIfPastDeadline(room, now: now);
    room.lastActive = now;
    switch (action) {
      case 'join':
        if (room.status == 'ended') return error('game ended');
        room.scores.putIfAbsent(name, () => 0);
      case 'mood':
        if (room.status == 'ended') return error('game ended');
        final mood = data['mood'] is String ? data['mood'] as String : '';
        if (!moodAllowlist.contains(mood)) return error('bad mood');
        room.scores.putIfAbsent(name, () => 0);
        room.moods[name] = mood;
      case 'launch':
        if (name != room.host) return error('host only', 403);
        if (room.status == 'ended') return error('game ended');
        final rawOptions = data['options'];
        if (rawOptions is! List) return error('bad options');
        final inputOptions = rawOptions.map((value) => '$value').toList();
        final question = data['question'] is String
            ? data['question'] as String
            : '';
        final correct = data['correct'] is int ? data['correct'] as int : 0;
        launchQuestion(
          room,
          question: question,
          options: inputOptions,
          correct: correct,
          seconds: data['seconds'] is int ? data['seconds'] as int : 0,
          now: now,
        );
      case 'answer':
        final message = answerQuestion(
          room,
          name,
          data['choice'] is int ? data['choice'] as int : -1,
          now: now,
        );
        if (message != null) return error(message);
      case 'reveal':
        if (name != room.host) return error('host only', 403);
        if (room.status == 'ended') return error('game ended');
        room.status = 'revealed';
      case 'react':
        final message = react(
          room,
          data['emoji'] is String ? data['emoji'] as String : '',
          now: now,
        );
        if (message != null) return error(message);
      case 'end':
        if (name != room.host) return error('host only', 403);
        endGame(room, now: now);
      default:
        return error('unknown action');
    }
    return json(state(room, now: now));
  }
}

class ArenaPageRoute extends Route {
  @override
  Future<Result> handleCall(Session session, Request request) async =>
      Response.ok(body: Body.fromString(pageHtml, mimeType: MimeType.html));
}

const pageHtml =
    r'''<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>CrowdPulse Arena</title><style>
:root{color-scheme:dark;--bg:#0b1020;--panel:#171d33;--panel2:#232b4a;--ink:#f3f4f8;--muted:#bec6dc;--accent:#9581ff;--mint:#35d0a5;--gold:#ffd166}*{box-sizing:border-box}body{font-family:system-ui,sans-serif;background:var(--bg);color:var(--ink);margin:0;padding:24px}main{max-width:800px;margin:auto}h1{font-size:2.5rem;margin:.35em 0}h2{margin:.2em 0 .5em}p{color:var(--muted);line-height:1.5}.card{background:var(--panel);padding:20px;border-radius:14px;margin:16px 0}input,button,select{padding:12px 14px;border-radius:10px;border:1px solid #414969;margin:4px;font:inherit}input,select{background:#10162a;color:var(--ink);max-width:100%}button{background:#6650d9;border-color:transparent;color:#fff;cursor:pointer;transition:background-color .15s,transform .15s}button:hover{background:#7965eb}button:active{transform:translateY(1px)}button:focus-visible,a:focus-visible,input:focus-visible,select:focus-visible{outline:3px solid var(--gold);outline-offset:2px}button:disabled{background:#3b4054;color:#abb1c1;cursor:not-allowed;transform:none}.secondary{background:var(--panel2)}a{color:var(--gold)}.code{font-size:2.4rem;letter-spacing:.22em;color:var(--gold);font-weight:750}.bar{height:20px;background:#2a3357;border-radius:7px;overflow:hidden}.bar i{display:block;height:100%;background:var(--mint);transition:width .2s}.option{display:block;width:100%;text-align:left;margin:9px 0;background:var(--panel2)}.option[aria-pressed=true]{outline:2px solid var(--mint)}.topline{display:flex;justify-content:space-between;gap:12px;align-items:center}.timer{font-variant-numeric:tabular-nums;font-weight:700;color:var(--gold)}.timer-track{height:8px;background:#303957;border-radius:99px;overflow:hidden}.timer-track i{height:100%;display:block;background:var(--gold);transition:width .2s}.reactions{display:flex;gap:8px;flex-wrap:wrap}.reaction{font-size:1.2rem;background:var(--panel2)}#burst-wall{position:fixed;inset:0;pointer-events:none;overflow:hidden}.burst{position:absolute;bottom:8vh;font-size:2rem;animation:rise 2.5s ease-out forwards}@keyframes rise{to{opacity:0;transform:translateY(-65vh) rotate(18deg)}}.podium{display:grid;grid-template-columns:repeat(3,1fr);gap:10px;align-items:end}.place{background:var(--panel2);padding:18px 8px;border-radius:12px;text-align:center}.place.rank-0{min-height:130px;border:1px solid var(--gold)}.place.rank-1{min-height:105px}.place.rank-2{min-height:85px}.place strong{display:block;overflow-wrap:anywhere}.board-row{display:flex;justify-content:space-between;padding:10px 0;border-bottom:1px solid #343d5e}.display header,.display .entry label,.display .entry input,.display .entry button,.display #downloads,.display #host,.display #mood-card,.display #answer-tools,.display #reaction-card button{display:none!important}.display main{max-width:1200px}.display h1{font-size:3rem}.display .code{font-size:clamp(3rem,10vw,7rem)}.display #room{display:flex;align-items:center;justify-content:space-between;gap:30px}.display #room img{width:min(24vw,220px);height:auto}.display .card{padding:clamp(22px,4vw,46px)}.display .question{font-size:clamp(2rem,5vw,4rem)}.display .option{font-size:1.3rem;pointer-events:none}.display .reaction-counts{font-size:1.3rem}@media(max-width:620px){body{padding:12px}.card{padding:14px}h1{font-size:2rem}.podium{gap:5px}.place{padding:12px 4px}.display #room{display:block}.display #room img{width:150px}.display .code{font-size:3rem}}@media(prefers-reduced-motion:reduce){.burst{animation:none;opacity:.9}.bar i,.timer-track i{transition:none}button{transition:none}}
</style></head><body><div id="burst-wall" aria-hidden="true"></div><main><header><h1>⚡ CrowdPulse Arena</h1><p>Here, Together — live rooms, quiz pulse, mood meter, leaderboard.</p></header>
<section class="card entry" aria-label="Join a room"><label for="name">Your name</label><input id="name" maxlength="40" autocomplete="name" placeholder="Your name"><button onclick="create()">Create room</button><br><label for="code">Room code</label><input id="code" maxlength="5" placeholder="ROOM CODE" style="text-transform:uppercase"><button onclick="join()">Join</button><div id="room"></div></section>
<section class="card" id="host" hidden><h2>Host: launch question</h2><p>Quick-start questions</p><button class="secondary" onclick="preset(0)">🧊 Icebreakers</button><button class="secondary" onclick="preset(1)">💻 Tech quiz</button><button class="secondary" onclick="preset(2)">📊 Pulse check</button><p><label for="q">Question</label><br><input id="q" maxlength="200" size="40" placeholder="Question"></p><label for="o1">Options (2–6)</label><br><input id="o1" maxlength="80" placeholder="Option 1"><input id="o2" maxlength="80" placeholder="Option 2"><input id="o3" maxlength="80" placeholder="Option 3"><input id="o4" maxlength="80" placeholder="Option 4"><p><label for="correct">Scoring</label> <select id="correct"><option value="-1">No correct (pulse)</option><option value="0">Correct: 1</option><option value="1">Correct: 2</option><option value="2">Correct: 3</option><option value="3">Correct: 4</option></select> <label for="duration">Timer</label> <select id="duration"><option value="0">No timer</option><option value="10">10 seconds</option><option value="20">20 seconds</option><option value="30">30 seconds</option></select></p><button onclick="launch()">Launch</button><button class="secondary" onclick="reveal()">Reveal</button><button class="secondary" onclick="end()">End game</button></section>
<section class="card" id="mood-card"><h2>Mood pulse</h2><button class="secondary" onclick="mood('🔥')">🔥</button><button class="secondary" onclick="mood('😀')">😀</button><button class="secondary" onclick="mood('🤔')">🤔</button><button class="secondary" onclick="mood('😴')">😴</button></section>
<section class="card"><div class="topline"><h2>Live room</h2><span id="timer" class="timer"></span></div><div id="timer-track" class="timer-track" hidden><i></i></div><div id="live"></div><div id="answer-tools"></div></section>
<section class="card" id="reaction-card"><h2>Send a reaction</h2><div class="reactions"><button class="reaction" onclick="sendReaction('🔥')">🔥 <span id="count-🔥">0</span></button><button class="reaction" onclick="sendReaction('👏')">👏 <span id="count-👏">0</span></button><button class="reaction" onclick="sendReaction('😮')">😮 <span id="count-😮">0</span></button><button class="reaction" onclick="sendReaction('❤️')">❤️ <span id="count-❤️">0</span></button><button class="reaction" onclick="sendReaction('🎉')">🎉 <span id="count-🎉">0</span></button></div><p id="reaction-summary" class="reaction-counts"></p></section>
<section class="card"><h2>Leaderboard</h2><div id="podium"></div><div id="board"></div><div id="downloads" hidden><button onclick="downloadResults('json')">Download JSON</button><button class="secondary" onclick="downloadResults('csv')">Download CSV</button></div></section>
<script>
let S=null;const $=id=>document.getElementById(id);const params=new URLSearchParams(location.search);const DISPLAY=params.get('display')==='1';if(DISPLAY)document.body.classList.add('display');
const PRESETS=[['Best way to start a hackathon day?',['Coffee first','Team huddle','Code immediately','Music + vibes'],0],['Which language powers Serverpod?',['Python','Dart','Go','Rust'],1],['How is the room energy right now?',['🔥 On fire','😀 Good','🤔 Thinking','😴 Low'],-1]];
function preset(i){let p=PRESETS[i];$('q').value=p[0];p[1].forEach((o,j)=>$('o'+(j+1)).value=o);$('correct').value=p[2]}
const queryCode=params.get('code');if(queryCode)$('code').value=queryCode.toUpperCase();
async function api(body){const response=await fetch('/api/arena',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body)});const result=await response.json();if(!response.ok){$('live').textContent=result.error||'Request failed';return}S=result;render()}
function currentName(fallback='Guest'){return $('name').value.trim()||fallback}
async function create(){await api({action:'create',name:currentName('Host')});if(S){$('name').value=S.host;$('host').hidden=false}}
async function join(){await api({action:'join',name:currentName(),code:$('code').value})}
async function launch(){if(!S)return;const options=[$('o1').value,$('o2').value,$('o3').value,$('o4').value];await api({action:'launch',name:currentName(),code:S.code,question:$('q').value,options,correct:+$('correct').value,seconds:+$('duration').value})}
async function reveal(){if(S)await api({action:'reveal',name:currentName(),code:S.code})}async function end(){if(S)await api({action:'end',name:currentName(),code:S.code})}
async function mood(value){if(S)await api({action:'mood',name:currentName(),code:S.code,mood:value})}async function answer(choice){if(S)await api({action:'answer',name:currentName(),code:S.code,choice})}async function sendReaction(emoji){if(S)await api({action:'react',name:currentName(),code:S.code,emoji})}
function esc(value){return String(value).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]))}
function render(){if(!S)return;window._offset=S.serverNowMs-Date.now();const joinUrl=location.origin+location.pathname+'?code='+encodeURIComponent(S.code);const displayUrl=location.origin+location.pathname+'?display=1&code='+encodeURIComponent(S.code);if(window._roomCode!==S.code){window._roomCode=S.code;$('room').innerHTML='Room <span class="code">'+esc(S.code)+'</span> · host '+esc(S.host)+'<br><img alt="Scan to join" width="180" height="180" style="background:#fff;padding:8px;border-radius:12px;margin-top:10px" src="https://api.qrserver.com/v1/create-qr-code/?size=220x220&data='+encodeURIComponent(joinUrl)+'"><br>Scan to join · <a href="'+esc(joinUrl)+'">'+esc(joinUrl)+'</a> · <a target="_blank" rel="noopener" href="'+esc(displayUrl)+'">📺 Projector view</a>'}
const isHost=currentName()===(S.host||'');$('host').hidden=!isHost||S.status==='ended';const total=Math.max(1,S.answered);$('live').innerHTML=(S.question?'<h3 class="question">'+esc(S.question)+'</h3>':'<p>Waiting for host question…</p>')+S.options.map((option,index)=>'<button class="option" aria-pressed="false" onclick="answer('+index+')" '+(DISPLAY||S.status!=='live'||S.deadlineMs&&Date.now()+(window._offset||0)>=S.deadlineMs?'disabled':'')+'>'+esc(option)+(S.correct===index?' ✅':'')+'</button><div class="bar"><i style="width:'+Math.min(100,100*S.tally[index]/total)+'%"></i></div><p>'+S.tally[index]+' votes</p>').join('');
const offset=S.serverNowMs-Date.now();function tick(){if(!S||!S.deadlineMs||S.status!=='live'){$('timer').textContent='';$('timer-track').hidden=true;return}const left=Math.max(0,(S.deadlineMs-(Date.now()+offset))/1000);$('timer').textContent=left>0?left.toFixed(1)+'s left':'Time up';$('timer-track').hidden=false;$('timer-track').firstElementChild.style.width=Math.max(0,Math.min(100,100*left/Math.max(1,S.durationMs/1000)))+'%';document.querySelectorAll('.option').forEach(button=>button.disabled=left<=0||S.status!=='live')};tick();
$('answer-tools').innerHTML='<p>'+S.answered+' answered</p>';for(const emoji of ['🔥','👏','😮','❤️','🎉']){const target=$('count-'+emoji);if(target)target.textContent=S.reactions?.[emoji]||0} $('reaction-summary').textContent=['🔥','👏','😮','❤️','🎉'].map(emoji=>emoji+' '+(S.reactions?.[emoji]||0)).join(' · ')
const burstKey=(S.round||0)+'|'+(S.bursts||[]).map(burst=>burst.t+':'+burst.i).join('|');if(window._burstKey!==burstKey){window._burstKey=burstKey;for(const burst of (S.bursts||[])){const key=burst.t+':'+burst.i;if(window._seenBursts?.has(key))continue;window._seenBursts??=new Set();window._seenBursts.add(key);if(!window._burstsSeeded||burst.t<S.serverNowMs-5000)continue;const wall=$('burst-wall');if(wall.childElementCount>=30)wall.firstElementChild.remove();const node=document.createElement('span');node.className='burst';node.textContent=burst.e;node.style.left=(8+Math.random()*84)+'vw';wall.append(node);setTimeout(()=>node.remove(),2500)}}
window._burstsSeeded=true;const participants=S.participants||[];$('board').innerHTML=participants.map((person,index)=>'<div class="board-row"><span>'+esc(person.mood)+' '+esc(index+1)+'. '+esc(person.name)+'</span><b>'+person.score+'</b></div>').join('');$('podium').innerHTML=S.status==='ended'?'<div class="podium">'+[1,0,2].map((rank)=>{const person=participants[rank];return '<div class="place rank-'+rank+'"><span>'+['🥇','🥈','🥉'][rank]+'</span><strong>'+(person?esc(person.name):'—')+'</strong><span>'+(person?person.score:0)+' pts</span></div>'}).join('')+'</div>':'';$('downloads').hidden=S.status!=='ended';document.querySelectorAll('#reaction-card button,#mood-card button').forEach(button=>button.disabled=S.status==='ended');}
function downloadResults(format){if(!S)return;const rows=S.participants||[];let content,type,name;if(format==='json'){content=JSON.stringify(S,null,2);type='application/json';name='crowdpulse-'+S.code+'-results.json'}else{const quote=value=>{let text=String(value??'');if(/^[=+\-@\t\r]/.test(text))text="'"+text;return '"'+text.replaceAll('"','""')+'"'};content=['name,score,mood',...rows.map(person=>[person.name,person.score,person.mood].map(quote).join(','))].join('\r\n');type='text/csv';name='crowdpulse-'+S.code+'-results.csv'}const url=URL.createObjectURL(new Blob([content],{type}));const link=document.createElement('a');link.href=url;link.download=name;link.click();setTimeout(()=>URL.revokeObjectURL(url),1000)}
async function poll(){if(!S?.code)return;try{const response=await fetch('/api/arena?code='+encodeURIComponent(S.code));const value=await response.json();if(response.ok){S=value;render()}else $('live').textContent=value.error||'Room unavailable'}catch(_error){}}
if(DISPLAY&&queryCode)fetch('/api/arena?code='+encodeURIComponent(queryCode)).then(response=>response.json()).then(value=>{if(value.error){$('live').textContent=value.error+' — check the room code'}else{S=value;render()}}).catch(()=>{$('live').textContent='Could not load room'});setInterval(poll,1000);setInterval(()=>{if(S?.deadlineMs&&S.status==='live'){const left=Math.max(0,(S.deadlineMs-(Date.now()+(window._offset||0)))/1000);$('timer').textContent=left>0?left.toFixed(1)+'s left':'Time up';$('timer-track').firstElementChild.style.width=Math.max(0,Math.min(100,100*left/Math.max(1,S.durationMs/1000)))+'%';document.querySelectorAll('.option').forEach(button=>button.disabled=left<=0)}},250);
</script></main></body></html>''';
