import './gemutest-storage.js';
/* =========================================================
   카드게임 공통 카드 스킨 (솔리테어 · 프리셀 · 원카드 · 블랙잭)
   ---------------------------------------------------------
   · 페이지를 열면 저장된 스킨을 바로 입힙니다(깜빡임 없이 첫 렌더부터).
   · 머리말에 [🎴 카드 스킨] 단추를 붙이고, 누르면 스킨 고르기 창이 열립니다.
   · 보유 스킨은 서버(get_card_skins)에서 확인합니다.
     SQL(50번) 미적용 · 로그아웃 상태에서는 기본 카드만 보여 주고 안내합니다.
   ========================================================= */
import {
  CARD_SKINS,
  applyCardSkin,
  storedCardSkinId,
  fetchCardSkins,
  previewHTML,
  fallbackOwned
} from './card-skins-data.js';

/* 페이지 공통 알림 (classic-rewards.js 를 불러오지 않아 캐시된 예전 파일과 섞이지 않습니다) */
function toast(message) {
  let el = document.getElementById('cg-toast');
  if (!el) {
    el = document.createElement('div');
    el.id = 'cg-toast';
    el.className = 'cg-toast';
    el.setAttribute('role', 'status');
    el.setAttribute('aria-live', 'polite');
    document.body.append(el);
  }
  el.dataset.kind = 'ok';
  el.textContent = message;
  clearTimeout(el._timer);
  el._timer = setTimeout(() => el.remove(), 3000);
}

const profile = (() => {
  try {
    const p = JSON.parse(GTS.local.getItem('arcade-profile') || 'null');
    return p?.authVersion === 2 && p?.id ? p : null;
  } catch {
    return null;
  }
})();
const profileId = profile?.id || null;

let owned = fallbackOwned();
let ready = false;
let busy = false;
let dialog = null;

/* 1) 저장된 스킨을 가장 먼저 입힙니다 */
applyCardSkin(storedCardSkinId(profileId), { persist: false });

/* 2) 서버에서 보유 목록을 확인합니다 */
async function refreshOwned() {
  if (!profileId) {
    owned = fallbackOwned();
    ready = false;
    return;
  }
  try {
    const data = await fetchCardSkins(profileId);
    owned = new Set(['classic', ...(data.skins || []).filter(s => s.owned).map(s => s.id)]);
    ready = true;
    // 서버에 없는(아직 사지 않은) 스킨을 들고 있었다면 기본으로 되돌립니다.
    if (!owned.has(currentSkin())) {
      applyCardSkin('classic', { persist: true, profileId });
    }
  } catch (error) {
    console.warn('카드 스킨 보유 목록 조회 실패:', error.message);
    owned = fallbackOwned();
    ready = false;
  }
  renderList();
}

export function currentSkin() {
  return document.documentElement.dataset.pokercard || 'classic';
}

function stateOf(skin) {
  if (skin.id === currentSkin()) return { text: '착용 중', state: 'worn' };
  if (owned.has(skin.id)) return { text: '보유 중', state: 'owned' };
  if (skin.isDefault) return { text: '기본 지급', state: 'owned' };
  return { text: `${skin.price}코인 · 상점에서 구매`, state: 'shop' };
}

function renderList() {
  if (!dialog) return;
  const list = dialog.querySelector('#pcs-list');
  if (!list) return;

  list.innerHTML = CARD_SKINS.map(skin => {
    const tag = stateOf(skin);
    return `<button type="button" class="pcs-skin" data-skin="${skin.id}"`
      + ` aria-pressed="${skin.id === currentSkin()}"`
      + ` data-locked="${owned.has(skin.id) ? 'false' : 'true'}">`
      + previewHTML(skin.id, 44)
      + `<span><b>${skin.name}</b><small>${skin.desc}</small>`
      + `<span class="pcs-tag" data-state="${tag.state}">${tag.text}</span></span>`
      + '</button>';
  }).join('');

  const note = dialog.querySelector('#pcs-note');
  if (note) {
    note.textContent = !profileId
      ? '로그인하면 구매한 카드 스킨을 쓸 수 있어요. 지금은 기본 카드로 보입니다.'
      : ready
        ? '보유한 스킨을 누르면 바로 바뀝니다. 이 기기에서 계속 기억합니다.'
        : '서버에서 보유 목록을 확인하지 못해 기본 카드만 고를 수 있어요.';
  }
}

function buildDialog() {
  dialog = document.createElement('div');
  dialog.className = 'pcs-dialog';
  dialog.hidden = true;
  dialog.setAttribute('role', 'dialog');
  dialog.setAttribute('aria-modal', 'true');
  dialog.setAttribute('aria-labelledby', 'pcs-title');
  dialog.innerHTML = `
    <div class="pcs-dialog-card">
      <h2 id="pcs-title">🎴 카드 스킨</h2>
      <p id="pcs-note">보유한 스킨을 불러오는 중…</p>
      <div class="pcs-grid" id="pcs-list"></div>
      <div class="pcs-dialog-actions">
        <a class="btn btn-line" href="shop.html">상점에서 카드 스킨 구매</a>
        <button type="button" class="btn btn-primary" id="pcs-close">닫기</button>
      </div>
    </div>`;

  dialog.addEventListener('click', event => {
    if (event.target === dialog) closeDialog();
  });
  dialog.querySelector('#pcs-close').addEventListener('click', closeDialog);
  dialog.querySelector('#pcs-list').addEventListener('click', async event => {
    const button = event.target.closest('[data-skin]');
    if (!button || busy) return;
    const skin = CARD_SKINS.find(s => s.id === button.dataset.skin);
    if (!skin) return;

    if (!owned.has(skin.id)) {
      window.alert(`${skin.name} 스킨은 아직 없어요. 상점에서 ${skin.price}코인으로 살 수 있어요.`);
      return;
    }

    busy = true;
    try {
      applyCardSkin(skin.id, { persist: true, profileId });
      renderList();
      toast(`${skin.name} 스킨으로 바꿨어요.`);
    } finally {
      busy = false;
    }
  });

  document.body.append(dialog);
  document.addEventListener('keydown', event => {
    if (event.key === 'Escape' && dialog && !dialog.hidden) closeDialog();
  });
}

function closeDialog() {
  if (dialog) dialog.hidden = true;
}

function openDialog() {
  if (!dialog) buildDialog();
  dialog.hidden = false;
  renderList();
  refreshOwned();
  dialog.querySelector('#pcs-close').focus();
}

/* 3) 머리말에 단추 붙이기 */
function mountButton() {
  const head = document.querySelector('.cg-head-actions') || document.querySelector('.cg-head');
  if (!head) return;
  if (head.querySelector('.pcs-button')) return;

  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'btn btn-line pcs-button';
  button.textContent = '🎴 카드 스킨';
  button.addEventListener('click', openDialog);
  head.append(button);
}

mountButton();
refreshOwned();

window.CardSkins = {
  list: () => CARD_SKINS,
  owned: () => new Set(owned),
  apply: id => applyCardSkin(id, { persist: true, profileId }),
  get current() { return currentSkin(); },
  open: openDialog,
  refresh: refreshOwned
};
