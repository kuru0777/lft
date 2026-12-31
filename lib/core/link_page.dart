import 'dart:convert';
import 'dart:io';

import 'bytes.dart';
import 'language.dart';
import 'models.dart';
import 'wire.dart';

/// Sayfa bu cihazın değil, onu açan tarayıcının dilindedir.
bool _isTurkish(HttpRequest request) {
  final languages = request.headers.value(HttpHeaders.acceptLanguageHeader);
  return languages == null ? isTurkish : prefersTurkish(languages.split(','));
}

/// Linki açan tarayıcının gördüğü sayfa: indirilecekler, metin ve yükleme.
void writeSharePage(
  HttpRequest request, {
  required String code,
  required String deviceName,
  required List<LocalFile> files,
  required String? text,
}) {
  const escape = HtmlEscape();
  final turkish = _isTurkish(request);
  String tr(String inTurkish, String english) => turkish ? inTurkish : english;
  final content = StringBuffer();
  if (text != null) {
    content.write(
      '<textarea id="t" readonly rows="${_rows(text)}">\n${escape.convert(text)}'
      '</textarea><button id="c" class="b">${tr('Kopyala', 'Copy')}</button>',
    );
  }
  if (files.isNotEmpty) {
    content.write('<nav>');
    for (final (index, file) in files.indexed) {
      content.write(
        '<a href="/$code/$index"><i>$_arrow</i>'
        '<span>${escape.convert(file.name)}</span>'
        '<small>${formatBytes(file.size, turkish: turkish)}</small></a>',
      );
    }
    content.write('</nav>');
  }
  final receivesOnly = files.isEmpty && text == null;
  if (!receivesOnly) {
    content.write(
      '<h2>${tr('Sen de gönder', 'Send something back')}</h2>'
      '<p>${escape.convert(tr('Seçtiklerin $deviceName cihazına gider.', 'What you choose goes to $deviceName.'))}</p>',
    );
  }
  content.write(
    '<input type="file" id="f" multiple hidden>'
    '<section id="w" hidden><i id="i" hidden>$_tick</i>'
    '<div><p id="s" role="status"></p>'
    '<progress id="p" max="1" hidden></progress></div></section>'
    '<button id="u" class="b">${tr('Dosya yükle', 'Upload file')}</button>'
    '<button id="x" class="b q" hidden>${tr('Vazgeç', 'Cancel')}</button>',
  );
  _write(
    request,
    title: deviceName,
    note: text != null && files.isNotEmpty
        ? tr('Sana metin ve dosya gönderdi.', 'Sent you text and files.')
        : text != null
        ? tr('Sana bir metin gönderdi.', 'Sent you some text.')
        : files.isNotEmpty
        ? tr('İndirmek için dosyaya dokun.', 'Tap a file to download it.')
        : tr(
            'Bu cihaza dosya gönderebilirsin. Gönderdiklerini almadan önce '
                'orada onay istenir.',
            'You can send files to this device. It asks its owner before '
                'accepting them.',
          ),
    content: '$content',
    script: [
      'var T=${jsonEncode(_scriptTexts(turkish: turkish))};',
      if (text != null) _copyScript,
      _uploadScript,
    ].join(),
  );
}

/// İçeriğe göre boyu kendi ayarlayamayan tarayıcılarda metin kutusunun satırı.
int _rows(String text) => text
    .split('\n')
    .fold(0, (rows, line) => rows + 1 + line.length ~/ 42)
    .clamp(2, 14);

/// Adres yanlış yazılmış ya da link yenilenmiş. Kodu bilmeyen de görebildiği
/// için cihazın adı bile geçmez.
Future<void> writeNotFoundPage(HttpRequest request) {
  final turkish = _isTurkish(request);
  request.response.statusCode = HttpStatus.notFound;
  _write(
    request,
    title: turkish ? 'Link bulunamadı' : 'Link not found',
    note: turkish
        ? 'Adresi doğru yazdığından emin ol. Link kapatılıp yeniden açıldıysa '
              'adresi de değişmiştir; gönderen cihazdaki yeni adresi ya da QR '
              'kodunu kullan.'
        : 'Check that you typed the address correctly. If the link was closed '
              'and opened again, its address has changed. Use the new address '
              'or QR code on the sending device.',
    content: '',
  );
  return request.response.close();
}

