const test=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),os=require('node:os'),path=require('node:path'),crypto=require('node:crypto');
const {spawnSync}=require('node:child_process');
const repo=path.resolve(__dirname,'../..'),suite=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'aport-enterprise-paths-'))),dist=path.join(suite,'dist');
const build=spawnSync('bash',[path.join(repo,'scripts/bundle-enterprise-scripts.sh')],{cwd:repo,env:{...process.env,APORT_BUNDLE_DIST_DIR:dist},encoding:'utf8'});
assert.equal(build.status,0,build.stderr||build.stdout);
test.after(()=>fs.rmSync(suite,{recursive:true,force:true}));
const digest=file=>crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
const legacy='APORT_AGENT_ID="ap_path_test"\nAPORT_RUNTIME_API_KEY="apk_runtime_fixture"\nAPORT_TENANT_REF="fixture"\n';
function fixture(){
 const root=fs.mkdtempSync(path.join(suite,'case-')),home=path.join(root,'home'),state=path.join(root,'state'),external=path.join(root,'external'),bin=path.join(root,'bin');
 for(const dir of [home,state,external,bin,path.join(home,'.claude/aport')])fs.mkdirSync(dir,{recursive:true});
 const hook=path.join(root,'aport-claude-code-hook.sh');fs.writeFileSync(hook,'#!/bin/sh\nexit 0\n',{mode:0o700});
 fs.writeFileSync(path.join(home,'.claude/settings.json'),JSON.stringify({hooks:{PreToolUse:[{hooks:[{command:hook}]}]}}));
 fs.writeFileSync(path.join(home,'.claude/aport/guardrail-mode.env'),"APORT_ENFORCEMENT_MODE='warn'\n");
 fs.writeFileSync(path.join(state,'state.env'),legacy,{mode:0o600});
 for(const tool of ['curl','npx'])fs.writeFileSync(path.join(bin,tool),'#!/bin/sh\nprintf "%s\\n" '+tool+' >> "$APORT_TEST_CALLS"\nexit 0\n',{mode:0o700});
 return {root,home,state,external,bin,calls:path.join(root,'calls')};
}
function plant(f,kind){
 let target;
 if(kind==='state file symlink'||kind==='state hard link'){
  target=path.join(f.external,'state.env');fs.writeFileSync(target,legacy,{mode:0o600});fs.unlinkSync(path.join(f.state,'state.env'));
  if(kind==='state file symlink')fs.symlinkSync(target,path.join(f.state,'state.env'));else fs.linkSync(target,path.join(f.state,'state.env'));
 }else if(kind==='state directory symlink'){
  target=path.join(f.external,'state.env');fs.writeFileSync(target,legacy,{mode:0o600});fs.rmSync(f.state,{recursive:true});fs.symlinkSync(f.external,f.state,'dir');
 }else if(kind==='state ancestor symlink'){
  const dir=path.join(f.external,'nested');fs.mkdirSync(dir);target=path.join(dir,'state.env');fs.writeFileSync(target,legacy,{mode:0o600});const link=path.join(f.root,'state-parent');fs.symlinkSync(f.external,link,'dir');f.state=path.join(link,'nested');
 }else if(kind==='runtime file symlink'){
  target=path.join(f.external,'runtime.env');fs.writeFileSync(target,'outside-runtime-sentinel\n');fs.unlinkSync(path.join(f.home,'.claude/aport/guardrail-mode.env'));fs.symlinkSync(target,path.join(f.home,'.claude/aport/guardrail-mode.env'));
 }else if(kind==='runtime directory symlink'){
  target=path.join(f.external,'guardrail-mode.env');fs.writeFileSync(target,'outside-runtime-sentinel\n');fs.rmSync(path.join(f.home,'.claude/aport'),{recursive:true});fs.symlinkSync(f.external,path.join(f.home,'.claude/aport'),'dir');
 }else if(kind==='framework directory symlink'){
  const moved=path.join(f.external,'claude');fs.renameSync(path.join(f.home,'.claude'),moved);fs.symlinkSync(moved,path.join(f.home,'.claude'),'dir');target=path.join(moved,'aport/guardrail-mode.env');
 }else if(kind==='target home symlink'){
  const moved=path.join(f.external,'home');fs.renameSync(f.home,moved);fs.symlinkSync(moved,f.home,'dir');target=path.join(moved,'.claude/aport/guardrail-mode.env');
 }else throw Error(kind);
 return target;
}
for(const entry of ['thin','bundled'])for(const action of ['install','compliance','repair','uninstall'])for(const kind of ['state file symlink','state directory symlink','state ancestor symlink','state hard link','runtime file symlink','runtime directory symlink','framework directory symlink','target home symlink']){
 test(`${entry} ${action} rejects ${kind} before effects`,()=>{
  const f=fixture(),outside=plant(f,kind),before=digest(outside);
  if(action==='repair')fs.unlinkSync(path.join(f.home,'.claude/settings.json'));
  const name=action==='install'?'deploy':action==='uninstall'?'uninstall':'enforce';
  const script=entry==='thin'?path.join(repo,'enterprise-scripts',`aport-device-${name}.sh`):path.join(dist,`aport-device-${name}.bundled.sh`);
  const env={...process.env,PATH:f.bin+path.delimiter+process.env.PATH,APORT_SKIP_USER_SWITCH:'1',APORT_TARGET_USER:'testuser',APORT_TARGET_HOME:f.home,APORT_STATE_DIR:f.state,APORT_DEVICE_ID:'path-test',APORT_API_KEY:'apk_enrollment_fixture',APORT_TEMPLATE_ID:'ap_template_fixture',APORT_FRAMEWORK:'claude-code',DISABLE_DEVICE_INFO:'1',APORT_TEST_CALLS:f.calls};
  for(const key of ['APORT_STATE_FILE','APORT_DEVICE_COMMAND','APORT_ENFORCEMENT_MODE','APORT_ENFORCEMENT','APORT_GUARDRAIL_ENFORCEMENT'])delete env[key];
  const result=spawnSync('bash',[script],{cwd:repo,env,encoding:'utf8',timeout:10000});
  assert.equal(digest(outside),before,'external symlink/hard-link target must remain unchanged');
  assert.notEqual(result.status,0,'unsafe managed path must be rejected');
  assert.match(result.stdout+result.stderr,/symlink|hard link|Unsafe managed path/i,'path safety check must be reached');
  assert.equal(fs.existsSync(f.calls),false,'refuse before enrollment, installer or reset calls');
 });
}

