// All inputs and file operations are synthetic. Exercise the two import gates, including final apply.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { createContext, runInContext } from 'node:vm';

const ctx = createContext({});
for (const file of ['common/SplitScopeFingerprint', 'core/SmartRoutingRules', 'core/RulePackManager',
  'core/RulePackUpdateCoordinator', 'core/RulePackUpdate']) {
  const name = file.split('/')[1];
  const raw = readFileSync(new URL('../../app/entry/src/main/ets/' + file + '.ets', import.meta.url),'utf8');
  const code = stripTypeScriptTypes(raw, {mode:'strip'}).replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+/gm,'');
  ctx[name] = runInContext('(()=>{\n' + code + '\nreturn ' + name + ';})()',ctx);
}
const {SmartRoutingRules: Rules, RulePackManager: Manager, RulePackUpdateCoordinator: Coordinator,
  RulePackUpdate: Update} = ctx;
const hasher = {sha256Hex: text => createHash('sha256').update(text).digest('hex')};
function pack(edit = () => {}, version = '2026.12.21-r2') {
  const service = {id:'demo', groupId:'g', domains:['demo.example'], domainSuffixes:[],
    ipCidrs:[], dependencyServiceIds:[], sharedCdnNoteZh:''};
  const names = {domain_suffix:['cn'], domain:['example.cn']};
  const ip = {ip_cidr:['192.0.2.0/24']};
  edit({service, names, ip});
  const docs = [{version:3,rules:[names]}, {version:3,rules:[ip]},
    {schemaVersion:1,groups:[{id:'g', services:[service]}]}];
  const data = docs.map(d=>JSON.stringify(d));
  const files = ['cn_domains.json','cn_ip.json','service_groups.json'].map((name,i)=>({
    name, sizeBytes:Buffer.byteLength(data[i]), sha256:hasher.sha256Hex(data[i])
  }));
  const manifestJson=JSON.stringify({schemaVersion:1, packVersion:version, singBoxRuleSetVersion:3,
    builtAtUtc:'2026-12-21T00:00:00Z',upstreams:[],files,stats:{cnDomainFullCount:1,
    cnDomainSuffixCount:1,cnIpv4CidrCount:1,cnIpv6CidrCount:0,serviceGroupCount:1,serviceItemCount:1}});
  return {docs,bundle:{manifestJson,cnDomainsJson:data[0],cnIpJson:data[1],serviceGroupsJson:data[2]}};
}
function setup() {
  const map = new Map();
  let writes=0;
  const store={readText:k=>map.get(k)??null,writeTextAtomic(k,v){writes++;map.set(k,v);return true;},
    exists:k=>map.has(k), deleteKey:k=>map.delete(k)};
  const mgr=new Manager(store,hasher,'/memory',pack(undefined,'2026.12.21-r1').bundle);
  const preview=b=>{
    const pkg=Coordinator.buildPackageJson(b,'local_verified_release',hasher);
    return Coordinator.inspectAndPreviewLocalPackage(pkg,'rules.lfrules',Buffer.byteLength(pkg),mgr,hasher,[],false);
  };
  return {mgr,preview,writes:()=>writes};
}
const invalid = [
  ['IPv4 default',({ip})=>ip.ip_cidr.push('0.0.0.0/0')],
  ['mixed null',({ip})=>ip.ip_cidr.push(null)],
  ['padded prefix',({ip})=>ip.ip_cidr.push('203.0.113.0/024')],
  ['padded octet',({ip})=>ip.ip_cidr.push('010.0.0.0/8')],
  ['host bits',({ip})=>ip.ip_cidr.push('192.0.2.1/24')],
  ['IPv6 host bits',({ip})=>ip.ip_cidr.push('2001:db8::1/32')],
  ['mapped default',({ip})=>ip.ip_cidr.push('::ffff:0:0/96')],
  ['raw mapped file',({ip})=>ip.ip_cidr.push('::ffff:c000:200/120')],
  ['service default',({service})=>service.ipCidrs.push('0:0:0:0:0:ffff:0:0/96')],
  ['service mapped /7',({service})=>service.ipCidrs.push('::FFFF:8000:0/103')],
  ['empty suffix',({names})=>names.domain_suffix.push('')],
  ['generic suffix',({names})=>names.domain_suffix.push('com')],
  ['empty exact entry',({names})=>names.domain.push(' ')],
  ['bad service dependency',({service})=>{service.dependencyServiceIds=[null];}],
  ['bad service note',({service})=>{service.sharedCdnNoteZh=null;}]
];
test('mapped /96 would match unrelated IPv4 addresses after service compilation',()=>{
  for(const ip of ['192.0.2.12','198.51.100.4','203.0.113.89'])assert.equal(Rules.matchesCidr(ip,'::ffff:0:0/96'),true);
});
for(const [name,edit] of invalid){
  test('rule import refuses '+name+' before any write',()=>{
    const {mgr,preview,writes}=setup();
    const prev=writes(),active=mgr.getActiveSlotGeneration();
    const {bundle,docs}=pack(edit);
    const check=Update.checkContent(...docs);
    const local=preview(bundle);
    const result=mgr.applyVerifiedUpdate(bundle);
    assert.deepEqual([check?.errorCode,local.ok,result.ok,writes()-prev,mgr.getActiveSlotGeneration()-active],
      ['ERR_PACK_CONTENT',false,false,0,0]);
  });
}
test('both import gates accept canonical ranges and an explicitly normalized mapped service',()=>{
  const {mgr,preview}=setup();
  const {bundle,docs}=pack(({service,ip})=>{
    ip.ip_cidr.push('2001:db8::/32','2001:db8:8000::/33','192.0.2.255/32');
    service.ipCidrs.push('::ffff:c000:0/104','::ffff:c000:200/120','::ffff:c000:208/128');
  });
  assert.equal(Update.checkContent(...docs),null);
  assert.equal(preview(bundle).ok,true);
  assert.equal(mgr.applyVerifiedUpdate(bundle).ok,true);
  assert.equal(Rules.matchesCidr('192.0.2.11','::ffff:c000:200/120'),true);
  assert.equal(Rules.matchesCidr('192.0.3.11','::ffff:c000:200/120'),false);
});
test('legacy local services resolve without inventing matches or rewriting the supplied file',()=>{
  const {mgr,preview}=setup();
  const {bundle}=pack(({service})=>{
    for(const key of ['groupId','ipCidrs','domainSuffixes','dependencyServiceIds','sharedCdnNoteZh'])delete service[key];
  });
  const text=bundle.serviceGroupsJson;
  assert.equal(preview(bundle).ok,true);
  assert.equal(mgr.applyVerifiedUpdate(bundle).ok,true);
  const r=Rules.resolveSelectedServices(mgr.getServiceGroups(),['demo']);
  assert.deepEqual([Array.from(r.domains),Array.from(r.domainSuffixes),Array.from(r.ipCidrs)],[['demo.example'],[],[]]);
  assert.equal(bundle.serviceGroupsJson,text);
});
