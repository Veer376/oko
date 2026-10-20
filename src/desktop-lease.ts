import {mkdir,readFile,writeFile,rm,lstat} from 'node:fs/promises';
import {join,dirname} from 'node:path';
import {randomUUID} from 'node:crypto';
import {controlFailure} from './control-error.js';

/** One desktop cell, across local clients. Dead owners are deliberately not reaped. */
export class DesktopLease {
 private token?:string;
 private releasing?:Promise<void>;
 constructor(private readonly path:string){}
 async acquire(){
  await mkdir(dirname(this.path),{recursive:true,mode:0o700});
  try{await mkdir(this.path,{mode:0o700});}catch(error){
   if((error as NodeJS.ErrnoException).code==='EEXIST')throw controlFailure('competing_client','readiness','Desktop busy or prior cleanup unconfirmed; no input admitted. Wait for confirmed retirement.','wait_for_owner');
   throw error;
  }
  const token=randomUUID();
  try{await writeFile(join(this.path,'owner.json'),JSON.stringify({version:1,pid:process.pid,token,startedAt:new Date().toISOString()}),{mode:0o600,flag:'wx'});this.token=token;}
  catch(error){/* An incomplete owner record remains fenced. */throw error;}
 }
 admissionToken():string {if(!this.token)throw new Error('Desktop admission required');return this.token;}
 release():Promise<void>{
  if(this.releasing)return this.releasing;
  this.releasing=this.releaseOwned().finally(()=>{this.releasing=undefined;});return this.releasing;
 }
 private async releaseOwned(){
  if(!this.token)return;
  const owner=JSON.parse(await readFile(join(this.path,'owner.json'),'utf8'));
  if(owner.token!==this.token||owner.pid!==process.pid)throw new Error('Desktop owner changed; cleanup remains fenced');
  await rm(this.path,{recursive:true});this.token=undefined;
 }
 async status(){
  try{const stat=await lstat(this.path);return {busy:true,ownedByConnection:!!this.token,cleanup:stat.isDirectory()?'pending_or_unconfirmed':'invalid_owner'};}
  catch(error){if((error as NodeJS.ErrnoException).code==='ENOENT')return {busy:false,ownedByConnection:false,cleanup:'confirmed'};throw error;}
 }
}
