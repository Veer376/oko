import {constants} from 'node:fs';
import {open} from 'node:fs/promises';
/** Credential contents stay in the connection process. Errors never include contents. */
export async function readExtensionToken(path:string):Promise<string>{
  const file=await open(path,constants.O_RDONLY|constants.O_NOFOLLOW);
  try{
    const stat=await file.stat();
    if(!stat.isFile()||(stat.mode&0o077)!==0||stat.uid!==process.getuid?.()||stat.size>4096)throw new Error('Private owned extension token file required');
    const lines=(await file.readFile('utf8')).split(/\r?\n/).map(x=>x.trim()).filter(x=>x&&!x.startsWith('#'));
    if(lines.length!==1)throw new Error('Invalid extension token configuration');
    const match=/^(?:export\s+)?PLAYWRIGHT_MCP_EXTENSION_TOKEN\s*=\s*(['"]?)([A-Za-z0-9_-]{43})\1$/.exec(lines[0]);
    if(!match)throw new Error('Invalid extension token configuration');
    return match[2];
  }finally{await file.close();}
}
