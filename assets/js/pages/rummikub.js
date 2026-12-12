import '../gemutest-storage.js';
import {
  readSet,
  isJoker,
  num,
  color,
  FIRST_MELD,
  checkPlay
} from '../rummikub.js';

import {
  awardGameWin,
  getSession
} from '../game-api.js';

const $ = id => document.getElementById(id);

let pool = [];
let rack = [];
let cpu = [];
let table = [];

let selected = new Set();

let melded = false;
let cpuMelded = false;
let turn = 'human';
let done = false;

let editing = false;
let workTable = [];
let targetMeld = -1;

// 보상 중복 요청 방지용 게임 판 ID
let matchId = '';
let rewardSent = false;

// 개발자 계정별 컴퓨터 손패 공개 설정 키
const CPU_HAND_SETTING_PREFIX = 'rummikub-show-cpu-hand:';

/**
 * 현재 계정에서 컴퓨터 손패를 공개할 수 있는지 확인합니다.
 *
 * 개발자 권한이 없거나 설정이 꺼져 있으면 공개하지 않습니다.
 */
function canRevealCpuHand() {
  const profile = getSession();

  if (
    !profile ||
    profile.authVersion !== 2 ||
    profile.is_developer !== true
  ) {
    return false;
  }

  const accountId = profile.id ?? profile.nickname ?? '';

  return GTS.local.getItem(
    CPU_HAND_SETTING_PREFIX + String(accountId)
  ) === 'true';
}

const shuffle = a => {
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));

    [a[i], a[j]] = [a[j], a[i]];
  }

  return a;
};

function makeDeck() {
  return Array.from({ length: 106 }, (_, i) => i);
}

function label(t) {
  return isJoker(t) ? '★' : String(num(t));
}

/**
 * 사람 플레이어의 승리 보상 요청
 */
async function giveWinReward() {
  if (rewardSent) return;

  // 한 판에서 여러 번 호출되지 않도록 먼저 표시합니다.
  rewardSent = true;

  try {
    const result = await awardGameWin('rummikub', matchId);

    if (result.ok) {
      $('status').textContent =
        `내가 먼저 끝냈어요! 코인 +${result.coins_awarded}, XP +${result.xp_awarded}`;
    } else if (result.duplicate) {
      $('status').textContent =
        '이 게임의 보상은 이미 지급되었어요.';
    } else {
      $('status').textContent =
        result.message || '보상 지급에 실패했어요.';
    }
  } catch (error) {
    console.error('루미큐브 승리 보상 오류:', error);

    $('status').textContent =
      '승리했지만 보상 저장에 실패했어요. 로그인 상태와 서버 설정을 확인해 주세요.';
  }
}

/**
 * 타일 선택
 */
function toggle(t) {
  if (turn !== 'human' || done) return;

  if (selected.has(t)) {
    selected.delete(t);
  } else {
    selected.add(t);
  }

  render();
}

/**
 * 타일 버튼 생성
 */
function tile(t, chosen = false, clickable = true) {
  const b = document.createElement('button');

  b.type = 'button';

  b.className =
    'tile ' +
    (isJoker(t) ? '' : `c${color(t)}`) +
    (chosen ? ' selected' : '');

  b.textContent = label(t);

  b.title = isJoker(t)
    ? '조커'
    : ['검정', '빨강', '파랑', '주황'][color(t)] +
      ' ' +
      num(t);

  b.disabled = !clickable;
  b.draggable = editing && clickable;
  b.dataset.tile = String(t);

  b.onclick = e => {
    e.stopPropagation();

    toggle(t);
  };

  return b;
}

/**
 * 내 손패와 컴퓨터 손패의 개수를 갱신합니다.
 */
function renderRack() {
  const el = $('rack');

  el.innerHTML = '';

  rack.forEach(t => {
    el.append(tile(t, selected.has(t), true));
  });

  if (editing) {
    const back = document.createElement('button');

    back.type = 'button';
    back.className = 'meld-add';
    back.textContent = '손패로 되돌리기';
    back.dataset.back = '1';

    back.onclick = () => moveToRack();

    el.append(back);
  }

  $('cpu-count').textContent = `${cpu.length}장 남음`;

  // 개발자 설정에 따라 컴퓨터 손패 표시 여부를 갱신합니다.
  renderCpuHand();

  if (done) {
    $('status').textContent =
      turn === 'human'
        ? '내가 먼저 끝냈어요!'
        : '컴퓨터가 먼저 끝냈어요!';
  } else if (editing) {
    $('status').textContent =
      '테이블 편집 중: 타일을 선택한 뒤 새 조합으로 옮기거나 선택한 조합에 붙이세요.';
  } else {
    $('status').textContent =
      turn === 'human'
        ? '내 차례'
        : '컴퓨터가 생각 중…';
  }
}

