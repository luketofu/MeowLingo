'use strict';
const wait=async()=>{for(let i=0;i<15;i++) await Promise.resolve();};
let count=0;
function test(label,value){if(!value)throw Error(label);print('PASS '+label);count++;}
async function run(){
 const calls=[],messages=[],releases={};
 let setups=0;
 const models=new Models({
   availability:async()=> 'available',
   create:async options=>{
     setups++;
     return {translate:text=>{
       const language=options.targetLanguage;
       if(Object.values(samples).includes(text))return Promise.resolve(language+' sample');
       calls.push(text);
       return new Promise(done=>{releases[text]=()=>done(language+' '+text);});
     }};
   }
 });
 const duplex=new Duplex(models,m=>messages.push(m));
 const config={session:'A',from:'en',to:'zh',out:true,in:true};
 await duplex.configure(config);
 test('two simulated model calls required before ready',messages.at(-1).state==='ready' && setups===2 && messages.at(-1).proof.includes('zh → en'));
 const speech=(side,text,n,final=false)=>duplex.handle({side,text,n,final,session:'A'});
 const captions=()=>messages.filter(m=>m.kind==='caption');
 speech('in','早',1);speech('out','hi',1);
 test('independent in-flight recognition updates',calls.length===2);
 speech('out','hi there',2);speech('out','hi there Luke',3,true);
 releases['早']();await wait();
 test('incoming result arrives first',captions().at(-1).text==='en 早' && captions().at(-1).side==='in');
 releases.hi();await wait();
 test('skip stale and superseded results',calls.length===3 && !calls.includes('hi there') && captions().length===1);
 releases['hi there Luke']();await wait();
 test('latest outgoing final',captions().at(-1).n===3 && captions().at(-1).text==='zh hi there Luke');
 speech('out','old',2,true);test('reject old revision',calls.length===3);
 speech('out','pending',4,true);duplex.close();releases.pending();await wait();
 test('stop discards late reply',captions().length===2);
 await duplex.configure({...config,session:'B'});
 test('warm restart reuses both models',setups===2);
 duplex.handle({side:'out',text:'retry',session:'B',n:1,final:true});
 duplex.handle({side:'out',text:'retry',session:'B',n:1,final:true});
 releases.retry();await wait();
 const once=captions().length;
 duplex.handle({side:'out',text:'retry',session:'B',n:1,final:true});
 test('retry replays a lost report without duplicate translation',calls.filter(t=>t==='retry').length===1 && captions().length===once+1 && captions().at(-1).text==='zh retry');
 const broken=new Duplex(new Models(undefined),m=>messages.push(m));
 await broken.configure(config);
 test('no substitute engine when Chrome missing',messages.at(-1).state==='error');
 const denied=new Duplex(new Models({availability:async()=>'downloadable',create:async()=>{throw {name:'NotAllowedError'};}}),m=>messages.push(m));
 await denied.configure(config);
 test('user gesture request for blocked download',messages.at(-1).message.includes('Prepare'));
 const empty=new Duplex(new Models({availability:async()=>'available',create:async()=>({translate:async()=>''})}),m=>messages.push(m));
 await empty.configure(config);
 test('reject empty model output',messages.at(-1).state==='error');
 print(count+' engine checks passed');quit(0);
}
run().catch(e=>{print(e,e.stack);quit(1);});
