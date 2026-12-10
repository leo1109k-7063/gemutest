import {getCash,money,ping,track} from '../acx-api.js?v=70merge';
import { testerStatus } from '../tester-api.js?v=63';
import {
  registerAccount,
  loginAccount,
  getSettings,
  getAnnouncement,
  getSession,
  saveSession,
  clearSession,
  requirePassword,
  requireNickname,
  saveBankToken, getCashStats, formatCoins
} from '../game-api.js?v=20261208bank1';

const $ = id => document.getElementById(id);

let busy = false;
let testerCheck = 0;
async function refreshTesterTab() {
  const check = ++testerCheck;
  const tab = $('testerTab');
  tab.classList.add('hidden');
  const profile = getSession();
  if (!profile || profile.authVersion !== 2) return;
  try {
    const role = await testerStatus();
    if (check === testerCheck && getSession()?.id === profile.id && role.allowed === true) tab.classList.remove('hidden');
  } catch { /* fail closed */ }
}
window.addEventListener('focus', refreshTesterTab);
window.addEventListener('pageshow', refreshTesterTab);
window.addEventListener('storage', e => { if (!e.key || e.key === 'arcade-profile' || e.key === 'gemu-bank-auth-v1') refreshTesterTab(); });

function message(text, error = false) {
  $('auth-status').textContent = text;
  $('auth-status').classList.toggle('error-text', error);
}

function showBusy(value) {
  busy = value;
  $('create-account').disabled = value;
  $('login-account').disabled = value;
}

async function render() {
  let profile = getSession();

  if (profile && profile.authVersion !== 2) {
    clearSession();
    profile = null;
  }

  $('login').classList.toggle('hidden', !!profile);
  $('home').classList.toggle('hidden', !profile);
  $('logout').classList.toggle('hidden', !profile);
  $('suggestionButton').classList.toggle('hidden', !profile);

  $('developerTab').classList.toggle(
    'hidden',
    !profile || profile.is_developer !== true
  );

  $('developerPanel').classList.add('hidden');
  refreshTesterTab();

  if (!profile) return;

  $('hello').textContent = profile.nickname;
  $('coins').textContent = '조회 중…';
  getCashStats(profile.nickname).then(stats => {
    if (getSession()?.id !== profile.id) return;
    $('coins').textContent = formatCoins(stats.coins)+'코인';
    getCash().then(x=>{if(getSession()?.id===profile.id)$('coins').textContent=money(x.cash_silver);}).catch(()=>{});
    ping('login');
  }).catch(() => { if (getSession()?.id === profile.id) $('coins').textContent = '조회 실패'; });
  $('game-xp').textContent = Number(profile.xp || 0);

  // 공지사항은 로그인 후 인사말 바로 위에 표시합니다.
  const banner = $('announcementBanner');

  try {
    const announcement = await getAnnouncement();
    const text = String(announcement.message || '').trim();

    $('announcementMessage').textContent = text;

    banner.classList.toggle(
      'visible',
      !!announcement.enabled && !!text
    );
  } catch {
    banner.classList.remove('visible');
  }

  try {
    const settings = await getSettings();

    $('omok-link').classList.toggle(
      'disabled-game',
      !settings.omok_enabled
    );

    $('rummikub-link').classList.toggle(
      'disabled-game',
      !settings.rummikub_enabled
    );

    $('teacherShortcut').classList.toggle(
      'hidden',
      !profile.is_teacher
    );
  } catch (error) {
    message(error.message, true);
  }
}

async function authenticate(kind) {
  if (busy) return;

  const nickname = $('nickname').value.trim();
  const password = $('password').value;

  if (!requireNickname(nickname)) {
    return message(
      '닉네임은 1~16글자로 입력해 주세요.',
      true
    );
  }

  // 일반 회원은 4~8자. 특수 가입은 '비밀번호/특수코드'만 허용.
  // 로그인은 항상 일반 비밀번호 형식만 허용합니다.
  const specialSignup = kind === 'register' &&
    password.length <= 19 &&
    /^[A-Za-z0-9]{4,8}\/[^\s/]{1,14}$/.test(password);

  if (!requirePassword(password) && !specialSignup) {
    return message(
      '비밀번호는 영어·숫자 4~8글자로 입력해 주세요. (관리자 특수 가입은 비밀번호/특수코드)',
      true
    );
  }

  showBusy(true);

  message(
    kind === 'register'
      ? '계정을 만들고 있어요…'
      : '로그인 중이에요…'
  );

  try {
    const result = kind === 'register'
      ? await registerAccount(nickname, password)
      : await loginAccount(nickname, password);

    if (!result.profile) {
      throw new Error(
        '서버에서 계정 정보를 반환하지 않았습니다.'
      );
    }

    saveSession({
      authVersion: 2,
      id: result.profile.id,
      nickname: result.profile.nickname,
      coins: result.profile.coins,
      xp: result.profile.xp,
      is_developer: result.profile.is_developer,
      is_teacher: result.profile.is_teacher
    });

    saveBankToken(result.profile.id, result.bank_token);
    $('nickname').value = '';
    $('password').value = '';

    message(
      result.message ||
      (
        kind === 'register'
          ? '계정이 만들어졌어요!'
          : '로그인했어요!'
      )
    );

    await render();
  } catch (error) {
    message(
      error.message || '처리 중 문제가 생겼어요.',
      true
    );
  } finally {
    showBusy(false);
  }
}

$('create-account').addEventListener(
  'click',
  () => authenticate('register')
);

$('login-account').addEventListener(
  'click',
  () => authenticate('login')
);

$('logout').addEventListener('click', () => {
  clearSession();
  render();
});

render();

$('developerTab').addEventListener('click', () => {
  const profile = getSession();

  if (
    !profile ||
    profile.authVersion !== 2 ||
    profile.is_developer !== true
  ) {
    alert('권한이 없습니다.');
    return;
  }

  location.href = 'developer/index.html';
});

$('closeDeveloperPanel').addEventListener('click', () => {
  $('developerPanel').classList.add('hidden');
});

$('suggestionButton').addEventListener('click', () => location.href = 'suggestions.html');

window.addEventListener('pageshow', event => { if (event.persisted) render(); });

track('login');
