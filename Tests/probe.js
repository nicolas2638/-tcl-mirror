const {readFileSync} = require('node:fs');
const {runInNewContext} = require('node:vm');
const assert = require('node:assert/strict');
const script = readFileSync('App/Media.js','utf8');
function page() {
  const events={}, list=[], inbox=[], shadow=[];
  const root={querySelectorAll:s=>s==='video'?shadow:[]};
  const document={
    querySelectorAll:s=>s==='video'?list:[{shadowRoot:root}],
    addEventListener:(name,f)=>{events[name]=f}
  };
  const ctx={document, URL, MutationObserver:class {observe(){}},
    window:{addEventListener:(name,f)=>{events[name]=f}},setInterval(){},setTimeout(){},
    webkit:{messageHandlers:{airMedia:{postMessage:m=>inbox.push(m)}}}};
  runInNewContext(script,ctx);
  const api=ctx.airLecteurWatch;
  return {list,shadow,events,api,latest:()=>inbox.at(-1), scan:()=>{api.scan(); return inbox.at(-1).items}};
}
function media(src,opts={}) {
  return {currentSrc:src,paused:false,ended:false,currentTime:12.8,title:'Exemple',
    getAttribute:()=>null,hasAttribute:()=>false,querySelectorAll:()=>[],
    getBoundingClientRect:()=>({width:800,height:450}),...opts};
}
const a=page(), b=page();
assert.notEqual(a.latest().frame,b.latest().frame);
assert.equal(a.latest().items.length,0);
const url='https://example.com/playlist.m3u8?token=test';
a.list.push(media(url),media('blob:https://example.com/123'),media('https://example.com/stream.mpd'));
a.shadow.push(media('blob:https://example.com/456',{querySelectorAll:()=>[{src:url,type:'application/x-mpegURL'}]}));
const result=a.scan();
assert.equal(result.length,4);
assert.equal(result[0].url,url);
assert.equal(result[0].pos,12);
assert.equal(result[0].area,360000);
assert.equal(result[1].url,'');
assert.equal(result[2].url,'');
assert.equal(result[3].url,url);
b.list.push(media(url,{disableRemotePlayback:true}),media(url,{mediaKeys:{}}),media('https://a:b@example.com/film.mp4'));
const other=b.scan();
assert.ok(other.every(x=>!x.url));
assert.equal(other[0].restricted,true);
assert.equal(b.api.direct(other[0].key),false);
a.events.encrypted({target:a.list[0]});
assert.equal(a.scan()[0].url,'');
a.events.pagehide();
assert.equal(a.latest().items.length,0);
console.log('OK · pages séparées, lecteurs intégrés, HLS, blob, confidentialité et fermeture');
