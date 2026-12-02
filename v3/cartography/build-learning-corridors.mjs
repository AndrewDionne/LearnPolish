// Generate visual learning corridors from the pinned offline generalized atlas.
// This is not a routable road network or turn-by-turn navigation.
import fs from 'node:fs';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
function buildCorridors(detail,map) {
  const dist=(a,b)=>Math.hypot(a[0]-b[0],a[1]-b[1]);
  const nodes=[],edges=[],index=new Map(),bins=new Map(),gap=1.2;
  const key=(x,y)=>`${x},${y}`;
  function node(p) {const k=key(...p);if(index.has(k))return index.get(k);const i=nodes.length;index.set(k,i);nodes.push(p);edges.push([]);const b=key(Math.floor(p[0]/gap),Math.floor(p[1]/gap));if(!bins.has(b))bins.set(b,[]);bins.get(b).push(i);return i;}
  function edge(a,b,multiplier,join=false){if(a===b)return;const d=dist(nodes[a],nodes[b]);edges[a].push([b,d*multiplier,d,join]);edges[b].push([a,d*multiplier,d,join]);}
  for(const [kind,lines] of Object.entries(detail.roads))for(const line of lines){let last=null;for(const p of line){let i=node(p);if(last!==null)edge(last,i,kind==="local"?1.2:1);last=i;}}
  for(let i=0;i<nodes.length;i++){const [x,y]=nodes[i],bx=Math.floor(x/gap),by=Math.floor(y/gap);for(let dx=-1;dx<=1;dx++)for(let dy=-1;dy<=1;dy++)for(const j of bins.get(key(bx+dx,by+dy))??[]){if(j>i&&dist(nodes[i],nodes[j])<=gap)edge(i,j,3,true);}}
  function snap(p){return nodes.map((n,i)=>[i,dist(n,p)]).filter(x=>x[1]<=8).sort((a,b)=>a[1]-b[1]||a[0]-b[0]).slice(0,8);}
  function push(h,v){let i=h.length;h.push(v);while(i){const p=(i-1)>>1;if(h[p][0]<=v[0])break;h[i]=h[p];i=p;}h[i]=v;}
  function pop(h){let top=h[0],last=h.pop();if(h.length){let i=0;while(i*2+1<h.length){let c=i*2+1;if(c+1<h.length&&h[c+1][0]<h[c][0])c++;if(h[c][0]>=last[0])break;h[i]=h[c];i=c;}h[i]=last;}return top;}
  function route(from,to){const a=[from.point.x,from.point.y],b=[to.point.x,to.point.y],direct=dist(a,b);const start=snap(a),end=snap(b),cost=new Float64Array(nodes.length).fill(Infinity),prev=new Int32Array(nodes.length).fill(-1),joins=new Uint8Array(nodes.length),heap=[];const ends=new Map(end);let best=Infinity,finish=-1;for(const [i,d] of start){cost[i]=d*3;push(heap,[cost[i],i]);}while(heap.length){const [c,i]=pop(heap);if(c!==cost[i])continue;if(c>=best)break;if(ends.has(i)&&c+3*ends.get(i)<best){best=c+3*ends.get(i);finish=i;}for(const [j,w,d,join] of edges[i]){if(c+w<cost[j]){cost[j]=c+w;prev[j]=i;joins[j]=join?1:0;push(heap,[cost[j],j]);}}}if(finish<0)return {from:from.name,to:to.name,kind:"schematic",points:[a,b],length:direct,joins:0,reason:"disconnected"};let ids=[],count=0,joinLength=0;for(let i=finish;i>=0;i=prev[i]){ids.push(i);if(joins[i]){count++;joinLength+=dist(nodes[i],nodes[prev[i]]);}}ids.reverse();let pts=[a,...ids.map(i=>nodes[i]),b].filter((p,i,l)=>!i||dist(p,l[i-1])>1e-8),length=pts.slice(1).reduce((s,p,i)=>s+dist(p,pts[i]),0),access=dist(a,nodes[ids[0]])+dist(b,nodes[finish]);if(length>2.25*direct||joinLength+access>Math.max(8,direct*.28))return {from:from.name,to:to.name,kind:"schematic",points:[a,b],length:direct,joins:0,reason:"bounded-detour-or-gap",candidateRatio:length/direct};return {from:from.name,to:to.name,kind:"road-derived",points:pts,length,joins:count,joinLength,access};}
  const main=map.destinations.slice(1).map((d,i)=>route(map.destinations[i],d));const branches=map.branches.map(b=>route(map.destinations.find(d=>d.nodeID===b.anchorNodeID),b));return {schemaVersion:1,source:"reviewed generalized OSM road layers; schematic sub-1.2-unit joins and town access; not directions",main,branches};
}
const root=new URL('../content/expedition/',import.meta.url);
const detailRaw=fs.readFileSync(new URL('mazowieckie-detail.json',root));
if(createHash('sha256').update(detailRaw).digest('hex')!=='678e8bbbe8d166c0b6868a7764253036e2ef172a0b13d0749d0ce36bec1e2c95')throw Error('Atlas identity mismatch');
const mapPath=new URL('mazowieckie-map.json',root);
const map=JSON.parse(fs.readFileSync(mapPath,'utf8'));
const corridors=buildCorridors(JSON.parse(detailRaw),map);
if(process.argv.includes('--check')){if(JSON.stringify(map.corridors)!==JSON.stringify(corridors))throw Error('Corridor drift'); console.log('Corridors reproduced:',corridors.main.length,corridors.branches.length);}
else{map.corridors=corridors;fs.writeFileSync(mapPath,JSON.stringify(map,null,2)+'\n');}
