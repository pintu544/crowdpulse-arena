import 'dart:convert';
import 'dart:math';
import 'package:serverpod/serverpod.dart';

class Room {
  Room(this.code, this.host);
  final String code, host;
  String status = 'lobby';
  Map<String, int> scores = {};
  Map<String, String> moods = {};
  String question = '';
  List<String> options = [];
  int correct = -1;
  Map<String, int> answers = {};
  DateTime? launched;
}

final rooms = <String, Room>{};
final _rng = Random();

Map<String, dynamic> state(Room r) => {
      'code': r.code,
      'host': r.host,
      'status': r.status,
      'participants': r.scores.entries
          .map((e) => {'name': e.key, 'score': e.value, 'mood': r.moods[e.key] ?? ''})
          .toList()
        ..sort((a, b) => (b['score'] as int).compareTo(a['score'] as int)),
      'question': r.question,
      'options': r.options,
      'tally': List.generate(
          r.options.length, (i) => r.answers.values.where((v) => v == i).length),
      'answered': r.answers.length,
      'correct': r.status == 'revealed' ? r.correct : -1,
    };

Response json(Object o, [int code = 200]) => Response(code,
    body: Body.fromString(jsonEncode(o), mimeType: MimeType.json));

class ArenaRoute extends Route {
  ArenaRoute() : super(methods: {Method.get, Method.post});
  @override
  Future<Result> handleCall(Session session, Request request) async {
    if (request.method == Method.get) {
      final code = request.url.queryParameters['code'] ?? '';
      final r = rooms[code.toUpperCase()];
      return r == null ? json({'error': 'room not found'}, 404) : json(state(r));
    }
    final data = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    final action = data['action'] as String? ?? '';
    final name = (data['name'] as String? ?? 'Guest').trim();
    if (action == 'create') {
      var code = '';
      do {
        code = List.generate(5, (_) => 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'[_rng.nextInt(31)]).join();
      } while (rooms.containsKey(code));
      final r = Room(code, name)..scores[name] = 0;
      rooms[code] = r;
      return json(state(r));
    }
    final r = rooms[(data['code'] as String? ?? '').toUpperCase()];
    if (r == null) return json({'error': 'room not found'}, 404);
    switch (action) {
      case 'join':
        r.scores.putIfAbsent(name, () => 0);
      case 'mood':
        r.scores.putIfAbsent(name, () => 0);
        r.moods[name] = data['mood'] as String? ?? '';
      case 'launch':
        if (name != r.host) return json({'error': 'host only'}, 403);
        r.question = data['question'] as String? ?? '';
        r.options = (data['options'] as List).map((e) => '$e').toList();
        r.correct = data['correct'] as int? ?? 0;
        r.answers = {};
        r.status = 'live';
        r.launched = DateTime.now();
      case 'answer':
        if (r.status != 'live') return json({'error': 'not live'}, 400);
        if (r.answers.containsKey(name)) return json({'error': 'already answered'}, 400);
        final choice = data['choice'] as int? ?? -1;
        r.answers[name] = choice;
        r.scores.putIfAbsent(name, () => 0);
        if (choice >= 0 && choice == r.correct) {
          final secs = DateTime.now().difference(r.launched!).inSeconds;
          r.scores[name] = r.scores[name]! + max(100, 1000 - secs * 50);
        }
      case 'reveal':
        if (name != r.host) return json({'error': 'host only'}, 403);
        r.status = 'revealed';
      default:
        return json({'error': 'unknown action'}, 400);
    }
    return json(state(r));
  }
}

class ArenaPageRoute extends Route {
  @override
  Future<Result> handleCall(Session session, Request request) async =>
      Response.ok(body: Body.fromString(pageHtml, mimeType: MimeType.html));
}

const pageHtml = r'''<!doctype html><html><head><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>CrowdPulse Arena</title><style>
body{font-family:system-ui;background:#0b1020;color:#eef;margin:0;padding:20px}main{max-width:760px;margin:auto}
h1{font-size:42px}input,button,select{padding:12px;border-radius:10px;border:0;margin:4px;font-size:16px}
button{background:#7c5cff;color:#fff;cursor:pointer}.card{background:#171d33;padding:18px;border-radius:16px;margin:14px 0}
.bar{height:22px;background:#2a3357;border-radius:8px;overflow:hidden}.bar i{display:block;height:100%;background:#35d0a5}
.opt{display:block;width:100%;text-align:left;margin:8px 0;background:#232b4a}.code{font-size:34px;letter-spacing:6px;color:#ffd166}
</style></head><body><main><h1>⚡ CrowdPulse Arena</h1><p>Here, Together — live rooms, quiz pulse, mood meter, leaderboard. Powered by Serverpod Cloud.</p>
<div class=card><input id=name placeholder="Your name"><button onclick=create()>Create room</button>
<input id=code placeholder="ROOM CODE" style=text-transform:uppercase><button onclick=join()>Join</button>
<div id=room></div></div>
<div class=card id=host style=display:none><h3>Host: launch question</h3>
<p>1-tap presets:</p><button onclick=preset(0)>🧊 Icebreakers</button><button onclick=preset(1)>💻 Tech quiz</button><button onclick=preset(2)>📊 Pulse check</button><br>
<input id=q size=40 placeholder=Question><br><input id=o1 placeholder="Option 1"><input id=o2 placeholder="Option 2"><input id=o3 placeholder="Option 3"><input id=o4 placeholder="Option 4">
<select id=correct><option value=-1>No correct (pulse)</option><option value=0>Correct: 1</option><option value=1>Correct: 2</option><option value=2>Correct: 3</option><option value=3>Correct: 4</option></select>
<button onclick=launch()>Launch</button><button onclick=reveal()>Reveal</button></div>
<div class=card><h3>Mood pulse</h3><button onclick=mood('🔥')>🔥</button><button onclick=mood('😀')>😀</button><button onclick=mood('🤔')>🤔</button><button onclick=mood('😴')>😴</button>
<div id=live></div></div><div class=card><h3>Leaderboard</h3><div id=board></div></div>
<script>
let S=null;const $=id=>document.getElementById(id);
const PRESETS=[['Best way to start a hackathon day?',['Coffee first','Team huddle','Code immediately','Music + vibes'],0],['Which language powers Serverpod?',['Python','Dart','Go','Rust'],1],['How is the room energy right now?',['🔥 On fire','😀 Good','🤔 Thinking','😴 Low'],-1]];
function preset(i){let p=PRESETS[i];$('q').value=p[0];p[1].forEach((o,j)=>$('o'+(j+1)).value=o);$('correct').value=p[2]}
let _qc=new URLSearchParams(location.search).get('code');if(_qc)$('code').value=_qc.toUpperCase();
async function api(b){let r=await fetch('/api/arena',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(b)});S=await r.json();render()}
async function create(){await api({action:'create',name:$('name').value||'Host'});$('host').style.display='block'}
async function join(){await api({action:'join',name:$('name').value||'Guest',code:$('code').value})}
async function launch(){await api({action:'launch',name:$('name').value,code:S.code,question:$('q').value,options:[$('o1').value,$('o2').value,$('o3').value,$('o4').value],correct:+$('correct').value})}
async function reveal(){await api({action:'reveal',name:$('name').value,code:S.code})}
async function mood(m){if(S)await api({action:'mood',name:$('name').value||'Guest',code:S.code,mood:m})}
async function answer(i){await api({action:'answer',name:$('name').value||'Guest',code:S.code,choice:i})}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
function render(){if(!S||S.error){$('live').textContent=S?S.error:'';return}
if(window._qrCode!==S.code){window._qrCode=S.code;let joinUrl=location.origin+location.pathname+'?code='+encodeURIComponent(S.code);$('room').innerHTML='Room <span class=code>'+esc(S.code)+'</span> · host '+esc(S.host)+'<br><img alt="Scan to join" width=180 height=180 style="background:#fff;padding:8px;border-radius:12px;margin-top:10px" src="https://api.qrserver.com/v1/create-qr-code/?size=180x180&data='+encodeURIComponent(joinUrl)+'"><br>Scan to join · <a style=color:#ffd166 href="'+esc(joinUrl)+'">'+esc(joinUrl)+'</a>'}
let total=Math.max(1,S.answered);
$('live').innerHTML=(S.question?'<h3>'+esc(S.question)+'</h3>':'<p>Waiting for host question…</p>')+
S.options.map((o,i)=>'<button class=opt onclick=answer('+i+')>'+esc(o)+(S.correct==i?' ✅':'')+'</button><div class=bar><i style=width:'+(100*S.tally[i]/total)+'%></i></div>'+S.tally[i]+' votes').join('');
$('board').innerHTML=S.participants.map(p=>'<p>'+esc(p.mood)+' '+esc(p.name)+' — <b>'+p.score+'</b></p>').join('')}
setInterval(async()=>{if(S&&S.code){let r=await fetch('/api/arena?code='+S.code);S=await r.json();render()}},1000);
</script></main></body></html>''';
