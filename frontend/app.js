'use strict';
const el=id=>document.getElementById(id);
const text=(id,v)=>{el(id).textContent=v};
const system=matchMedia('(prefers-color-scheme: dark)');
function theme(){
 const choice=el('theme').value;
 document.documentElement.dataset.theme=choice==='auto'?(system.matches?'dark':'light'):choice;
 localStorage.theme=choice;
}
el('theme').value=localStorage.theme||'auto';
el('theme').onchange=system.onchange=theme;
theme();
for(let i=0;i<32;i++){
 const path=document.createElementNS('http://www.w3.org/2000/svg','path');
 path.setAttribute('d','M 260 290 C 420 '+(160-i*5)+' 480 '+(300-i*9)+' 740 '+(30+i*5));
 el('waves').append(path);
}
const nav=[...document.querySelectorAll('nav button')];
function page(id){
 if(id==='network')loadNetwork();
 for(const b of nav){
  const active=b.dataset.page===id;
  b.classList.toggle('selected',active);
  el(b.dataset.page).hidden=!active;
  if(active)text('title',b.textContent);
 }
}
nav.forEach(b=>b.onclick=()=>page(b.dataset.page));
el('all').onclick=()=>page('logs');
let key=location.hash.slice(1)||sessionStorage.getItem('access')||'';
history.replaceState(null,'','/');
let busy=false,running=false,available=false,dirty=false;
function message(s){text('alert',s);el('alert').hidden=!s}
function lock(){
 for(const id of ['toggle','save','restart'])el(id).disabled=busy||!available;
 el('refresh').disabled=busy;
}
function login(){
 clearInterval(countdown);
 clearTimeout(netTimer);networkGeneration++;
 el('importer').reset();el('subscribe').reset();
 key='';sessionStorage.removeItem('access');el('key').value='';
 el('login').hidden=false;el('dash').hidden=true;nav.forEach(b=>b.disabled=true);
 message('');page('home');dirty=false;
}
el('exit').onclick=login;
el('login').onsubmit=e=>{e.preventDefault();key=el('key').value.trim();refresh()};
async function api(path,body){
 const headers={Authorization:'Bearer '+key};
 const options={headers,signal:AbortSignal.timeout(21000)};
 if(body){options.method='POST';headers['Content-Type']='application/json';options.body=JSON.stringify(body)}
 const r=await fetch('/api/'+path,options);
 if(r.status===401){login();throw Error('Ключ не принят. Откройте свежую ссылку из терминала.')}
 if(r.status===422)throw Error((await r.json()).error);
 if(r.status===429)throw Error('Идёт другая операция. Повторите через несколько секунд.');
 if(!r.ok)throw Error(r.status===409?'Команда не выполнена. Проверьте порт и журнал.':r.status===400?'Проверьте значение порта.':'Нет связи с демоном.');
 if(r.status!==204)return r.json();
}
function renderLogs(raw){
 const names={'SOCKS5 ready':'SOCKS5 готов','stopped':'Ядро остановлено','daemon started':'Демон запущен','unexpected exit':'Неожиданная остановка','restart failed':'Ошибка запуска','rollback':'Возврат настроек'};
 const rows=raw.trim().split('\n').reverse();
 for(const id of ['events','recent']){
  const box=el(id);box.replaceChildren();
  for(const entry of rows.slice(0,id==='recent'?3:500)){
   const row=document.createElement('div'), label=document.createElement('b');
   const [stamp,...parts]=entry.split(' '),event=parts.join(' ');
   label.textContent=names[event]||event;row.className='row';
   row.append(new Date(Number(stamp)*1000).toLocaleString('ru-RU'),label);box.append(row);
  }
 }
}
async function refresh(body){
 if(!key)return login();
 if(busy)return;
 busy=true;lock();
 try{
  let err='';
  if(body){try{await api('core',body);dirty=false}catch(e){if(!key)throw e;err=e.message}}
  const v=await api('status');
  loadNetwork();
  if(!key)return;
  sessionStorage.setItem('access',key);el('key').value='';el('login').hidden=true;el('dash').hidden=false;nav.forEach(b=>b.disabled=false);
  available=true;running=v.Running;
  text('state',running?'Shoes запущен':'Shoes остановлен');
  text('toggle',running?'Остановить':'Запустить');
  text('endpoint','127.0.0.1:'+v.Port+' · Только на роутере');
  text('daemon','Работает');text('arch',v.Arch);text('pid',v.PID||'—');
  if(!dirty)el('port').value=v.Port;
  const u=v.Uptime;text('uptime',u?Math.floor(u/86400)+' д '+Math.floor(u/3600%24)+' ч '+Math.floor(u/60%60)+' мин':'—');
  const used=v.Total-v.Available;
  text('ram',v.Total&&v.Available?Math.round(used/1024)+' из '+Math.round(v.Total/1024)+' МБ':'—');
  el('mem').hidden=!v.Total||!v.Available;el('mem').value=100*used/v.Total;
  message(err||(body?'Команда выполнена.':''));
  try{renderLogs((await api('logs')).replaceAll('profile applied','Выход изменён'))}catch{message('Журнал недоступен.')}
  if(key)try{draw(await api('catalog',{action:'list'}))}catch(e){message(e.message)}
 }catch(e){
  available=false;text('daemon','Нет связи');text('state','Статус неизвестен');
  message(e.name==='Error'?e.message:'Связь прервана. Проверьте окно SSH.');
 }finally{busy=false;lock()}
}
el('refresh').onclick=()=>refresh();
let netTimer,networkGeneration=0,countdown;
function bytes(n){
 const k=n>=1048576?2:n>=1024?1:0;
 return (n/(1024**k)).toLocaleString('ru-RU',{maximumFractionDigits:1})+' '+['Б','КиБ','МиБ'][k]
}
function showTrial(t){
 clearInterval(countdown);
 el('trialStats').hidden=!t.Ready;
 for(const field of ['device','scope','transport','destination'])el(field).disabled=!!t.Busy;
 if(!t.Ready){text('routeInfo',t.Note||'Сначала выберите выход в разделе «Прокси».');return}
 text('routeInfo',t.Client+' → '+(t.Port?t.Target+':'+t.Port:'Публичные IPv4'));
 text('sent',bytes(t.TXBytes)+' · '+t.TX+' пак.');
 text('received',bytes(t.RXBytes)+' · '+t.RX+' пак.');
 const until=performance.now()+t.Seconds*1000;
 const tick=()=>{
  const left=Math.max(0,Math.ceil((until-performance.now())/1000));
  el('lifetime').value=left;text('remaining',left?left+' с':'Проверяем остановку…');
 };
 tick();countdown=setInterval(tick,1000);
}
el('scope').onchange=()=>{
 const all=el('scope').value==='device';
 el('destination').hidden=all;el('destination').required=!all;
 text('routeHint',all?'Для выбранного устройства будут перехватываться новые соединения с публичными IPv4 на разных портах. Локальные сети, DHCP и адреса прокси исключены.':'Маршрут действует только для порта 443 указанного IPv4.')
};
async function loadNetwork(){
 const generation=++networkGeneration;
 clearTimeout(netTimer);
 const box=el('neighbors');box.replaceChildren();
 for(const field of ['tun','forward','redir','tproxy'])text(field,'—');
 text('advice','Проверяем сетевые правила…');
 try{
  const v=await api('network');
  if(generation!==networkGeneration||!key)return;
  const t=v.Trial||{},label=t.Ready?(t.Protocol==='both'?'TCP + UDP':t.Protocol.toUpperCase()):t.Busy?'Проверить':'Выключена';
  text('routeHome',label);text('routeState',label);
  showTrial(t);
  const dev=el('device'),prev=dev.value;
  dev.replaceChildren(new Option('Выберите устройство',''));
  for(const n of v.LAN)dev.add(new Option(n.IP+' · '+n.MAC,n.IP+'|'+n.MAC));
  dev.value=prev;
  el('routeStart').disabled=!!t.Busy||v.NAT!=='absent'||v.UDP!=='absent'||v.TUN!=='present'||v.Forward!=='1';
  el('routeStop').disabled=!t.Busy;
  if(t.Busy)netTimer=setTimeout(loadNetwork,4000);
  const state=s=>s==='detected'?'Есть правило':s==='absent'?'Не обнаружено':'Нет данных';
  text('tun',v.TUN==='present'?'Доступно':'Нет данных');
  text('forward',v.Forward==='1'?'Включена':v.Forward==='0'?'Выключена':'Нет данных');
  text('redir',state(v.NAT));text('tproxy',state(v.UDP));
  text('advice',v.NAT==='detected'||v.UDP==='detected'?'AWGM может перехватывать трафик раньше Shoes. Выбор выхода в разделе «Прокси» действует только на локальный SOCKS5.':'Правила AWGM проверяются по именам цепочек. Остальные службы могут использовать другие правила.');
  for(const n of v.LAN){
   const row=make('div',n.IP,'row');row.append(make('b',n.MAC));box.append(row)
  }
  if(!v.LAN.length)text('neighbors','Нет доступных записей.')
 }catch{text('advice','Не удалось получить сведения о сети.');text('routeHome','Нет данных');text('routeState','Нет данных')}
}
async function trialAction(action){
 const [client,mac]=el('device').value.split('|');
 const target=action==='start'?el('destination').value.trim():'';
 const protocol=el('transport').value;
 const where=action==='device'?'публичным IPv4 на всех портах с исключениями':target+':443';
 if(action!=='stop'&&!confirm('Направить '+el('transport').selectedOptions[0].textContent+' от '+client+' к '+where+' через выбранный прокси на 2 минуты?'))return;
 el('routeStart').disabled=el('routeStop').disabled=true;
 try{await api('route',{action,client,mac,target,protocol});message('')}
 catch(e){message(e.message)}
 finally{if(key)await loadNetwork()}
}
el('routeForm').onsubmit=e=>{e.preventDefault();trialAction(el('scope').value)};
el('routeStop').onclick=()=>trialAction('stop');
el('toggle').onclick=()=>refresh({action:running?'stop':'start'});
el('restart').onclick=()=>refresh({action:'restart'});
el('port').oninput=()=>{dirty=true;el('port').setCustomValidity(el('port').value==='3636'?'Порт занят панелью':'')};
el('config').onsubmit=e=>{e.preventDefault();refresh({action:'port',port:Number(el('port').value)})};
let catalog={servers:[],feeds:[],active:''},editing='',times=new Map();
function make(tag,value,cls){
 const n=document.createElement(tag);if(cls)n.className=cls;if(value)n.textContent=value;return n;
}
function btn(caption,fn){
 const b=make('button',caption);b.type='button';b.onclick=fn;return b
}
async function change(action,id='',data={}){
 if(busy)return;
 busy=true;lock();message('Выполняется операция…');
 let reload=false;
 try{
  const result=await api('catalog',{action,id,...data});
  if(action==='probe'){times.set(id,result.ms);list();message('TCP · '+result.ms+' мс')}
  else{
   draw(result);message('Изменения сохранены.');
   if(action==='import'||action==='edit'){closeForm();el('group').value='';el('search').value='';list()}
   if(action==='subscribe')el('subscribe').reset();
   reload=action==='select';
  }
 }catch(e){
  if(action==='probe'){times.delete(id);list()}
  if(action==='sync'&&key)try{draw(await api('catalog',{action:'list'}))}catch{}
  message(e.message);
 }finally{busy=false;lock()}
 if(reload)await refresh()
}
function closeForm(){
 editing='';el('importer').reset();el('importer').hidden=true
}
function edit(s){
 closeForm();editing=s?.id||'';el('label').value=s?.name||'';
 el('links').required=!s;el('links').hidden=!!s?.source;
 el('links').placeholder=s?'Новая ссылка. Оставьте пустым, чтобы сохранить прежнюю.':'Ссылка на сервер или список Base64';
 el('importer').hidden=false;el('label').focus()
}
el('add').onclick=()=>edit();
el('cancel').onclick=closeForm;
el('direct').onclick=()=>change('select');
el('importer').onsubmit=e=>{
 e.preventDefault();change(editing?'edit':'import',editing,{name:el('label').value,value:el('links').value})
};
el('subscribe').onsubmit=e=>{
 e.preventDefault();const value=el('feedurl').value.trim();
 if(/^http:/i.test(value)&&!confirm('HTTP передаёт адрес и содержимое подписки без шифрования. Продолжить?'))return;
 change('subscribe','',{name:el('feedname').value,value,hours:Number(el('interval').value)})
};
function draw(data){
 catalog=data;
 const chosen=data.servers.find(s=>s.id===data.active);
 const label=chosen?chosen.name+' · '+chosen.kind:data.active?'Неизвестный профиль':'Direct · Без прокси';
 text('current','Выход · '+label);text('choice',label);el('direct').disabled=!data.active;
 const group=el('group'),last=group.value;
 group.replaceChildren(new Option('Все группы',''),new Option('Личные','local'));
 const box=el('subscriptions');box.replaceChildren();
 if(!data.feeds.length)box.append(make('p','Нет подписок. Личные серверы доступны в разделе «Прокси».'));
 for(const f of data.feeds){
  group.add(new Option(f.name,f.id));
  const card=make('div','','card item'),bar=make('div','','bar');
  const sel=el('interval').cloneNode(true);sel.removeAttribute('id');sel.setAttribute('aria-label','Интервал обновления');sel.value=String(f.hours);
  sel.onchange=()=>{const h=Number(sel.value);sel.value=String(f.hours);change('interval',f.id,{hours:h})};
  card.append(make('strong',f.name),make('small','Серверов: '+f.count+' · '+(f.last?new Date(f.last*1000).toLocaleString('ru-RU'):'Нет данных')));
  if(f.error)card.append(make('p',f.error));
  bar.append(sel,btn('Обновить',()=>change('sync',f.id)),btn('Серверы',()=>{group.value=f.id;el('search').value='';list();page('proxy')}),btn('Удалить',()=>{if(confirm('Удалить подписку и её серверы?'))change('unsubscribe',f.id)}));
  card.append(bar);box.append(card)
 }
 group.value=last;if(group.selectedIndex<0)group.value='';
 list()
}
function list(){
 const query=el('search').value.toLowerCase(),group=el('group').value;
 const servers=catalog.servers.filter(s=>(!group||(s.source||'local')===group)&&[s.name,s.address,s.kind].join(' ').toLowerCase().includes(query));
 servers.sort((a,b)=>(el('sort').value==='ms'?((times.get(a.id)??Infinity)-(times.get(b.id)??Infinity)):0)||a.name.localeCompare(b.name,'ru'));
 const box=el('servers');box.replaceChildren();
 if(!servers.length)box.append(make('p',catalog.servers.length?'Серверы не найдены.':'Импортируйте ссылку или добавьте подписку.'));
 for(const s of servers){
  const active=s.id===catalog.active;
  const item=make('div','',active?'item active':'item'),bar=make('div','','bar');
  item.append(make('strong',(active?'✓ Выбран · ':'')+s.name),make('small',s.kind+' · '+s.address+(times.has(s.id)?' · TCP '+times.get(s.id)+' мс':'')));
  if(!active)bar.append(btn('Выбрать',()=>change('select',s.id)));
  bar.append(btn('Проверить TCP',()=>change('probe',s.id)),btn('Изменить',()=>edit(s)),btn('Копия',()=>change('copy',s.id)));
  if(!s.source&&!active)bar.append(btn('Удалить',()=>{if(confirm('Удалить сервер?'))change('delete',s.id)}));
  item.append(bar);box.append(item)
 }
}
el('search').oninput=el('sort').onchange=el('group').onchange=list;
refresh();