/// Dosya artık okunamıyorsa tarayıcı boş bir hata yerine nedenini göstersin.
Future<void> writeUnreadablePage(HttpRequest request, LocalFile file) {
  final turkish = _isTurkish(request);
  request.response.statusCode = HttpStatus.internalServerError;
  _write(
    request,
    title: turkish ? 'Dosya okunamadı' : 'Could not read the file',
    note: turkish
        ? '${file.name} gönderen cihazda taşınmış, silinmiş ya da başka bir '
              'program tarafından kilitlenmiş olabilir. Dosyayı yeniden seçip '
              'yeni bir link açması gerekiyor.'
        : '${file.name} may have been moved, deleted or locked by another '
              'program on the sending device. The sender has to choose the '
              'file again and open a new link.',
    content:
        '<a class="b" href="/${request.uri.pathSegments.first}">'
        '${turkish ? 'Geri' : 'Back'}</a>',
  );
  return request.response.close();
}

void _write(
  HttpRequest request, {
  required String title,
  required String note,
  required String content,
  String script = '',
}) {
  final nonce = base64.encode(randomBytes(16));
  final response = request.response
    ..headers.contentType = ContentType.html
    ..headers.set('cache-control', 'no-store')
    ..headers.set('referrer-policy', 'no-referrer')
    ..headers.set(
      'content-security-policy',
      "default-src 'none'; img-src data:; style-src 'nonce-$nonce'; "
          "script-src 'nonce-$nonce'; connect-src 'self'; "
          "frame-ancestors 'none'",
    );
  if (request.method == 'HEAD') return;
  const escape = HtmlEscape();
  final icon = base64.encode(
    utf8.encode(_mark.replaceFirst('<svg', '<svg xmlns="$_svg"')),
  );
  response.write('''
<!doctype html><html lang="${_isTurkish(request) ? 'tr' : 'en'}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="theme-color" content="#eeecfb" media="(prefers-color-scheme:light)">
<meta name="theme-color" content="#1e1f29" media="(prefers-color-scheme:dark)">
<link rel="icon" href="data:image/svg+xml;base64,$icon">
<title>LFT</title><style nonce="$nonce">$_style</style></head><body><main>
<header>$_mark<h1>${escape.convert(title)}</h1></header>
<p>${escape.convert(note)}</p>
$content
</main>${script.isEmpty ? '' : '<script nonce="$nonce">$script</script>'}
</body></html>''');
}

const _svg = 'http://www.w3.org/2000/svg';

/// LFT simgesi; ölçüleri lib/ui/mark.dart'taki oranlardan gelir.
const _mark =
    '<svg viewBox="0 0 40 40"><rect width="40" height="40" rx="9.6" '
    'fill="#2231e6"/><path fill="#ffb59e" transform="translate(20.77 15.75)" '
    'd="$_half"/><path fill="#fff6ee" transform="translate(19.23 24.25) '
    'scale(-1 1)" d="$_half"/></svg>';
const _half =
    'M0-9.87V9.87A1.77 1.77 0 0 0 2.08 11.61 11.8 11.8 0 0 0 2.08-11.61 '
    '1.77 1.77 0 0 0 0-9.87Z';

const _arrow =
    '<svg viewBox="0 0 24 24"><path d="M12 5v11m-5-5 5 5 5-5M6 19.5h12"/></svg>';
const _tick =
    '<svg viewBox="0 0 24 24"><path d="m6 12.5 4.2 4.2L18.5 8"/></svg>';