/**
 * 개발자 설정이 켜진 경우에만 컴퓨터 손패를 표시합니다.
 *
 * 표시된 컴퓨터 타일은 확인용이며 선택하거나 이동할 수 없습니다.
 */
function renderCpuHand() {
  const panel = $('cpu-hand-panel');
  const hand = $('cpu-hand');

  if (!panel || !hand) return;

  const visible = canRevealCpuHand();

  panel.hidden = !visible;

  hand.replaceChildren();

  if (!visible) return;

  cpu.forEach(t => {
    // 컴퓨터 손패는 개발자 디버그용으로만 표시하고 조작은 막습니다.
    hand.append(tile(t, false, false));
  });
}

/**
 * 테이블 렌더링
 */
function renderTable() {
  const el = $('table');

  el.innerHTML = '';

  const shown = editing ? workTable : table;

  shown.forEach((s, i) => {
    const m = document.createElement('div');

    m.className =
      'meld' +
      (editing && targetMeld === i ? ' target-meld' : '');

    m.dataset.set = String(i);

    m.title = editing
      ? '여기에 타일을 끌어 놓거나 아래 버튼으로 붙이기'
      : '';

    s.forEach(t => {
      m.append(tile(t, selected.has(t), true));
    });

    if (editing) {
      const add = document.createElement('button');

      add.type = 'button';
      add.className = 'meld-add';
      add.textContent = '여기에 붙이기';
      add.dataset.add = String(i);

      add.onclick = e => {
        e.stopPropagation();

        targetMeld = i;

        attachToTarget();
      };

      m.append(add);
    }

    el.append(m);
  });

  if (editing) {
    const fresh = document.createElement('button');

    fresh.type = 'button';
    fresh.className = 'meld-add new-meld-add';
    fresh.textContent = '+ 새 조합';
    fresh.dataset.new = '1';

    fresh.onclick = () => moveToNew();

    el.append(fresh);
  }

  $('edit-controls').classList.toggle('hidden', !editing);

  $('play').disabled = editing;
  $('draw').disabled = editing;
  $('sort').disabled = editing;
}

/**
 * 전체 화면 갱신
 */
function render() {
  renderRack();
  renderTable();
}

/**
 * 새 게임 시작
 */
function start() {
  pool = shuffle(makeDeck());

  rack = pool.splice(0, 14);
  cpu = pool.splice(0, 14);

  table = [];

  selected.clear();

  melded = false;
  cpuMelded = false;

  turn = 'human';
  done = false;

  editing = false;
  workTable = [];
  targetMeld = -1;

  // 새 판마다 새 ID를 발급합니다.
  matchId = crypto.randomUUID();

  rewardSent = false;

  render();
}

/**
 * 가능한 조합 찾기
 */
function combinations(arr, min = 3, max = 13) {
  const out = [];

  function rec(start, cur) {
    if (cur.length >= min) {
      const set = readSet(cur);

      if (set) {
        out.push({
          tiles: [...cur],
          value: set.value,
          kind: set.kind
        });
      }
    }

    if (cur.length === max) return;

    for (let i = start; i < arr.length; i++) {
      cur.push(arr[i]);

      rec(i + 1, cur);

      cur.pop();
    }
  }

  rec(0, []);

  return out;
}

/**
 * 컴퓨터가 낼 수 있는 최적의 조합 찾기
 */
function bestSets(hand, first) {
  const sets = combinations(
    hand,
    3,
    Math.min(13, hand.length)
  )
    .filter(s => !first || s.value >= FIRST_MELD)
    .map(s => ({
      ...s,
      mask: s.tiles.reduce(
        (m, t) => m | (1 << hand.indexOf(t)),
        0
      )
    }));

  const byBit = Array.from(
    { length: hand.length },
    (_, i) => sets.filter(s => s.mask & (1 << i))
  );

  const memo = new Map();

  function dp(mask) {
    if (!mask) {
      return { n: 0, v: 0, sets: [] };
    }

    if (memo.has(mask)) {
      return memo.get(mask);
    }

    let i = 0;

    while (!(mask & (1 << i))) {
      i++;
    }

    const tail = dp(mask & ~(1 << i));

    let best = {
      n: tail.n,
      v: tail.v,
      sets: tail.sets
    };

    for (const s of byBit[i]) {
      if ((s.mask & mask) !== s.mask) continue;

      const rest = dp(mask ^ s.mask);

      const cand = {
        n: rest.n + s.tiles.length,
        v: rest.v + s.value,
        sets: [s, ...rest.sets]
      };

      if (
        cand.n > best.n ||
        (cand.n === best.n && cand.v > best.v)
      ) {
        best = cand;
      }
    }

    memo.set(mask, best);

    return best;
  }

  return dp((1 << hand.length) - 1).sets;
}

