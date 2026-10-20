#!/usr/bin/env node
// Explicit installed-runtime probe. Never included in the automated test suite.
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {homedir} from 'node:os';
import {readFile} from 'node:fs/promises';
const base=homedir()+'/Library/Application Support/CompanionComputerUse/installed';
const transport=new StdioClientTransport({command:'/usr/bin/python3',args:[base+'/bootstrap.py','--profile',base+'/connection.json'],stderr:'pipe'});
const client=new Client({name:'installed-runtime-probe',version:'1'});
try{
 await client.connect(transport);
 const result=await client.callTool(process.argv[2]?{name:'js',arguments:{code:await readFile(process.argv[2],'utf8'),timeout_ms:30000}}:{name:'get_status',arguments:{}});
 console.log(JSON.stringify(result));if(result.isError)process.exitCode=1;
}finally{await client.close();}