for(const entry of ['thin','bundled'])for(const action of ['install','compliance','repair'])for(const kind of ['empty','malformed','truncated','duplicate','invalid-pending','oversized','unreadable']){
 test(`${entry} ${action} rejects ${kind} existing state without reenrollment`,{skip:kind==='unreadable'&&typeof process.getuid==='function'&&process.getuid()===0},()=>{
  const f=fixture(),stateFile=path.join(f.state,'state.env'),runtime=path.join(f.home,'.claude/aport/guardrail-mode.env');
  const contents={empty:'',malformed:'not a state record\n',truncated:'APORT_AGENT_ID="ap_incomplete\n',duplicate:legacy+'APORT_ENFORCEMENT_MODE="warn"\nAPORT_ENFORCEMENT_MODE="enforce"\n','invalid-pending':legacy+'APORT_INSTALLATION_PENDING="0"\n',oversized:legacy+'APORT_EXTRA='+JSON.stringify('x'.repeat(65536))+'\n',unreadable:legacy};
  fs.writeFileSync(stateFile,contents[kind]);const stateBefore=digest(stateFile),runtimeBefore=digest(runtime);
  if(action==='repair')fs.unlinkSync(path.join(f.home,'.claude/settings.json'));
  if(kind==='unreadable')fs.chmodSync(stateFile,0);
  const name=action==='install'?'deploy':'enforce',script=entry==='thin'?path.join(repo,'enterprise-scripts',`aport-device-${name}.sh`):path.join(dist,`aport-device-${name}.bundled.sh`);
  const env={...process.env,PATH:f.bin+path.delimiter+process.env.PATH,APORT_SKIP_USER_SWITCH:'1',APORT_TARGET_USER:'testuser',APORT_TARGET_HOME:f.home,APORT_STATE_DIR:f.state,APORT_DEVICE_ID:'path-test',APORT_API_KEY:'apk_enrollment_fixture',APORT_TEMPLATE_ID:'ap_template_fixture',APORT_FRAMEWORK:'claude-code',DISABLE_DEVICE_INFO:'1',APORT_TEST_CALLS:f.calls};
  for(const key of ['APORT_STATE_FILE','APORT_DEVICE_COMMAND','APORT_ENFORCEMENT_MODE','APORT_ENFORCEMENT','APORT_GUARDRAIL_ENFORCEMENT'])delete env[key];
  const result=spawnSync('bash',[script],{cwd:repo,env,encoding:'utf8',timeout:10000});
  if(kind==='unreadable')fs.chmodSync(stateFile,0o600);
  assert.notEqual(result.status,0,'invalid existing state must fail closed');
  assert.match(result.stdout+result.stderr,/Cannot read valid APort state/,'state read failure must be explicit');
  assert.equal(digest(stateFile),stateBefore,'existing state must remain unchanged');assert.equal(digest(runtime),runtimeBefore,'existing runtime mode must remain unchanged');
  assert.equal(fs.existsSync(f.calls),false,'invalid state cannot trigger reenrollment, installation or mode fallback');
 });
}
