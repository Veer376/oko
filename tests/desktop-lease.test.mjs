import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,readFile,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {DesktopLease} from '../dist/desktop-lease.js';
test('whole-cell desktop lease refuses competitors and never reaps uncertain owners',async()=>{
 const root=await mkdtemp(join(tmpdir(),'desktop-owner-'));try{
  const path=join(root,'owner'),a=new DesktopLease(path),b=new DesktopLease(path);
  await a.acquire();await assert.rejects(b.acquire(),/busy/);
  assert.equal((await b.status()).busy,true);
  await a.release();await b.acquire();await b.release();
  await a.acquire();const record=JSON.parse(await readFile(join(path,'owner.json'),'utf8'));record.pid=2147483647;
  await writeFile(join(path,'owner.json'),JSON.stringify(record));
  await assert.rejects(b.acquire(),/busy/);await assert.rejects(a.release(),/changed/);
 }finally{await rm(root,{recursive:true,force:true});}
});