const _style = '''

:root{color-scheme:light dark;--bg:#eeecfb;--card:#fbf8ff;--ink:#1a1b25;--soft:#595a6c;--bar:#2231e6;--track:#dadcf3;--over:#e0e0ff;--leaf:#ffdbd0;--on:#5d1900}
@media(prefers-color-scheme:dark){:root{--bg:#1e1f29;--card:#383843;--ink:#e3e1ef;--soft:#b9b8c9;--bar:#bec2ff;--track:#50516c;--over:#424465;--leaf:#ffb59e;--on:#5d1900}}
*{box-sizing:border-box}
[hidden]{display:none!important}
body{margin:0;background:var(--bg);color:var(--ink);font:17px/1.4 system-ui,sans-serif}
main{max-width:560px;margin:0 auto;padding:32px 16px}
header{display:flex;gap:14px;align-items:center;margin:0 8px 12px}
header svg{flex:none;width:44px}
h1{font-size:26px;line-height:1.2;margin:0;overflow-wrap:anywhere}
h2{font-size:20px;line-height:1.2;margin:36px 8px 6px}
p{margin:0 8px 20px;color:var(--soft);overflow-wrap:anywhere}
nav{margin-top:20px}
nav a,section{display:flex;gap:14px;align-items:center;padding:16px 20px 16px 16px;background:var(--card);color:inherit}
nav a{margin-bottom:3px;text-decoration:none;border-radius:6px;transition:background .15s}
nav a:hover{background:var(--over)}
nav a:first-child{border-top-left-radius:26px;border-top-right-radius:26px}
nav a:last-child{border-bottom-left-radius:26px;border-bottom-right-radius:26px}
section{border-radius:26px;margin-bottom:14px}
section div{flex:1;min-width:0}
i{flex:none;width:44px;height:44px;border-radius:22px;background:var(--leaf);display:grid;place-items:center}
i svg{width:24px;fill:none;stroke:var(--on);stroke-width:2.4;stroke-linecap:round;stroke-linejoin:round}
a:focus-visible,button:focus-visible,textarea:focus-visible{outline:3px solid var(--bar);outline-offset:2px}
span{flex:1;min-width:0;overflow-wrap:anywhere;font-weight:600}
small{color:var(--soft);white-space:nowrap;font-size:15px}
textarea{width:100%;padding:18px;margin-bottom:12px;border:0;border-radius:26px;background:var(--card);color:inherit;font:inherit;resize:none;field-sizing:content;min-height:86px;max-height:70vh}
.b{display:inline-block;padding:16px 28px;border:0;border-radius:28px;background:#2231e6;color:#fff;font:600 17px system-ui,sans-serif;text-decoration:none;cursor:pointer;transition:border-radius .15s}
.b:active{border-radius:16px}
.q{background:var(--track);color:inherit}
#s{margin:0 4px;color:var(--ink)}
progress{appearance:none;-webkit-appearance:none;display:block;width:100%;height:8px;margin-top:12px;border:0;border-radius:4px;overflow:hidden;background:var(--track)}
progress::-webkit-progress-bar{background:var(--track)}
progress::-webkit-progress-value{background:var(--bar);border-radius:4px}
progress::-moz-progress-bar{background:var(--bar);border-radius:4px}
@media(prefers-reduced-motion:reduce){*{transition:none!important}}
''';

