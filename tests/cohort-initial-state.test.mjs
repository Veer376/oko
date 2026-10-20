import test from 'node:test';import assert from'node:assert/strict';import{normalizedCohortInitial as normalize}from'../scripts/lib/cohort-initial-state.mjs';
test('rich initial state uses actual target and clipboard; sibling payload remains an effect invariant',()=>{
 const a={active:true,windows:[{title:'A',text:'one',key:false,frame:{x:1},backingScale:2}],richPaste:{text:'baseline',selection:[0,8],key:true,frame:{x:2},backingScale:2,boldUTF16Length:0,italicUTF16Length:0}};
 const b=structuredClone(a);b.windows[0].text='another';const clip={status:'captured',sha256:'same',changeCount:1};
 assert.deepEqual(normalize({lab:'rich'},a,clip),normalize({lab:'rich'},b,{...clip,changeCount:20}));
 assert.notDeepEqual(normalize({},a),normalize({},b));
 b.richPaste.text='different';assert.notDeepEqual(normalize({lab:'rich'},a,clip),normalize({lab:'rich'},b,clip));
 b.richPaste.text='baseline';b.windows[0].frame.x=3;assert.notDeepEqual(normalize({lab:'rich'},a,clip),normalize({lab:'rich'},b,clip));
 assert.notDeepEqual(normalize({lab:'rich'},a,clip),normalize({lab:'rich'},a,{...clip,sha256:'changed'}));
});
