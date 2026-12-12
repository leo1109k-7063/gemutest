import '../gemutest-storage.js';
import {
  getSession,
  clearSession
} from '../game-api.js';

import {
  DEV_REVEAL_SETTINGS,
  devRevealKeys,
  isDeveloperAccount
} from '../dev-reveal.js?v=65';

const denied = document.getElementById('denied');
const content = document.getElementById('content');
const logoutButton = document.getElementById('devLogout');
const devSettingsStatus = document.getElementById('devSettingsStatus');
const allOnButton = document.getElementById('devRevealAllOn');
const allOffButton = document.getElementById('devRevealAllOff');

// 개발자 디버그에서 상대 패·배치를 공개할 수 있는 게임 목록
const GAME_INFO = {
  rummikub: { label: '루미큐브', target: '컴퓨터 패' },
  onecard: { label: '원카드', target: 'AI 손패' },
  blackjack: { label: '블랙잭', target: '딜러 홀카드' },
  battleship: { label: '배틀쉽', target: '적 함선 위치' }
};

const toggleInputs = Array.from(
  document.querySelectorAll('[data-dev-reveal]')
);

function setStatus(text) {
  if (devSettingsStatus) devSettingsStatus.textContent = text;
}

function loadSetting(game, profile) {
  try {
    return devRevealKeys(game, profile).some(
      key => GTS.local.getItem(key) === 'true'
    );
  } catch (error) {
    console.error('디버그 공개 설정을 읽지 못했습니다:', error);

    return false;
  }
}

function saveSetting(game, profile, enabled) {
  const keys = devRevealKeys(game, profile);

  if (!keys.length) {
    throw new Error(
      '계정 정보를 확인할 수 없어 설정을 저장하지 못했습니다.'
    );
  }

  const value = enabled ? 'true' : 'false';

  keys.forEach(key => {
    GTS.local.setItem(key, value);
  });
}

function refreshToggles(profile) {
  toggleInputs.forEach(input => {
    input.checked = loadSetting(input.dataset.devReveal, profile);
  });
}

function initialize() {
  const profile = getSession();
  const allowed = isDeveloperAccount(profile);

  if (denied) {
    denied.hidden = allowed;
  }

  if (content) {
    content.hidden = !allowed;
  }

  if (logoutButton) {
    logoutButton.hidden = !allowed;
  }

  if (allowed) {
    refreshToggles(profile);
  }
}

// 게임별 토글 — 개발자 계정에서만 저장합니다.
toggleInputs.forEach(input => {
  input.addEventListener('change', () => {
    const profile = getSession();
    const game = input.dataset.devReveal;

    if (!isDeveloperAccount(profile)) {
      input.checked = false;
      setStatus('개발자 계정에서만 설정할 수 있습니다.');

      return;
    }

    const info = GAME_INFO[game] || { label: game, target: '상대 정보' };

    try {
      const enabled = input.checked;

      saveSetting(game, profile, enabled);

      setStatus(
        enabled
          ? `${info.label} ${info.target} 공개를 켰어요. 게임 페이지를 새로 열면 표시됩니다.`
          : `${info.label} ${info.target} 공개를 껐어요.`
      );
    } catch (error) {
      input.checked = !input.checked;
      console.error('디버그 공개 설정 저장 오류:', error);
      setStatus(error.message || '설정을 저장하지 못했습니다.');
    }
  });
});

// 전체 켜기 / 전체 끄기
function setAll(enabled) {
  const profile = getSession();

  if (!isDeveloperAccount(profile)) {
    setStatus('개발자 계정에서만 설정할 수 있습니다.');

    return;
  }

  try {
    toggleInputs.forEach(input => {
      input.checked = enabled;
      saveSetting(input.dataset.devReveal, profile, enabled);
    });

    setStatus(
      enabled
        ? '카드·보드 게임 4종의 상대 패·배치 공개를 모두 켰어요. 게임 페이지를 새로 열면 표시됩니다.'
        : '상대 패·배치 공개를 모두 껐어요.'
    );
  } catch (error) {
    console.error('디버그 공개 설정 전체 저장 오류:', error);
    setStatus(error.message || '설정을 저장하지 못했습니다.');
  }
}

allOnButton?.addEventListener('click', () => setAll(true));
allOffButton?.addEventListener('click', () => setAll(false));

if (logoutButton) {
  logoutButton.addEventListener('click', () => {
    clearSession();
    location.replace('../index.html');
  });
}

initialize();

// 개발자 영역: 체스 HElo 학습 탭 (개발자 세션 확인 후에만 로드)
const tabMain=document.getElementById('dev-tab-main');
const tabChess=document.getElementById('dev-tab-chess');
const panelMain=document.getElementById('dev-panel-main');
const panelChess=document.getElementById('dev-panel-chess');
const chessFrame=document.getElementById('dev-chess-frame');
function chooseDevTab(which){
  if (!isDeveloperAccount(getSession())) return;
  const chess=which==='chess';
  tabMain?.setAttribute('aria-selected',String(!chess));
  tabChess?.setAttribute('aria-selected',String(chess));
  tabMain?.classList.toggle('active',!chess);
  tabChess?.classList.toggle('active',chess);
  if(panelMain)panelMain.hidden=chess;
  if(panelChess)panelChess.hidden=!chess;
  if(chess&&chessFrame&&!chessFrame.src)chessFrame.src=chessFrame.dataset.src;
}
tabMain?.addEventListener('click',()=>chooseDevTab('main'));
tabChess?.addEventListener('click',()=>chooseDevTab('chess'));
