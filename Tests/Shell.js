// Apple's jsc shell has setTimeout but no matching clearTimeout.
if(typeof clearTimeout==='undefined'){
  const delay=setTimeout;
  globalThis.setTimeout=(fn,ms)=>{
    const id={active:true};
    delay(()=>{if(id.active)fn();},ms);
    return id;
  };
  globalThis.clearTimeout=id=>{if(id)id.active=false;};
}