/**
 * 컴퓨터 차례로 이동
 */
function nextCpu() {
  turn = 'cpu';

  render();

  setTimeout(cpuTurn, 450);
}

/**
 * 사람이 타일을 내는 기능
 */
function humanPlay() {
  if (turn !== 'human' || done || editing) return;

  const chosen = rack.filter(t => selected.has(t));

  if (chosen.length < 3) {
    return alert('세트가 되도록 타일을 3장 이상 선택하세요.');
  }

  const set = readSet(chosen);

  if (!set) {
    return alert(
      '같은 숫자에 색이 다르거나, 같은 색의 연속 숫자여야 해요.'
    );
  }

  if (!melded && set.value < FIRST_MELD) {
    return alert(
      '첫 등록은 선택한 세트 점수가 30점 이상이어야 해요.'
    );
  }

  table.push(set.order);

  rack = rack.filter(t => !selected.has(t));

  selected.clear();

  melded = true;

  if (!rack.length) {
    done = true;
    turn = 'human';

    render();

    // 사람이 승리한 경우에만 보상을 요청합니다.
    giveWinReward();

    return;
  }

  nextCpu();
}

/**
 * 컴퓨터 차례
 */
function cpuTurn() {
  if (done) return;

  const sets = bestSets(cpu, !cpuMelded);

  if (sets.length) {
    for (const s of sets) {
      const set = readSet(s.tiles);

      if (set) {
        table.push(set.order);
      }

      const used = new Set(s.tiles);

      cpu = cpu.filter(t => !used.has(t));
    }

    cpuMelded = true;

    if (!cpu.length) {
      done = true;
      turn = 'cpu';

      render();

      // 컴퓨터가 이겼을 때는 사람에게 보상을 주지 않습니다.
      return;
    }
  } else if (pool.length) {
    cpu.push(pool.pop());
  }

  turn = 'human';

  render();
}

/**
 * 테이블 편집 시작
 */
function beginEdit() {
  if (turn !== 'human' || done || editing) return;

  if (!melded) {
    return alert(
      '먼저 내 타일로 30점 이상 등록한 뒤 테이블 조합을 바꿀 수 있어요.'
    );
  }

  editing = true;

  workTable = table.map(s => [...s]);

  selected.clear();

  targetMeld = -1;

  render();
}

/**
 * 선택한 타일을 테이블에서 제거
 */
function removeSelectedFromWork() {
  workTable = workTable
    .map(s => s.filter(t => !selected.has(t)))
    .filter(s => s.length > 0);
}

/**
 * 선택한 타일을 내 손패로 되돌리기
 */
function moveToRack() {
  if (!editing) return;

  const picked = [...selected].filter(t =>
    workTable.some(s => s.includes(t))
  );

  if (!picked.length) {
    return alert(
      '테이블에서 손패로 되돌릴 타일을 선택하세요.'
    );
  }

  const set = new Set(picked);

  workTable = workTable
    .map(s => s.filter(t => !set.has(t)))
    .filter(s => s.length);

  rack.push(...picked);

  selected.clear();

  targetMeld = -1;

  render();
}

/**
 * 선택한 타일을 새 조합으로 옮기기
 */
function moveToNew() {
  if (!editing) return;

  const picked = [...selected];

  if (!picked.length) {
    return alert('옮길 타일을 먼저 선택하세요.');
  }

  removeSelectedFromWork();

  workTable.push(picked);

  selected.clear();

  targetMeld = workTable.length - 1;

  render();
}

/**
 * 선택한 타일을 지정한 조합에 붙이기
 */
function attachToTarget() {
  if (!editing) return;

  if (
    targetMeld < 0 ||
    targetMeld >= workTable.length
  ) {
    return alert(
      '먼저 타일을 붙일 조합을 클릭하세요.'
    );
  }

  const picked = [...selected];

  if (!picked.length) {
    return alert('붙일 타일을 먼저 선택하세요.');
  }

  const target = workTable[targetMeld];

  if (picked.some(t => target.includes(t))) {
    return alert(
      '이미 해당 조합에 있는 타일은 다시 붙일 수 없어요.'
    );
  }

  removeSelectedFromWork();

  const idx = Math.min(
    targetMeld,
    workTable.length - 1
  );

  if (idx < 0) {
    return alert(
      '대상 조합이 없어졌어요. 새 조합으로 이동해 주세요.'
    );
  }

  workTable[idx].push(...picked);

  selected.clear();

  render();
}

