import Foundation

// The TV dashboard page (one HTML file, inline CSS/JS, no external resources). Served at "/".
// Raw string: backslashes are literal, `\#(` would interpolate (never used below).

enum NetTVPage {
    static let html: String = #"""
<!doctype html>
<html lang="en"><head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Goblin Time TV</title>
<style>
:root{--bg:#120820;--card:#221238;--card2:#2d1a4a;--ink:#fff;--dim:#b9a6d6;--pink:#ff4fa3;--purple:#8b5cf6;--orange:#ff9a3c;--yellow:#ffd23f;--green:#4be37a;--red:#ff4b4b}
*{box-sizing:border-box;margin:0;padding:0}
html{font-size:clamp(11px,1.05vw,30px)}
body{background:radial-gradient(1200px 700px at 20% -10%,#2a1250 0%,var(--bg) 60%) fixed;color:var(--ink);font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Helvetica,Arial,sans-serif;font-weight:800;min-height:100vh;overflow-x:hidden}
.grad{background:linear-gradient(90deg,var(--purple),var(--pink) 60%,var(--orange));-webkit-background-clip:text;background-clip:text;color:transparent}
.view{display:none;padding:1.2rem 1.6rem;min-height:100vh}
.view.on{display:block}
.card{background:var(--card);border-radius:1.2rem;padding:1rem 1.2rem;border:2px solid rgba(255,255,255,.07)}
.dim{color:var(--dim);font-weight:700}
#wait{position:fixed;inset:0;background:rgba(10,4,20,.93);z-index:50;display:none;align-items:center;justify-content:center;flex-direction:column;text-align:center;gap:1rem}
#wait.on{display:flex}
#wait h1{font-size:3.2rem}
.spin{width:3rem;height:3rem;border-radius:50%;border:.4rem solid rgba(255,255,255,.15);border-top-color:var(--pink);animation:sp 1s linear infinite}
@keyframes sp{to{transform:rotate(360deg)}}
/* lobby */
#lobby .wrap{max-width:84rem;margin:0 auto;display:grid;grid-template-columns:1.25fr 1fr;gap:1.6rem;align-items:start;padding-top:1.5rem}
#lobby h1{font-size:5.2rem;line-height:1}
#lobby .steps{font-size:2rem;line-height:1.5;margin-top:1.4rem}
#lobby .steps b{color:var(--yellow)}
#lobby .host{font-size:2.6rem;margin-top:1rem;color:var(--orange)}
#lobby .url{margin-top:1.4rem;font-size:1.3rem}
.slot{display:flex;align-items:center;gap:1rem;padding:1rem 1.2rem;margin-bottom:.9rem;border-radius:1.1rem;background:var(--card);border:.2rem solid var(--c,#444)}
.slot .ic{font-size:2.6rem}
.slot .nm{font-size:2rem}
.slot .rl{font-size:1.1rem;color:var(--dim)}
.slot.bot{opacity:.55;border-style:dashed}
.slot.human{background:linear-gradient(90deg,var(--card2),var(--card))}
/* top bar */
#top{display:grid;grid-template-columns:auto 1fr 1.3fr 1fr;gap:1rem;align-items:center;margin-bottom:1rem}
#top .box{background:var(--card);border-radius:1.2rem;padding:.7rem 1.2rem;min-height:5.2rem}
.lbl{font-size:.85rem;letter-spacing:.12em;color:var(--dim)}
.big{font-size:3.4rem;line-height:1;font-variant-numeric:tabular-nums}
.med{font-size:2rem;font-variant-numeric:tabular-nums}
.bar{height:1.1rem;background:rgba(255,255,255,.12);border-radius:1rem;overflow:hidden;margin-top:.4rem}
.bar>i{display:block;height:100%;border-radius:1rem;background:linear-gradient(90deg,var(--purple),var(--pink));transition:width .5s}
.bar.rep>i{background:linear-gradient(90deg,var(--red),var(--yellow),var(--green))}
#alerts{display:flex;gap:1rem;margin-bottom:1rem;min-height:0}
.alert{flex:1;text-align:center;font-size:2.4rem;padding:.6rem 1rem;border-radius:1rem;animation:fl .7s infinite alternate}
.alert.gob{background:linear-gradient(90deg,#2b8a3e,#6BD64a);color:#06200c}
.alert.insp{background:linear-gradient(90deg,#f59f00,#ffd23f);color:#2a1c00}
@keyframes fl{from{filter:brightness(.8);transform:scale(.99)}to{filter:brightness(1.25);transform:scale(1.01)}}
/* main */
#main{display:grid;grid-template-columns:1.7fr 1fr;gap:1rem}
#players{display:grid;grid-template-columns:1fr 1fr;gap:1rem;align-content:start}
.pc{background:var(--card);border-radius:1.2rem;padding:.9rem 1.1rem;border:.2rem solid var(--c);position:relative}
.pc .hd{display:flex;align-items:center;gap:.7rem}
.pc .ic{font-size:2.2rem}
.pc .nm{font-size:1.9rem;color:var(--c);line-height:1.05}
.pc .rl{font-size:.95rem;color:var(--dim)}
.pc .tag{margin-left:auto;font-size:.8rem;background:rgba(255,255,255,.14);border-radius:.6rem;padding:.15rem .5rem;color:var(--dim)}
.pc .mv{margin-left:auto;text-align:right;font-size:1.7rem;color:var(--yellow);line-height:1}
.pc .mv small{display:block;font-size:.7rem;color:var(--dim);letter-spacing:.1em}
.badges{min-height:1.9rem;margin:.5rem 0 .3rem;display:flex;gap:.4rem;flex-wrap:wrap}
.bd{font-size:1rem;padding:.2rem .7rem;border-radius:2rem;background:rgba(255,255,255,.12)}
.bd.bad{background:var(--red);color:#fff;animation:fl .5s infinite alternate}
.bd.fire{background:var(--orange);color:#2a1000;animation:fl .4s infinite alternate}
.bd.cry{background:#3b6fd6}
.bd.dance{background:var(--purple)}
.task{background:rgba(0,0,0,.25);border-radius:.8rem;padding:.5rem .7rem;margin:.3rem 0 .5rem}
.task .tt{font-size:1.05rem;display:flex;justify-content:space-between;gap:.5rem}
.task .tt span:last-child{color:var(--yellow)}
.task.done{outline:.15rem solid var(--green)}
.sg{display:grid;grid-template-columns:repeat(4,1fr);gap:.3rem .6rem}
.sg div{font-size:.8rem;color:var(--dim);line-height:1.1}
.sg b{display:block;font-size:1.35rem;color:#fff;font-variant-numeric:tabular-nums}
#side{display:flex;flex-direction:column;gap:1rem}
#lb .row{display:flex;align-items:center;gap:.6rem;margin:.35rem 0;font-size:1.25rem}
#lb .row .n{width:7.5rem;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
#lb .row .b{flex:1;height:1rem;background:rgba(255,255,255,.1);border-radius:1rem;overflow:hidden}
#lb .row .b i{display:block;height:100%;border-radius:1rem;background:var(--c);transition:width .5s}
#lb .row .v{width:4rem;text-align:right;font-variant-numeric:tabular-nums}
#lb .crown{color:var(--yellow)}
canvas{width:100%;display:block;border-radius:.8rem;background:#0c0517}
#feed .it{font-size:1.15rem;padding:.35rem .6rem;border-left:.3rem solid var(--c,var(--pink));margin:.3rem 0;background:rgba(255,255,255,.05);border-radius:.4rem;animation:in .4s}
@keyframes in{from{opacity:0;transform:translateX(1.5rem)}to{opacity:1;transform:none}}
h2{font-size:1rem;letter-spacing:.14em;color:var(--dim);margin-bottom:.5rem}
.legend{display:flex;gap:.9rem;flex-wrap:wrap;font-size:.8rem;color:var(--dim);margin-top:.4rem}
.legend i{display:inline-block;width:.7rem;height:.7rem;border-radius:50%;margin-right:.25rem;vertical-align:middle}
/* results */
#results{text-align:center}
#results h1{font-size:4.6rem;margin:.4rem 0}
#results .sum{display:flex;justify-content:center;gap:1.2rem;flex-wrap:wrap;margin:1rem 0}
#results .sum .card{min-width:13rem}
#results .sum .big{font-size:2.8rem}
#awards{display:grid;grid-template-columns:repeat(auto-fit,minmax(18rem,1fr));gap:1rem;max-width:90rem;margin:1.2rem auto}
.aw{background:var(--card);border-radius:1.2rem;padding:1rem;border:.2rem solid var(--c)}
.aw .t{font-size:1.1rem;color:var(--yellow);letter-spacing:.08em}
.aw .p{font-size:2.2rem;color:var(--c)}
.aw .d{font-size:1.05rem;color:var(--dim)}
.good{color:var(--green)}.bad{color:var(--red)}
@media (max-width:900px){
 html{font-size:13px}
 #lobby .wrap{grid-template-columns:1fr}
 #lobby h1{font-size:3.2rem}#lobby .steps{font-size:1.4rem}
 #top{grid-template-columns:1fr 1fr}
 #main{grid-template-columns:1fr}
 #players{grid-template-columns:1fr}
 .big{font-size:2.4rem}
}
</style></head>
<body>
<div id="wait"><div class="spin"></div><h1 class="grad">Waiting for the host phone...</h1><div class="dim" style="font-size:1.4rem">Keep Goblin Time open on the host phone, on the same Wi-Fi as this screen.</div></div>

<div id="lobby" class="view"><div class="wrap">
 <div>
  <h1 class="grad">JOIN THE SHIFT</h1>
  <div class="steps">On your phone: open <b>Goblin Time</b> &rarr; <b>JOIN</b> &rarr; tap <b id="lhost">the host</b></div>
  <div class="host" id="lshop"></div>
  <div class="url dim">This screen: <span id="lurl"></span></div>
 </div>
 <div id="slots"></div>
</div></div>

<div id="game" class="view">
 <div id="top">
  <div class="box"><div class="lbl">DAY</div><div class="big grad" id="tDay">1</div></div>
  <div class="box"><div class="lbl" id="tClockL">TIME LEFT</div><div class="big" id="tClock">3:00</div></div>
  <div class="box"><div class="lbl">MONEY <span class="dim">vs RENT TONIGHT</span></div><div class="med"><span id="tMoney" style="color:var(--green)">$0</span> <span class="dim">/</span> <span id="tRent" style="color:var(--orange)">$0</span></div><div class="bar"><i id="tMoneyBar" style="width:0"></i></div></div>
  <div class="box"><div class="lbl">REP <span id="tRepN"></span></div><div class="bar rep" style="height:1.6rem;margin-top:.6rem"><i id="tRep" style="width:0"></i></div><div class="lbl" id="tServed" style="margin-top:.4rem"></div></div>
 </div>
 <div id="alerts"></div>
 <div id="main">
  <div id="players"></div>
  <div id="side">
   <div class="card" id="lb"><h2>MVP RIGHT NOW</h2><div id="lbRows"></div></div>
   <div class="card"><h2>THE SHOP <span id="hiredTxt" style="float:right"></span></h2><canvas id="map" width="760" height="560"></canvas>
    <div class="legend"><span><i style="background:#ff4b4b"></i>troublemaker</span><span><i style="background:#6bd64a"></i>goblin</span><span><i style="background:#fff"></i>customer</span><span><i style="background:#ff9a3c"></i>fire</span><span><i style="background:#8b5cf6"></i>manager</span></div></div>
   <div class="card" id="feed"><h2>WHAT JUST HAPPENED</h2><div id="feedRows"></div></div>
  </div>
 </div>
</div>

<div id="results" class="view">
 <div class="lbl" id="rDay"></div>
 <h1 class="grad" id="rTitle">DAY DONE</h1>
 <div class="sum" id="rSum"></div>
 <div id="awards"></div>
 <div class="card" style="max-width:40rem;margin:1rem auto;text-align:left"><h2>FINAL MVP</h2><div id="rLb"></div></div>
 <div class="dim" style="font-size:1.4rem" id="rHint"></div>
</div>

<script>
(function(){
"use strict";
var ICONS=["👨‍🍳","💵","🧹","🛡️"];
var $=function(id){return document.getElementById(id)};
function esc(s){return String(s==null?"":s).replace(/[&<>"']/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;","\"":"&quot;","'":"&#39;"}[c]})}
function fmtT(s){s=Math.max(0,Math.ceil(s));var m=Math.floor(s/60),r=s%60;return m+":"+(r<10?"0":"")+r}
var level=null,levelV=-2,lastOK=0,loadingLevel=false,last=null;

function show(id){["lobby","game","results"].forEach(function(v){$(v).classList.toggle("on",v===id)})}

function renderLobby(s){
 show("lobby");
 var j=s.join||{};
 $("lhost").textContent=j.host||"the host";
 $("lshop").textContent=j.shop||"";
 $("lurl").textContent=j.url||location.host;
 var h="";
 (s.players||[]).forEach(function(p,i){
  var human=!p.bot;
  h+='<div class="slot '+(human?"human":"bot")+'" style="--c:'+p.color+'"><div class="ic">'+ICONS[i]+'</div><div><div class="nm" style="color:'+(human?p.color:"#b9a6d6")+'">'+(human?esc(p.name):"open: "+esc(p.name)+" (bot)")+'</div><div class="rl">'+esc(p.role)+(human?(p.host?" - host":(p.connected?" - ready":" - reconnecting...")):" - a bot fills in until a friend joins")+'</div></div></div>';
 });
 $("slots").innerHTML=h;
}

function badges(p){
 var b="";
 if(p.status){var c=p.status==="ON FIRE"?"fire":(p.status==="DANCING"?"dance":"bad");b+='<span class="bd '+c+'">'+esc(p.status)+'</span>'}
 if(p.carry)b+='<span class="bd">CARRYING '+esc(String(p.carry).toUpperCase())+'</span>';
 if(!b)b='<span class="bd dim">working</span>';
 return b;
}
function stat(l,v){return'<div>'+l+'<b>'+v+'</b></div>'}

function renderPlayers(s){
 var h="";
 (s.players||[]).forEach(function(p,i){
  var st=p.stats||{};
  var t=p.task;
  var task="";
  if(t){
   var pct=t.target>0?Math.min(100,Math.round(100*t.progress/t.target)):0;
   task='<div class="task'+(t.done?" done":"")+'"><div class="tt"><span>'+esc(t.text)+(t.done?" - DONE!":"")+'</span><span>+$'+t.reward+'</span></div><div class="bar"><i style="width:'+pct+'%"></i></div><div class="lbl" style="margin-top:.25rem">'+t.progress+' / '+t.target+(t.left>0?'  -  '+Math.ceil(t.left)+'s left':'')+'</div></div>';
  }else task='<div class="task dim">No task right now</div>';
  h+='<div class="pc" style="--c:'+p.color+'"><div class="hd"><div class="ic">'+ICONS[i]+'</div><div><div class="nm">'+esc(p.name)+'</div><div class="rl">'+esc(p.role)+(p.bot?" (bot)":"")+(p.shoes?" - "+esc(p.shoes):"")+'</div></div><div class="mv">'+(p.mvp||0)+'<small>MVP PTS</small></div></div>'
  +'<div class="badges">'+badges(p)+'</div>'+task
  +'<div class="sg">'+stat("pizzas made",st.made||0)+stat("delivered",st.deliv||0)+stat("cash","$"+(st.cash||0))+stat("trouble stopped",st.trouble||0)
  +stat("goblins bonked",st.goblins||0)+stat("cleaned",st.cleaned||0)+stat("slaps",st.slaps||0)+stat("team slaps",st.teamSlaps||0)
  +stat("knocked out",st.knocked||0)+stat("slips",st.slips||0)+stat("yeets",st.yeets||0)+stat("pizzas eaten",st.eaten||0)+'</div></div>';
 });
 $("players").innerHTML=h;
}

function lbHTML(s){
 var ps=(s.players||[]).slice().sort(function(a,b){return(b.mvp||0)-(a.mvp||0)});
 var max=Math.max(1,ps.length?(ps[0].mvp||0):1);
 return ps.map(function(p,i){
  var w=Math.max(2,Math.round(100*Math.max(0,p.mvp||0)/max));
  return'<div class="row" style="--c:'+p.color+'"><div class="n" style="color:'+p.color+'">'+(i===0&&(p.mvp||0)>0?'<span class="crown">&#9733;</span> ':"")+esc(p.name)+'</div><div class="b"><i style="width:'+w+'%"></i></div><div class="v">'+(p.mvp||0)+'</div></div>';
 }).join("");
}

/* only when something new happened, so the slide-in animation plays once per line */
var feedKey=null;
function renderFeed(s){
 var f=(s.feed||[]).slice(-9).reverse(),h="";
 var key=f.map(function(it){return it.id+":"+it.t}).join("|");
 if(key===feedKey)return;
 feedKey=key;
 var cols=(s.players||[]).map(function(p){return p.color});
 f.forEach(function(it){h+='<div class="it" style="--c:'+(it.s>=0&&cols[it.s]?cols[it.s]:"#ff4fa3")+'">'+esc(it.t)+'</div>'});
 $("feedRows").innerHTML=h||'<div class="dim">Nothing yet. Give it a minute.</div>';
}

function renderTop(s){
 $("tDay").textContent=s.day;
 var ph=s.phase,t,l;
 if(ph==="prep"){l="DOORS OPEN IN";t=s.phaseTimer}else if(ph==="lastCall"){l="LAST CALL";t=s.phaseTimer}else{l="TIME LEFT";t=s.timeLeft}
 $("tClockL").textContent=l;$("tClock").textContent=fmtT(t);
 $("tClock").style.color=(ph==="shift"&&s.timeLeft<30)?"var(--red)":"#fff";
 var due=(s.rent||0)+(s.wages||0);
 $("tMoney").textContent="$"+s.money;$("tRent").textContent="$"+s.rent+(s.wages?" + $"+s.wages+" wages":"");
 $("tMoneyBar").style.width=Math.max(0,Math.min(100,due>0?100*s.money/due:100))+"%";
 $("tMoneyBar").style.background=s.money>=due?"linear-gradient(90deg,#2b8a3e,#4be37a)":"";
 $("tRep").style.width=Math.max(0,Math.min(100,s.rep))+"%";
 $("tRepN").textContent=Math.round(s.rep)+"%";
 $("tServed").textContent="SERVED "+s.served+"  LOST "+s.lost+"  TODAY $"+s.earnedToday;
 var a="";
 if(s.goblinTime>0)a+='<div class="alert gob">GOBLIN TIME! '+Math.ceil(s.goblinTime)+'s</div>';
 if(s.inspector)a+='<div class="alert insp">HEALTH INSPECTOR IS HERE</div>';
 $("alerts").innerHTML=a;
 var hd=s.hired||{};
 $("hiredTxt").textContent=(hd.total?hd.total+" hired":"")+(hd.manager?" + manager":"");
}

/* map */
function loadLevel(v){
 if(loadingLevel)return;loadingLevel=true;
 fetch("/level.json",{cache:"no-store"}).then(function(r){return r.json()}).then(function(l){level=l;levelV=v;loadingLevel=false}).catch(function(){loadingLevel=false});
}
var CC={",":"#150c22",".":"#43305e","#":"#9a86bd","C":"#c98a3a","D":"#e8c28a","=":"#2a2438","X":"#5a4478","E":"#7a6a98"};
function drawMap(s){
 var cv=$("map");if(!level||!cv)return;
 var W=level.w,H=level.h;
 var cw=cv.clientWidth||600;
 var ch=Math.round(cw*H/W);
 if(cv.width!==cw*2){cv.width=cw*2;cv.height=ch*2}
 var ctx=cv.getContext("2d"),k=cv.width/W;
 ctx.clearRect(0,0,cv.width,cv.height);
 cv.style.height=ch+"px";
 for(var z=0;z<H;z++){var row=level.rows[z];for(var x=0;x<W;x++){ctx.fillStyle=CC[row[x]]||"#222";ctx.fillRect(x*k,z*k,k+.5,k+.5)}}
 var un=s.unlockedIds||[];
 (level.stations||[]).forEach(function(st){
  if(st.u>=0&&un.indexOf(st.u)<0)return;
  ctx.fillStyle=st.k===1?"#ff9a3c":(st.k===2||st.k===3?"#e8c28a":(st.k===4?"#4be37a":(st.k===5?"#ffd23f":"#7d62a8")));
  st.c.forEach(function(c){ctx.fillRect(c[0]*k+1,c[1]*k+1,k-2,k-2)});
 });
 (level.tables||[]).forEach(function(t){
  var on=t.u<0||un.indexOf(t.u)>=0;ctx.fillStyle=on?"#a0693a":"#3a2a4a";
  t.c.forEach(function(c){ctx.fillRect(c[0]*k+2,c[1]*k+2,k-4,k-4)});
 });
 (s.messes||[]).forEach(function(m){ctx.fillStyle=m[2]===7?"#6b3b1a":"rgba(120,200,255,.6)";ctx.beginPath();ctx.arc(m[0]*k,m[1]*k,k*.4,0,7);ctx.fill()});
 (s.fires||[]).forEach(function(f){ctx.fillStyle="#ff9a3c";ctx.beginPath();ctx.arc((f[0]+.5)*k,(f[1]+.5)*k,k*.6,0,7);ctx.fill();ctx.fillStyle="#ffd23f";ctx.beginPath();ctx.arc((f[0]+.5)*k,(f[1]+.5)*k,k*.3,0,7);ctx.fill()});
 (s.cars||[]).forEach(function(c){ctx.fillStyle="#5aa8ff";ctx.fillRect((c[0]-.9)*k,(c[1]-1.6)*k,1.8*k,3.2*k)});
 var cols=(s.players||[]).map(function(p){return p.color}),names=(s.players||[]).map(function(p){return p.name});
 var top=[];
 (s.pts||[]).forEach(function(p){
  var t=p[0],x=p[1]*k,y=p[2]*k;
  if(t==="p"||t==="m"||t==="i"){top.push(p);return}
  var col=t==="g"?"#6bd64a":(t==="t"?"#ff4b4b":(t==="h"?"#9db4d8":"#ffffff")),r=t==="c"?.42:.55;
  ctx.fillStyle=col;ctx.beginPath();ctx.arc(x,y,r*k,0,7);ctx.fill();
  if(t==="t"){ctx.fillStyle="#fff";ctx.font="bold "+k*.8+"px sans-serif";ctx.textAlign="center";ctx.textBaseline="middle";ctx.fillText("!",x,y+k*.05)}
 });
 top.forEach(function(p){
  var t=p[0],x=p[1]*k,y=p[2]*k,col=t==="m"?"#8b5cf6":(t==="i"?"#ffd23f":(cols[p[3]]||"#fff"));
  var lab=t==="m"?"M":(t==="i"?"I":((names[p[3]]||"?").charAt(0).toUpperCase()));
  ctx.fillStyle=col;ctx.beginPath();ctx.arc(x,y,k*1.05,0,7);ctx.fill();
  ctx.lineWidth=k*.2;ctx.strokeStyle="#fff";ctx.stroke();
  ctx.fillStyle="#120820";ctx.font="900 "+k*1.3+"px sans-serif";ctx.textAlign="center";ctx.textBaseline="middle";ctx.fillText(lab,x,y+k*.08);
 });
}

function renderResults(s){
 show("results");
 var r=s.results||{};
 var over=s.phase==="gameOver";
 $("rDay").textContent="DAY "+(r.day||s.day);
 var title=over?(r.lose===1?"THE SHOP GOT SHUT DOWN":(r.lose===2?"EVICTED":"GAME OVER")):"SHIFT COMPLETE";
 $("rTitle").textContent=title;
 $("rSum").innerHTML=
  '<div class="card"><div class="lbl">EARNED</div><div class="big good">$'+(r.earned||0)+'</div></div>'
  +'<div class="card"><div class="lbl">RENT</div><div class="big '+(r.paid?"":"bad")+'">$'+(r.rent||0)+'</div><div class="lbl">'+(r.paid?"PAID":"NOT PAID")+'</div></div>'
  +(r.wages?'<div class="card"><div class="lbl">WAGES</div><div class="big">$'+r.wages+'</div></div>':"")
  +'<div class="card"><div class="lbl">BANK</div><div class="big">$'+(r.moneyAfter||0)+'</div></div>'
  +'<div class="card"><div class="lbl">REP</div><div class="big">'+Math.round(r.rep||0)+'%</div></div>'
  +'<div class="card"><div class="lbl">SERVED / LOST</div><div class="big">'+(r.served||0)+' / '+(r.lost||0)+'</div></div>';
 var cols=(s.players||[]).map(function(p){return p.color});
 $("awards").innerHTML=(r.awards||[]).map(function(a){
  var c=cols[a.slot]||"#ff4fa3";
  return'<div class="aw" style="--c:'+c+'"><div class="t">'+esc(a.title)+'</div><div class="p">'+esc(a.name)+'</div><div class="d">'+esc(a.detail)+'</div></div>';
 }).join("");
 $("rLb").innerHTML=lbHTML(s);
 $("rHint").textContent=over?"The host can play again on their phone.":"The host taps NEXT SHIFT on their phone.";
}

function render(s){
 last=s;
 if(s.levelV!==undefined&&s.levelV!==levelV&&s.phase!=="lobby")loadLevel(s.levelV);
 if(s.phase==="lobby"||s.phase==="none"){renderLobby(s);return}
 if(s.phase==="results"||s.phase==="gameOver"){renderResults(s);return}
 show("game");
 renderTop(s);renderPlayers(s);
 $("lbRows").innerHTML=lbHTML(s);
 renderFeed(s);drawMap(s);
}

function poll(){
 fetch("/state.json",{cache:"no-store"}).then(function(r){return r.json()}).then(function(s){
  lastOK=Date.now();$("wait").classList.remove("on");
  try{render(s)}catch(e){if(window.console)console.log(e)}
 }).catch(function(){}).then(function(){setTimeout(poll,500)});
}
setInterval(function(){if(Date.now()-lastOK>3000)$("wait").classList.add("on")},500);
window.addEventListener("resize",function(){if(last&&last.phase!=="lobby")try{drawMap(last)}catch(e){}});
document.addEventListener("dblclick",function(){var d=document.documentElement;if(d.requestFullscreen&&!document.fullscreenElement)d.requestFullscreen();else if(document.exitFullscreen)document.exitFullscreen()});
poll();
})();
</script>
</body></html>
"""#
}
