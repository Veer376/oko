// The rich editor is a separate window. Its sibling values are not inputs to
// paste routing; their complete before/after contents remain in effect checks.
export function normalizedCohortInitial(spec,before,clipboard){
 const windows=before.windows.map(w=>({title:w.title,...(spec.lab==='rich'?{}:{text:w.text}),key:w.key,frame:w.frame,scale:w.backingScale}));
 const result={windows,active:before.active};
 if(spec.lab==='rich'){
  const r=before.richPaste;
  result.rich={text:r.text,selection:r.selection,key:r.key,frame:r.frame,scale:r.backingScale,boldUTF16Length:r.boldUTF16Length,italicUTF16Length:r.italicUTF16Length};
  const {changeCount,...fingerprint}=clipboard;result.clipboard=fingerprint;
 }
 return result;
}