/**
 * 테이블 편집 취소
 */
function cancelEdit() {
  editing = false;

  workTable = [];

  selected.clear();

  targetMeld = -1;

  render();
}

/**
 * 테이블 편집 확정
 */
function commitEdit() {
  if (!editing) return;

  const result = checkPlay(
    table,
    workTable,
    rack,
    melded
  );

  if (!result.ok) {
    const messages = {
      NONE: '이번 차례에 새 타일을 최소 1개 사용해야 해요.',
      BAD_SET: '테이블에 유효하지 않은 조합이 있어요. 모든 조합을 3장 이상 유효하게 만들어 주세요.',
      LOST: '기존 타일이 사라졌어요. 모든 타일을 유지해야 해요.',
      NOT_MINE: '손패에 없는 타일을 사용했어요.',
      FIRST_TOUCH: '첫 등록 전에는 기존 테이블을 바꿀 수 없어요.',
      FIRST_30: '첫 등록은 내 타일만으로 30점 이상이어야 해요.'
    };

    return alert(
      messages[result.error] ||
      '현재 배치를 확정할 수 없어요. 현재 배치를 확인해 주세요.'
    );
  }

  const played = new Set(result.played);

  rack = rack.filter(t => !played.has(t));

  table = workTable.map(s => readSet(s).order);

  melded = true;

  editing = false;

  workTable = [];

  selected.clear();

  targetMeld = -1;

  if (!rack.length) {
    done = true;
    turn = 'human';

    render();

    // 테이블 편집으로 손패를 모두 비운 경우도 승리 보상을 요청합니다.
    giveWinReward();

    return;
  }

  nextCpu();
}

/**
 * 타일을 직접 끌어 조합/손패에 놓는 기능
 */
let draggingTile = false;

document.addEventListener('dragstart', e => {
  const el = e.target.closest?.('[data-tile]');

  if (!editing || !el) return;

  const t = Number(el.dataset.tile);

  if (!selected.has(t)) {
    selected = new Set([t]);
  }

  draggingTile = true;

  e.dataTransfer.effectAllowed = 'move';

  e.dataTransfer.setData('text/plain', String(t));

  render();
});

document.addEventListener('dragover', e => {
  if (!editing || !draggingTile) return;

  const to = e.target.closest?.(
    '[data-set],#rack,#table'
  );

  if (!to) return;

  e.preventDefault();

  document
    .querySelectorAll('.drop-on')
    .forEach(x => x.classList.remove('drop-on'));

  to.classList.add('drop-on');
});

document.addEventListener('drop', e => {
  if (!editing || !draggingTile) return;

  const set = e.target.closest?.('[data-set]');

  const rackTarget = e.target.closest?.('#rack');

  const boardTarget = e.target.closest?.('#table');

  if (!set && !rackTarget && !boardTarget) return;

  e.preventDefault();

  draggingTile = false;

  document
    .querySelectorAll('.drop-on')
    .forEach(x => x.classList.remove('drop-on'));

  if (set) {
    targetMeld = Number(set.dataset.set);

    attachToTarget();
  } else if (rackTarget) {
    moveToRack();
  } else {
    moveToNew();
  }
});

document.addEventListener('dragend', () => {
  draggingTile = false;

  document
    .querySelectorAll('.drop-on')
    .forEach(x => x.classList.remove('drop-on'));
});

/**
 * 버튼 이벤트
 */
$('play').onclick = humanPlay;

$('draw').onclick = () => {
  if (turn !== 'human' || done || editing) return;

  if (pool.length) {
    rack.push(pool.pop());
  } else {
    return alert('더미 타일이 없어요.');
  }

  selected.clear();

  nextCpu();
};

$('sort').onclick = () => {
  rack.sort(
    (a, b) =>
      isJoker(a) - isJoker(b) ||
      color(a) - color(b) ||
      num(a) - num(b)
  );

  renderRack();
};

$('newgame').onclick = start;

$('edit-table').onclick = beginEdit;

$('move-new').onclick = moveToNew;

$('attach-target').onclick = attachToTarget;

$('confirm-edit').onclick = commitEdit;

$('cancel-edit').onclick = cancelEdit;

// 게임 시작
start();