/// Betiklerin `T` adıyla kullandığı yazılar. # yerine sayı gelir.
Map<String, String> _scriptTexts({required bool turkish}) => turkish
    ? const {
        'copied': 'Kopyalandı',
        'copyByHand': 'Seçildi, elle kopyala',
        'cancelled': 'Vazgeçtin.',
        'waiting': 'Karşı tarafın kabul etmesi bekleniyor.',
        'declined': 'Karşı taraf kabul etmedi.',
        'busy':
            'Karşı cihaz şu an başka bir dosya alıyor. Biraz sonra yeniden '
            'dene.',
        'closed': 'Gönderilemedi. Link kapatılmış olabilir.',
        'sent': 'Dosya gönderildi.',
        'sentMany': '# dosya gönderildi.',
        'progress': 'Yükleniyor, %#',
        'interrupted': 'Yükleme yarıda kesildi.',
      }
    : const {
        'copied': 'Copied',
        'copyByHand': 'Selected, copy it yourself',
        'cancelled': 'You cancelled.',
        'waiting': 'Waiting for the other side to accept.',
        'declined': 'The other side declined.',
        'busy':
            'The other device is busy with another transfer. Try again in a '
            'moment.',
        'closed': 'Could not send. The link may have been closed.',
        'sent': 'File sent.',
        'sentMany': '# files sent.',
        'progress': 'Uploading, #%',
        'interrupted': 'The upload was interrupted.',
      };

const _copyScript = '''

(function(){
var b=document.getElementById('c'),t=document.getElementById('t');
b.onclick=function(){t.focus();t.select();t.setSelectionRange(0,t.value.length);
b.textContent=document.execCommand('copy')?T.copied:T.copyByHand};
})();''';

/// Aktarım LFT'nin kendi adımlarıyla yürür: liste gider, onay beklenir, dosyalar
/// gelen anahtarla sırayla yüklenir (bkz. Inbox).
const _uploadScript = r'''

(function(){
function el(i){return document.getElementById(i)}
var pick=el('f'),up=el('u'),card=el('w'),done=el('i'),say=el('s'),bar=el('p'),stop=el('x');
var base=location.pathname.replace(/\/+$/,''),id=null,live=null;
function show(t){card.hidden=false;say.textContent=t}
function end(t,ok){id=live=null;bar.hidden=stop.hidden=true;done.hidden=!ok;up.hidden=false;show(t)}
function newId(){var a=new Uint8Array(16),s='';crypto.getRandomValues(a);
for(var i=0;i<16;i++)s+=(a[i]+256).toString(16).slice(1);return s}
function call(method,path,token,body,step,done){
var r=live=new XMLHttpRequest();r.open(method,base+path);
if(token)r.setRequestHeader('x-lft-token',token);
if(step)r.upload.onprogress=function(e){step(e.loaded)};
r.onload=function(){var a={};try{a=JSON.parse(r.responseText)}catch(e){}done(r.status,a)};
r.onerror=function(){done(0,{})};
r.send(body)}
function cancel(){navigator.sendBeacon(base+'/cancel',JSON.stringify({id:id}))}
up.onclick=function(){pick.click()};
stop.onclick=function(){var r=live;cancel();end(T.cancelled);if(r)r.abort()};
addEventListener('pagehide',function(){if(id)cancel()});
addEventListener('beforeunload',function(e){if(id)e.preventDefault()});
pick.onchange=function(){
var files=[].slice.call(pick.files),mine=newId(),all=0,sent=0;
pick.value='';
if(!files.length)return;
files.forEach(function(f){all+=f.size});
id=mine;up.hidden=done.hidden=true;stop.hidden=false;
show(T.waiting);
call('POST','/offer',null,JSON.stringify({id:mine,files:files.map(function(f,i){
return{id:''+i,name:f.name,size:f.size}})}),null,function(status,answer){
if(id!==mine)return;
if(status===403)return end(T.declined);
if(status===409)return end(T.busy);
if(status!==200)return end(T.closed);
bar.hidden=false;bar.value=0;
(function next(i){
if(i===files.length)return end(i===1?T.sent:T.sentMany.replace('#',i),true);
function step(n){if(id!==mine)return;var part=all?(sent+n)/all:0;bar.value=part;
show(T.progress.replace('#',Math.floor(part*100))+(files.length>1?' ('+(i+1)+'/'+files.length+')':''))}
step(0);
call('PUT','/upload?offer='+mine+'&file='+i,answer.token,files[i],step,function(status,reply){
if(id!==mine)return;
if(status!==200)return end(reply.error||T.interrupted);
sent+=files[i].size;next(i+1)})
})(0)})};
})();''';
