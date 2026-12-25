'use strict';
const modelPool = new Models(globalThis.Translator);
const samples = {en:'Welcome to the call.',zh:'欢迎参加通话。','zh-Hant':'歡迎參加通話。',es:'Bienvenido a la llamada.',ja:'こんにちは。',pt:'Bem-vindo à chamada.',ko:'안녕하세요.'};
Object.assign(samples,{ar:'مرحبا بك',bn:'স্বাগতম',bg:'Добре дошли',cs:'Vítejte',da:'Velkommen',de:'Willkommen',el:'Καλώς ήρθατε',fi:'Tervetuloa',fr:'Bienvenue',he:'ברוכים הבאים',hi:'आपका स्वागत है',hr:'Dobro došli',hu:'Üdvözöljük',id:'Selamat datang',it:'Benvenuto',kn:'ಸ್ವಾಗತ',lt:'Sveiki atvykę',mr:'स्वागत आहे',nl:'Welkom',no:'Velkommen',pl:'Witamy',ro:'Bine ați venit',ru:'Добро пожаловать',sk:'Vitajte',sl:'Dobrodošli',sv:'Välkommen',ta:'வரவேற்கிறோம்',te:'స్వాగతం',th:'ยินดีต้อนรับ',tr:'Hoş geldiniz',uk:'Ласкаво просимо',vi:'Chào mừng bạn'});
class Duplex {
  constructor(pool,emit) {this.pool=pool;this.emit=emit;this.version=0;this.lanes={};}
  close() {
    ++this.version;
    for(const lane of Object.values(this.lanes)) lane.pipe?.cancel();
    this.lanes={};
  }
  async configure(config) {
    this.close();
    const version=this.version;
    const active=()=>this.version===version;
    const status=(state,message,extra={})=>{if(active()) this.emit({kind:'status',session:config.session,state,message,...extra});};
    const enable=async (side,from,to)=>{
      const lane=this.lanes[side]={from,to,n:0};
      const model=await this.pool.get(from,to,msg=>status('loading',msg));
      if(!active())return;
      const before=performance.now();
      const sample=samples[from] || '123';
      const translated=await model.translate(sample);
      if(!translated?.trim()) throw Error('Chrome returned empty text.');
      const ms=Math.round(performance.now()-before);
      if(!active())return;
      lane.pipe=new Pipeline(model,(result,final,live)=>{
        if(!active() || !live)return;
        lane.reply={kind:'caption',session:config.session,side,n:lane.n,text:result.translated,ms:result.ms,final};
        this.emit(lane.reply);
      },err=>{if(active()){this.pool.drop(from+'-'+to);status('error',err.message);}});
      return from+' → '+to+'   '+sample+'  /  '+translated+'   ('+ms+' ms)';
    };
    try {
      status('loading','Checking language packs');
      const jobs=[];
      if(config.out)jobs.push(enable('out',config.from,config.to));
      if(config.in)jobs.push(enable('in',config.to,config.from));
      const proofs=await Promise.all(jobs);
      if(active())status('ready','Ready on device',{proof:proofs.join('\n')});
    }catch(e){
      if(active()){
        this.close();
        this.emit({session:config.session,kind:'status',state:'error',message:e.name==='NotAllowedError'?'Click Prepare in Chrome to authorize the language pack.':e.message});
      }
    }
  }
  handle(job) {
    const lane=this.lanes[job.side];
    if(!lane?.pipe || job.n<lane.n)return;
    // Repeat the response if a loopback report was lost, without enqueuing
    // another translation when the original request is still running.
    if(job.n===lane.n) {
      if(lane.reply?.n===job.n)this.emit(lane.reply);
      return;
    }
    lane.n=job.n;
    // Native recognition can repeat the same hypothesis with a newer timestamp.
    if(lane.pipe.current===clean(job.text) && !job.final && lane.pipe.last?.text===clean(job.text)){
      lane.reply={kind:'caption',session:job.session,side:job.side,n:job.n,text:lane.pipe.last.translated,ms:lane.pipe.last.ms,final:false};
      this.emit(lane.reply);return;
    }
    lane.pipe.submit(job.text,job.final);
  }
}
if(typeof document!=='undefined'){
 const $=id=>document.getElementById(id);
 const token=location.hash.slice(1);
 const request=(path,body)=>fetch('/'+path,{method:'POST',headers:{'Content-Type':'application/json','X-Luke':token},body:JSON.stringify(body),cache:'no-store',signal:AbortSignal.timeout(15000)});
 let config=null,detector,connection=true;
 function emit(data){
   if(data.kind==='status'){
     $('state').textContent=data.message;
     $('proof').textContent=data.proof||'';
     $('prepare').hidden=data.state!=='error';
     $('prepare').disabled=false;
   }
   if(token && connection) request('report',data).catch(()=>{});
 }
 const engine=new Duplex(modelPool,emit);
 if(globalThis.LanguageDetector){
   LanguageDetector.availability().then(state=>{
     $('identify').hidden=state!=='downloadable';
     if(state==='available') $('detection').textContent='Automatic text detection available.';
   }).catch(()=>{});
   $('identify').onclick=async()=>{
     $('identify').disabled=true;
     try{
       detector=LanguageDetector.create();
       await detector;
       $('identify').hidden=true;
       $('detection').textContent='Automatic text detection enabled.';
     }catch{detector=null;$('identify').disabled=false;$('detection').textContent='Detection unavailable.';}
   };
 }
 function setup(c) {
   config=c;
   $('pair').textContent=c.from+'  '+(c.in && c.out?'↔':c.in?'←':'→')+'  '+c.to;
   $('prepare').hidden=true;
   engine.configure(c);
 }
 $('prepare').onclick=()=>{ $('prepare').disabled=true;setup(config); };
 async function detect(j){
   try {
     if(!globalThis.LanguageDetector || !j.final || j.text.length<5)return;
     if(!detector && await LanguageDetector.availability()!=='available')return;
     detector ||= LanguageDetector.create();
     const [guess]=await (await detector).detect(j.text);
     if(guess?.confidence>.82) emit({kind:'detected',session:j.session,side:j.side,n:j.n,text:guess.detectedLanguage});
   }catch{detector=null;}
 }
 async function loop() {
   let failures=0;
   while(connection){
     try{
       const res=await request('poll',{session:config?.session||''});
       if(res.status===403)break;
       const commands=await res.json();
       failures=0;
       for(const j of commands){
         if(j.kind==='stop'){engine.close();config=null;$('state').textContent='Stopped';$('prepare').hidden=true;}
         else if(j.kind==='setup' && config?.session!==j.session)setup(j);
         else if(j.session===config?.session && j.kind==='speech'){engine.handle(j);detect(j);}
       }
     }catch{
       if(++failures>10)break;
       await new Promise(done=>setTimeout(done,700));
     }
   }
   connection=false;engine.close();$('state').textContent='Disconnected. Close this tab and reopen Chrome from MeowLingo.';$('prepare').hidden=true;
 }
 if(token)loop();
 else {
   config={out:true,in:true,from:'en',to:'zh',session:'test'};
   $('pair').textContent='English ↔ Mandarin · Self-test';
   $('state').textContent='Click to test the real Chrome translator.';
   $('prepare').hidden=false;
 }
}
