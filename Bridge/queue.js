function clean(s) { return s.trim().replace(/\s+/g,' '); }

class Models {
  constructor(api) { this.api = api; this.entries = new Map(); }
  get(from,to,progress) {
    if (from === to) return Promise.resolve({translate:async text=>text});
    if (!this.api) return Promise.reject(Error('Open this app in an up-to-date desktop Google Chrome.'));
    const key = from+'-'+to;
    const hit = this.entries.get(key);
    if (hit) {
      hit.progress = progress;
      this.entries.delete(key);
      this.entries.set(key, hit);
      return hit.promise;
    }
    const entry = {progress};
    this.entries.set(key,entry);
    const options = {sourceLanguage:from,targetLanguage:to};
    entry.promise = (async()=>{
      const availability = await this.api.availability(options);
      if (availability === 'unavailable') throw Error('Chrome cannot translate this pair. Check language support and free disk space.');
      entry.progress?.(availability === 'available' ? 'Loading model' : 'Preparing language pack');
      const model = await this.api.create({...options, monitor(m) {
        m.addEventListener('downloadprogress',e=>entry.progress?.('Downloading · '+Math.round(e.loaded*100)+'%'));
      }});
      if (this.entries.get(key)!==entry) {
        model.destroy?.();
        throw Error('Model released');
      }
      return model;
    })().catch(err=>{
      if(this.entries.get(key)===entry) this.entries.delete(key);
      throw err;
    });
    // Bound resident language pairs when switching repeatedly during a stream.
    if(this.entries.size>3) this.drop(this.entries.keys().next().value);
    return entry.promise;
  }
  drop(key) {
    const old = this.entries.get(key);
    this.entries.delete(key);
    old?.promise.then(m=>m.destroy?.(),()=>{});
  }
}

// One in flight, one replaceable interim. Final results skip the throttle.
// Revision numbers guard the display. Finalized lines can still enter history.
class Pipeline {
  constructor(model,output,fail,interval=80) {
    Object.assign(this,{model,output,fail,interval});
    this.revision=0; this.lastStart=-Infinity; this.finals=[];
  }
  submit(value,final=false) {
    const text=clean(value);
    if(!text || this.closed || (!final && this.current===text)) return;
    this.current=final ? '' : text;
    const job={text,final,id:++this.revision};
    this.pending=null;
    if(final) this.finals.push(job);
    else this.pending=job;
    this.pump();
  }
  async pump() {
    clearTimeout(this.timer);
    if(this.busy || this.closed) return;
    const job=this.finals[0] || this.pending;
    if(!job) return;
    const reuse=this.last?.text===job.text;
    const wait=this.interval-(performance.now()-this.lastStart);
    // Background Chrome can clamp timers to seconds. Never wait on a clamped
    // timer for a partial result. Native poll coalescing still bounds the queue.
    const hidden=typeof document!=='undefined' && document.hidden;
    if(!reuse && !job.final && wait>0 && !hidden) {
      this.timer=setTimeout(()=>this.pump(),Math.ceil(wait)); return;
    }
    if(job.final) this.finals.shift(); else this.pending=null;
    this.busy=true;
    let result=this.last;
    try {
      if(!reuse) {
        this.lastStart=performance.now();
        const translated=await this.model.translate(job.text);
        result=this.last={text:job.text,translated,ms:Math.round(performance.now()-this.lastStart)};
      }
    } catch(err) {
      if(!this.closed) this.fail(err);
      return;
    } finally { this.busy=false; }
    if(this.closed) return;
    const live=job.id===this.revision;
    if(live || job.final) this.output(result,job.final,live);
    this.pump();
  }
  cancel() { this.closed=true; clearTimeout(this.timer); this.finals=[]; this.pending=null; }
}

