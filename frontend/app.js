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
  try{renderLogs(await api('logs'))}catch{message('Журнал недоступен.')}
 }catch(e){
  available=false;text('daemon','Нет связи');text('state','Статус неизвестен');
  message(e.name==='Error'?e.message:'Связь прервана. Проверьте окно SSH.');
 }finally{busy=false;lock()}
}
el('refresh').onclick=()=>refresh();
el('toggle').onclick=()=>refresh({action:running?'stop':'start'});
el('restart').onclick=()=>refresh({action:'restart'});
el('port').oninput=()=>{dirty=true;el('port').setCustomValidity(el('port').value==='3636'?'Порт занят панелью':'')};
el('config').onsubmit=e=>{e.preventDefault();refresh({action:'port',port:Number(el('port').value)})};
refresh();
