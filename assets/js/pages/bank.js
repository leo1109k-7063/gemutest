import {coinToSilver,silverToCoin,money,coinMoney,silverMove,track} from '../acx-api.js?v=70merge';
import { getSession, saveSession, getBankToken, saveBankToken, loginAccount, getBankState, bankMove, formatCoins } from '../game-api.js?v=20261208bank1';
import { directory, loanMove, ratePercent } from '../bank-v2-api.js?v=2';
const $ = id => document.getElementById(id);
const dialog = $('transaction');
let state = null, mode = 'deposit', recipient = null, busy = false, searching = false, searchEpoch = 0, pending = null, refreshing = false;
const types = {stock_reserve:['주식 주문','','↗'],stock_refund:['주문 잔액 반환','','↙'],stock_sale:['주식 매도','','↙'],stock_dividend:['배당금','','%'],stock_liquidation:['상장폐지 정산','','↙'], deposit:['입금','현금을 통장에 넣어요.','↓'], withdraw:['출금','통장 잔고를 현금으로 꺼내요.','↑'], send:['송금','내 통장에서 다른 사람의 통장으로 보내요.','↗'], receive:['받은 송금','','↙'], interest:['예금 이자','','%'], loan:['대출','빌린 코인은 보유 현금으로 지급돼요. 매일 대출 이자가 발생해요.','↗'], repay:['상환','보유 현금으로 대출 원리금을 갚아요.','↓'], loan_interest:['대출 이자','','%'] };
const errors = {BANK_AUTH_REQUIRED:'은행 인증이 만료되었어요. 다시 인증해 주세요.',BANK_NO_CASH:'보유 현금이 부족해요.',BANK_NO_BALANCE:'통장 잔고가 부족해요.',BANK_BAD_AMOUNT:'0.001코인 이상, 소수점 셋째 자리까지 입력해 주세요.',BANK_BAD_RECIPIENT:'받는 사람을 다시 검색하고 선택해 주세요.',BANK_BAD_QUERY:'닉네임을 1~16자로 입력해 주세요.',BANK_CASH_LIMIT:'현금 보유 한도를 넘을 수 없어요.',BANK_LOAN_LIMIT:'대출 가능 한도를 초과했어요.',BANK_REPAY_LIMIT:'갚아야 할 금액을 초과했어요.',BANK_REQUEST_MISMATCH:'이미 처리된 거래와 내용이 달라요.'};
function message(el, text='', error=false){el.textContent=text;el.hidden=!text;el.classList.toggle('error',error);}
function showError(el,e){message(el,errors[e.message] || e.message || '처리하지 못했어요.',true);}
function authError(e){if(e.message==='BANK_AUTH_REQUIRED'){saveBankToken(null,null); if(dialog.open) dialog.close(); $('dashboard').hidden=true; $('unlock').hidden=false; return true;}return false;}
function display(s){
  if(!s.silver_version) throw new Error('실버 SQL(70번)을 먼저 적용해 주세요.');
  state=s; $('loading').hidden=true; $('unlock').hidden=true; $('guest').hidden=true; $('dashboard').hidden=false;
  $('balance').textContent=coinMoney(s.balance); $('cash').textContent=coinMoney(s.cash); $('account-owner').textContent=`${s.nickname}님의 통장 · 1개`;
  const decimal=units=>`${units/1000000n}.${String(units%1000000n).padStart(6,'0').replace(/0+$/,'')||'0'}`;
  $('deposit-rate').textContent='하루 '+ratePercent(s.rates.deposit_ppm);
  $('interest-estimate').textContent=`현재 잔고 기준 하루 이자 ${decimal(coinToSilver(s.balance)*BigInt(s.rates.deposit_ppm))} 실버 · 미지급 ${decimal(BigInt(s.deposit_fraction_ppm))} 실버`;
  $('next-rate').hidden=!s.rates.next;
  if(s.rates.next)$('next-rate').textContent=`${s.rates.next.effective_on}부터 예금 ${ratePercent(s.rates.next.deposit_ppm)} · 대출 ${ratePercent(s.rates.next.loan_ppm)}`;
  $('loan-payoff').textContent=coinMoney(s.loan_payoff);$('loan-rate').textContent=ratePercent(s.rates.loan_ppm);$('loan-available').textContent=coinMoney(s.loan_available);
  $('loan-details').textContent=`누적 채무 ${coinMoney(s.loan_debt)} · 미지급 이자 ${decimal(BigInt(s.loan_fraction_ppm))} 실버`;
  document.querySelector('[data-action="loan"]').disabled=coinToSilver(s.loan_available)===0n;
  document.querySelector('[data-action="repay"]').disabled=coinToSilver(s.loan_payoff)===0n;
  const p=getSession(); if(p){p.coins=Number(coinToSilver(s.cash)/1000n);saveSession(p);}
  const list=$('history-list');list.replaceChildren();
  if(!s.history?.length){const el=document.createElement('p');el.className='empty';el.textContent='아직 거래 내역이 없어요.';list.append(el);}
  for(const h of s.history||[]){const row=document.createElement('div');row.className='history-row';const icon=document.createElement('span');icon.className='history-icon';icon.setAttribute('aria-hidden','true');icon.textContent=types[h.kind]?.[2]||'·';
    const detail=document.createElement('div');detail.className='history-detail';const title=document.createElement('strong');title.textContent=types[h.kind]?.[0]||h.kind;if(h.counterparty) title.textContent+=' · '+h.counterparty;
    const date=document.createElement('small');date.textContent=new Date(h.created_at).toLocaleString('ko-KR',{timeZone:'Asia/Seoul',month:'numeric',day:'numeric',hour:'2-digit',minute:'2-digit'})+(h.interest_days?` · ${h.interest_days}일 정산`:'');detail.append(title,date);
    const value=document.createElement('div');value.className='history-value';const amt=document.createElement('strong');const n=coinToSilver(h.amount);amt.textContent=(n>0n?'+':'−')+money(n>0n?n:-n);amt.className=h.debt_after!=null?(n>0n?'debt-increase':'debt-decrease'):(n>0n?'positive':'');const remaining=document.createElement('small');remaining.textContent=h.debt_after!=null?'채무 '+coinMoney(h.debt_after):'잔고 '+coinMoney(h.balance_after);value.append(amt,remaining);row.append(icon,detail,value);list.append(row);}
}
async function refresh(){if(refreshing||busy)return;refreshing=true;$('refresh').disabled=true;try{display(await getBankState());message($('global-status'));}catch(e){$('loading').hidden=true;if(!authError(e)){$('unlock').hidden=false;}showError($('global-status'),e);}finally{refreshing=false;$('refresh').disabled=false;}}
$('refresh').addEventListener('click',refresh);
$('unlock-form').addEventListener('submit',async e=>{e.preventDefault();const p=getSession();if(!p)return;const btn=e.currentTarget.querySelector('button');btn.disabled=true;try{const r=await loginAccount(p.nickname,$('password').value);if(r.profile?.id!==p.id)throw new Error('계정이 변경되었어요. 홈에서 다시 로그인해 주세요.');saveSession({...p,...r.profile,authVersion:2});saveBankToken(p.id,r.bank_token);$('password').value='';await refresh();}catch(err){showError($('global-status'),err);}finally{btn.disabled=false;}});
const min=(a,b)=>a<b?a:b;
const available=()=>mode==='deposit'?coinToSilver(state.cash):mode==='loan'?coinToSilver(state.loan_available):mode==='repay'?min(coinToSilver(state.cash),coinToSilver(state.loan_payoff)):coinToSilver(state.balance);
let cursor=null, hasMore=false, currentQuery='';
const results=$('search-results');
function selectRecipient(r,b){recipient=r;$('selected-recipient').hidden=false;$('selected-recipient').textContent='받는 사람: '+r.nickname;for(const item of results.children)item.setAttribute('aria-pressed',String(item===b));$('amount').focus();}
async function loadDirectory(reset=false){
  if(busy||mode!=='send'||!dialog.open)return;
  if(!reset&&(searching||!hasMore))return;
  if(reset){searchEpoch++;cursor=null;hasMore=true;recipient=null;results.replaceChildren();results.scrollTop=0;$('selected-recipient').hidden=true;currentQuery=$('recipient-query').value.trim();$('directory-label').textContent=currentQuery?'검색 결과':'전체 계정';}
  const epoch=searchEpoch;searching=true;$('search').disabled=true;$('load-more').disabled=true;$('directory-status').textContent='불러오는 중…';
  try{const data=await directory(currentQuery,cursor);if(epoch!==searchEpoch||!dialog.open)return;
    for(const r of data.results){const b=document.createElement('button');b.type='button';b.className='recipient';b.textContent=r.nickname;b.setAttribute('aria-pressed','false');b.addEventListener('click',()=>selectRecipient(r,b));results.append(b);}
    if(data.results.length)cursor=data.results.at(-1);hasMore=data.has_more;
    $('directory-status').textContent=results.childElementCount?`${results.childElementCount}명 표시${hasMore?' · 아래로 스크롤하면 더 볼 수 있어요.':''}`:'송금 가능한 계정이 없어요.';
    $('load-more').hidden=!hasMore;
  }catch(e){if(epoch===searchEpoch&&!authError(e)){$('directory-status').textContent=errors[e.message]||e.message||'목록을 불러오지 못했어요.';$('load-more').hidden=false;hasMore=true;}}
  finally{if(epoch===searchEpoch){searching=false;$('search').disabled=false;$('load-more').disabled=false;}}
}
function open(kind){if(!state||busy||refreshing)return;mode=kind;recipient=null;searchEpoch++;searching=false;pending=null;cursor=null;hasMore=false;$('search').disabled=false;$('transaction-title').textContent=types[kind][0];$('transaction-desc').textContent=types[kind][1];$('recipient-section').hidden=kind!=='send';$('recipient-query').value='';results.replaceChildren();$('selected-recipient').hidden=true;$('load-more').hidden=true;$('directory-status').textContent='';$('amount').value='';$('max-amount').textContent=kind==='loan'?'최대':'전액';$('available').textContent=`${kind==='loan'?'대출 가능':kind==='repay'?'상환 가능':'사용 가능'} ${money(available())}`;$('submit-move').textContent=kind==='loan'?'대출받기':types[kind][0]+'하기';message($('move-status'));dialog.showModal();if(kind==='send'){loadDirectory(true);$('recipient-query').focus();}else $('amount').focus();}
document.querySelectorAll('[data-action]').forEach(b=>b.addEventListener('click',()=>open(b.dataset.action)));
function mayClose(){return !busy&&(!pending||confirm('거래 결과가 확인되지 않았어요. 거래 내역을 새로고침하여 처리 여부를 확인해 주세요. 창을 닫을까요?'));}
$('close-dialog').addEventListener('click',()=>{if(mayClose()){dialog.close();searchEpoch++;refresh();}});dialog.addEventListener('cancel',e=>{if(!mayClose())e.preventDefault();else{searchEpoch++;refresh();}});
$('max-amount').addEventListener('click',()=>{$('amount').value=silverToCoin(min(available(),2147483647999n));});
$('recipient-query').addEventListener('input',()=>{loadDirectory(true);});
$('recipient-query').addEventListener('keydown',e=>{if(e.key==='Enter'){e.preventDefault();loadDirectory(true);}});
$('search').addEventListener('click',()=>loadDirectory(true));
$('show-all').addEventListener('click',()=>{$('recipient-query').value='';loadDirectory(true);});
$('load-more').addEventListener('click',()=>loadDirectory(false));
results.addEventListener('scroll',()=>{if(results.scrollHeight-results.scrollTop-results.clientHeight<50)loadDirectory(false);});
$('move-form').addEventListener('submit',async e=>{e.preventDefault();if(busy||searching)return;const raw=$('amount').value.trim();let amount;try{amount=coinToSilver(raw);if(amount<1n||amount>2147483647999n)throw Error();}catch{return message($('move-status'),errors.BANK_BAD_AMOUNT,true);}if(mode==='send'&&!recipient)return message($('move-status'),'받는 사람을 먼저 선택해 주세요.',true);
  // 응답 유실 후 같은 요청을 재시도할 경우 같은 UUID를 재사용한다.
  const key=JSON.stringify([mode,String(amount),recipient?.id,recipient?.nickname]);
  if(pending&&pending.key!==key)return message($('move-status'),'이전 거래 결과를 먼저 확인해 주세요. 같은 내용으로 재시도하거나 창을 닫고 거래 내역을 확인해 주세요.',true);
  if(!pending){if(BigInt(amount)>available())return message($('move-status'),mode==='deposit'||mode==='repay'?errors.BANK_NO_CASH:mode==='loan'?errors.BANK_LOAN_LIMIT:errors.BANK_NO_BALANCE,true);if(!confirm(`${mode==='send'?recipient.nickname+'님에게 ':''}${money(amount)}을 ${types[mode][0]}할까요?`))return;pending={key,id:crypto.randomUUID()};}
  busy=true;const controls=[...$('move-form').querySelectorAll('button,input')];controls.forEach(c=>c.disabled=true);message($('move-status'),'처리 중…');
  try{const result=await silverMove(mode,amount,pending.id,recipient);display(result);pending=null;dialog.close();message($('global-status'),`${types[mode][0]}을 완료했어요.`);}catch(err){if(errors[err.message])pending=null;if(!authError(err))showError($('move-status'),err);}finally{busy=false;controls.forEach(c=>c.disabled=false);}});
window.addEventListener('pageshow',e=>{if(e.persisted&&getBankToken())refresh();});
const profile=getSession();if(!profile?.id||profile.authVersion!==2){$('loading').hidden=true;$('guest').hidden=false;}else if(!getBankToken()){$('loading').hidden=true;$('unlock').hidden=false;}else refresh();

track('bank');
