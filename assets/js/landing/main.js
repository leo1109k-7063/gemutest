import '../gemutest-storage.js';
/* =========================================================
   landing/main.js — 아케이드 · 비행기 착륙시키기 3D
   ========================================================= */
import * as THREE from './vendor/three.module.min.js';
import { AIRCRAFT, AIRCRAFT_BY_ID, DIFFICULTIES, pickRunway, runwayEnds, airportStyle } from './data.js?v=20261204r1';
import { AIRPORTS } from './airports-data.js?v=20261204r1';
import { FlightSim } from './physics.js?v=20261210free1';
import { ATC } from './atc.js?v=20261204r1';
import { World } from './world.js?v=20261210r16';
import { buildAircraft, updateAircraft, buildTowCar } from './aircraft.js?v=20261210r13';
import { ViewController, makeCamera, MenuOrbit } from './view.js?v=20261210r13';
import { Input } from './input.js?v=20261210r14';
import { HUD } from './hud.js?v=20261210r14';
import { Menu } from './menu.js?v=20261210free1';
import { AudioEngine } from './audio.js?v=20261204r1';
import { fetchHangar, buyAircraft, claimLandingReward, newMatchId, getProfile } from './rewards.js?v=20261204r1';
import { makeFrame, pickGate, buildTaxiPath, buildPushPath, taxiName } from './layout.js?v=20261210r16';
import * as TX from './textures.js?v=20261204r1';

const $ = id => document.getElementById(id);
const D = Math.PI / 180;
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const fmt = n => Number(n || 0).toLocaleString('ko-KR');

const canvas = $('scene');
const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance', logarithmicDepthBuffer: true });
const coarse = matchMedia('(pointer:coarse)').matches;
const baseDPR = Math.min(devicePixelRatio || 1, 1.5);
// 자동 품질: 낮은 FPS가 지속되면 해상도→그림자→그림자 해상도 순으로 단계적으로 낮춥니다.
const quality = {
  dpr: coarse ? Math.min(baseDPR, 1.35) : baseDPR,
  shadows: !coarse,
  level: 0, acc: 0, frames: 0, fps: 60, lastTune: 0
};
renderer.setPixelRatio(quality.dpr);
renderer.setSize(innerWidth, innerHeight);
renderer.outputColorSpace = THREE.SRGBColorSpace;
renderer.shadowMap.enabled = quality.shadows;
renderer.shadowMap.type = THREE.PCFSoftShadowMap;
renderer.setClearColor(0x0b1724);

function tuneQuality(dt, now) {
  quality.acc += dt; quality.frames++;
  if (quality.acc < 1.2) return;
  quality.fps = quality.frames / quality.acc;
  quality.acc = 0; quality.frames = 0;
  if (now - quality.lastTune < 1800) return;
  if (quality.fps < 42 && quality.dpr > 0.8) {
    quality.dpr = Math.max(0.8, quality.dpr - 0.25);
    renderer.setPixelRatio(quality.dpr);
    quality.level++;
    quality.lastTune = now;
  } else if (quality.fps < 30 && quality.shadows) {
    quality.shadows = false;
    renderer.shadowMap.enabled = false;
    quality.level++;
    quality.lastTune = now;
  } else if (quality.fps < 26 && quality.dpr > 0.6) {
    quality.dpr = 0.6;
    renderer.setPixelRatio(quality.dpr);
    quality.level++;
    quality.lastTune = now;
  }
}

const scene = new THREE.Scene();
const camera = makeCamera();
const view = new ViewController(camera, canvas);
const hud = new HUD();
const audio = new AudioEngine();
const input = new Input({ onAction: act });

const app = {
  mode: 'menu', airport: null, runwayEnd: null, sim: null, atc: null, world: null,
  aircraft: null, spec: null, towTruck: null, gate: null, paused: false,
  matchId: null, claimed: false, selection: { aircraftId: 'a220', airportId: 'ICN', difficulty: 1, view: 'cockpit', mode: 'free' },
  hangar: null, preview: null, last: 0, ready: false, lastLanding: null
};

/* ---------------- 비행 정보 표시 설정 ---------------- */
const flightSettings = $('flight-settings');
const hudModeKey = 'gemu.landing.hudMode';
let sceneryOptimization = coarse;
try {const v=GTS.local.getItem('gemu.landing.sceneryOptimization');if(v!==null)sceneryOptimization=v==='on';}catch(_){}
function applySceneryOptimization(value){sceneryOptimization=value==='on';flightSettings.querySelectorAll('[name="scenery-optimization"]').forEach(r=>r.checked=r.value===value);app.world?.setOptimization(sceneryOptimization);try{GTS.local.setItem('gemu.landing.sceneryOptimization',value);}catch(_){}}
applySceneryOptimization(sceneryOptimization?'on':'off');
const graphicsKey = 'gemu.landing.aircraftGraphics';
let aircraftGraphics=coarse?'economy':'high';
try { const saved=GTS.local.getItem(graphicsKey); if(saved==='high'||saved==='economy')aircraftGraphics=saved; } catch (_) {}
function syncGraphicsChoice(){flightSettings.querySelectorAll('[name="aircraft-graphics"]').forEach(r=>r.checked=r.value===aircraftGraphics);}
syncGraphicsChoice();
function applyAircraftGraphics(mode){
  const selected=mode==='economy'?'economy':'high';
  if(selected===aircraftGraphics)return;
  const isMenu=app.mode==='menu';
  const old=isMenu?preview.model:app.aircraft;
  // Build first: a failed allocation leaves the existing model/setting intact.
  if(old){
    let next;
    try {
      next=buildAircraft(old.spec,{graphics:selected,cockpit:old.cockpit});
      next.parts.livery.update(old.parts.livery.getOptions());
      next.group.position.copy(old.group.position);next.group.quaternion.copy(old.group.quaternion);
      next.group.scale.copy(old.group.scale);next.group.visible=old.group.visible;
      next._rev=old._rev;
      next.group.traverse(o=>{if(o.isMesh)o.castShadow=true;});
      for(let i=0;i<next.parts.engines.length;i++)next.parts.engines[i].userData.fan.rotation.copy(old.parts.engines[i].userData.fan.rotation);
      scene.add(next.group);scene.remove(old.group);disposeGroup(old.group);
      if(isMenu)preview.model=next;else app.aircraft=next;
      if(!isMenu&&app.sim)placeAircraft();
    } catch(err){
      // Keep the cockpit attached to the previous model if construction failed.
      if(!next || (isMenu?preview.model:app.aircraft)===old){old.group.add(old.cockpit.group);if(next){scene.remove(next.group);disposeGroup(next.group);}syncGraphicsChoice();console.error('Aircraft graphics change failed',err);return;}
      console.error(err);
    }
  }
  aircraftGraphics=selected;syncGraphicsChoice();
  try{GTS.local.setItem(graphicsKey,selected);}catch(_){}
}
function applyHudMode(mode) {
  const selected = mode === 'instruments' ? 'instruments' : 'classic';
  hud.setInstrumentMode(selected);
  flightSettings.querySelectorAll('[name="hud-mode"]').forEach(radio => { radio.checked = radio.value === selected; });
  $('menu-hud-mode').textContent = selected === 'instruments' ? '확대 계기판식' : '기존 표시';
  try { GTS.local.setItem(hudModeKey, selected); } catch (_) { /* 저장 제한 환경에서도 현재 선택은 유지 */ }
}
let initialHudMode = 'classic';
try { initialHudMode = GTS.local.getItem(hudModeKey) || 'classic'; } catch (_) {}
applyHudMode(initialHudMode);
let bankLimit = false, throttleMode = 'buttons';
try { bankLimit = GTS.local.getItem('gemu.landing.bankLimit') === 'on'; throttleMode = GTS.local.getItem('gemu.landing.throttleMode') === 'slider' ? 'slider' : 'buttons'; } catch (_) {}
function applyControlSettings() {
  input.releaseAll();
  document.body.dataset.throttleMode = throttleMode;
  if (app.sim) app.sim.bankLimit = bankLimit;
  flightSettings.querySelectorAll('[name="bank-limit"]').forEach(r => r.checked = r.value === (bankLimit ? 'on' : 'off'));
  flightSettings.querySelectorAll('[name="throttle-mode"]').forEach(r => r.checked = r.value === throttleMode);
  try { GTS.local.setItem('gemu.landing.bankLimit', bankLimit ? 'on' : 'off'); GTS.local.setItem('gemu.landing.throttleMode', throttleMode); } catch (_) {}
}
applyControlSettings();
function openFlightSettings() {
  if (flightSettings.open) return;
  input.releaseAll();
  flightSettings.showModal();
}
$('menu-settings').addEventListener('click', openFlightSettings);
$('btn-settings').addEventListener('click', openFlightSettings);
$('settings-close').addEventListener('click', () => flightSettings.close());
$('settings-done').addEventListener('click', () => flightSettings.close());
flightSettings.addEventListener('change', e => { if(e.target.name==='scenery-optimization')applySceneryOptimization(e.target.value); else if (e.target.name === 'hud-mode') applyHudMode(e.target.value); else if(e.target.name==='aircraft-graphics')applyAircraftGraphics(e.target.value); else if(e.target.name==='bank-limit'){bankLimit=e.target.value==='on';applyControlSettings();} else if(e.target.name==='throttle-mode'){throttleMode=e.target.value==='slider'?'slider':'buttons';applyControlSettings();} });
flightSettings.addEventListener('close', () => input.releaseAll());
// 설정 키 입력이 기존 비행 조작이나 Enter 시작 키로 전달되지 않도록 합니다.
for (const type of ['keydown', 'keyup']) flightSettings.addEventListener(type, e => e.stopPropagation());

/* ---------------- 시작 메뉴 미리보기 ---------------- */
const preview = { group: null, model: null, core: null, orbit: new MenuOrbit(camera), t: 0, radius: 82, height: 28 };

function disposeGroup(g) {
  if (!g) return;
  g.traverse(o => { if (o.geometry) o.geometry.dispose(); });
}

function clearPreview() {
  if (preview.group) { scene.remove(preview.group); disposeGroup(preview.group); preview.group = null; }
  if (preview.model) { scene.remove(preview.model.group); disposeGroup(preview.model.group); preview.model = null; }
  if (preview.core) { for (const o of preview.core) scene.remove(o); preview.core = null; }
}

function buildPreview(aircraftId) {
  clearPreview();
  const spec = AIRCRAFT_BY_ID[aircraftId] || AIRCRAFT[0];
  const style = airportStyle(app.selection.airportId);
  scene.fog = new THREE.Fog(style.haze, 220, 2400);
  scene.background = new THREE.Color(style.skyBottom);
  const g = new THREE.Group();
  // 잔디
  const gt = TX.grassTexture(style.theme).clone(); gt.needsUpdate = true;
  gt.wrapS = gt.wrapT = THREE.RepeatWrapping; gt.repeat.set(30, 30);
  const ground = new THREE.Mesh(new THREE.BoxGeometry(5000, 3, 5000), new THREE.MeshLambertMaterial({ map: gt }));
  ground.position.y = -1.6; ground.receiveShadow = true; g.add(ground);
  // 활주로
  const fakeRunway = { designator: ['15R', '33L'], length: 1600, width: 60 };
  const rw = new THREE.Mesh(new THREE.BoxGeometry(60, 0.3, 1600), new THREE.MeshLambertMaterial({ map: TX.runwayTexture(fakeRunway) }));
  rw.position.set(0, 0.16, 0); rw.receiveShadow = true; g.add(rw);
  for (let z = -760; z <= 760; z += 60) {
    for (const s of [-1, 1]) {
      const l = new THREE.Mesh(new THREE.BoxGeometry(1.6, 0.5, 1.6), new THREE.MeshBasicMaterial({ color: '#fff2c0' }));
      l.position.set(s * 33, 0.5, z); g.add(l);
    }
  }
  // 터미널 실루엣
  for (let i = 0; i < 3; i++) {
    const t = new THREE.Mesh(new THREE.BoxGeometry(120, 26 + i * 6, 260), new THREE.MeshLambertMaterial({ map: TX.terminalWallTexture(style.theme, i) }));
    t.position.set(-260 - i * 90, 13 + i * 3, -360 + i * 300);
    t.castShadow = true; g.add(t);
  }
  const tower = new THREE.Mesh(new THREE.CylinderGeometry(9, 11, 58, 8), new THREE.MeshLambertMaterial({ map: TX.towerTexture() }));
  tower.position.set(-220, 29, 320); g.add(tower);
  scene.add(g);
  preview.group = g;

  const hemi = new THREE.HemisphereLight(0xfff4dd, 0x56674f, 1.0);
  const sun = new THREE.DirectionalLight(0xffedc4, 1.5);
  sun.position.set(-700, 900, 500); sun.castShadow = true;
  sun.shadow.mapSize.set(1024, 1024);
  sun.shadow.camera.left = -500; sun.shadow.camera.right = 500;
  sun.shadow.camera.top = 500; sun.shadow.camera.bottom = -500;
  scene.add(hemi, sun);
  preview.core = [hemi, sun];

  const model = buildAircraft(spec, {graphics:aircraftGraphics});
  model.group.position.set(0, spec.gearH + 0.2, 0);
  model.group.rotation.y = 0.55;
  model.cockpit.group.visible = false;
  model.group.traverse(o => { if (o.isMesh) o.castShadow = true; });
  scene.add(model.group);
  preview.model = model;
  preview.orbit.t = 0.8;
  view.mode = 'menu';
}

/* ---------------- 메뉴 ---------------- */
const menu = new Menu({
  aircraft: AIRCRAFT,
  airports: AIRPORTS,
  difficulties: DIFFICULTIES,
  onStart: sel => startGame(sel),
  onBuy: id => purchaseAircraft(id),
  onView: mode => { app.selection.view = mode; }
});

async function loadHangar() {
  let hangar = await fetchHangar();
  if (!hangar.ok && !hangar.guest) {
    hangar = { ...hangar, aircraft: AIRCRAFT.map(a => ({ id: a.id, price: a.price, owned: a.isDefault, is_default: a.isDefault })) };
  }
  if (hangar.ok && !hangar.aircraft?.length) {
    hangar.aircraft = AIRCRAFT.map(a => ({ id: a.id, price: a.price, owned: a.isDefault, is_default: a.isDefault }));
  }
  app.hangar = hangar;
  menu.setHangar(hangar);
  return hangar;
}

async function purchaseAircraft(id) {
  const spec = AIRCRAFT_BY_ID[id];
  if (!spec) return;
  const status = $('menu-purchase-status');
  const say = t => { if (status) status.textContent = t; };
  if (!getProfile()) {
    say('로그인하면 코인으로 기체를 구매할 수 있어요. (로그인 후 상점 > 게임 아이템 > 항공기)');
    return;
  }
  const price = menu.price(id);
  if (!confirm(`${spec.name} 기체를 🪙 ${price}코인에 구매할까요?`)) return;
  const res = await buyAircraft(id);
  if (!res?.ok) {
    say(res?.missing ? '51번 SQL을 Supabase에서 실행하면 기체 구매가 켜집니다.' : `구매 실패: ${res?.message || '서버 오류'}`);
    return;
  }
  say(`${spec.name} 구매 완료! 이제 선택할 수 있어요.`);
  await loadHangar();
  menu.aircraftId = id;
  menu.render();
}

/* ---------------- 게임 시작 ---------------- */
function clearGame() {
  if (app.world) { app.world.dispose(); app.world = null; }
  if (app.aircraft) { scene.remove(app.aircraft.group); disposeGroup(app.aircraft.group); app.aircraft = null; }
  if (app.towTruck) { scene.remove(app.towTruck); disposeGroup(app.towTruck); app.towTruck = null; }
  if (app.shadow) { scene.remove(app.shadow); disposeGroup(app.shadow); app.shadow = null; }
  app.sim = null; app.atc = null; app.airport = null; app.runwayEnd = null; app.gate = null;
}

function startGame(selection = menu.selection()) {
  if (!app.ready) return;
  try {
    audio.resume();
    audio.setAircraft(AIRCRAFT_BY_ID[selection.aircraftId] || AIRCRAFT[0]);
    clearPreview();
    clearGame();
    document.body.classList.remove('in-menu');
    hud.hideResult();
    $('pause-overlay').style.display = 'none';
    app.paused = false;
    app.mode = 'playing';
    app.airport = AIRPORTS.find(a => a.id === selection.airportId) || AIRPORTS[0];
    app.spec = AIRCRAFT_BY_ID[selection.aircraftId] || AIRCRAFT[0];
    app.selection = { ...selection, airportId: app.airport.id, aircraftId: app.spec.id, mode: selection.mode === 'train' ? 'train' : 'free' };
    app.selection.mode = app.selection.mode || 'free';
    menu.hide();
    $('menu-overlay').classList.add('hidden');

    const difficulty = DIFFICULTIES[selection.difficulty] ?? DIFFICULTIES[1];
    const windFrom = Math.random() * 360;
    const windSpeed = (2.5 + Math.random() * 6) * difficulty.wind;
    const runwayEnd = pickRunway(app.airport, windFrom);
    app.runwayEnd = runwayEnd;
    const rel = (windFrom - runwayEnd.heading) * D;
    const wind = { from: windFrom, speed: windSpeed, head: windSpeed * Math.cos(rel), cross: -windSpeed * Math.sin(rel) };

    app.world = new World(scene, renderer, app.airport, runwayEnd, sceneryOptimization);
    app.gate = pickGate(app.airport, runwayEnd);
    app.aircraft = buildAircraft(app.spec, {graphics:aircraftGraphics});
    app.aircraft.group.traverse(o => { if (o.isMesh) o.castShadow = true; });
    scene.add(app.aircraft.group);
    const shadow = new THREE.Mesh(new THREE.PlaneGeometry(1, 1), new THREE.MeshBasicMaterial({ map: TX.shadowTexture(), transparent: true, depthWrite: false, opacity: 0.7 }));
    shadow.rotation.x = -Math.PI / 2;
    shadow.scale.set(app.spec.span * 1.15, app.spec.length * 1.25, 1);
    scene.add(shadow);
    app.shadow = shadow;

    app.sim = new FlightSim({
      aircraft: app.spec, runwayEnd, difficulty, events: true, wind,
      seed: (Date.now() % 100000) + 17,
      obstacles: app.world.obstacles, bankLimit,
      freeLanding: app.selection.mode === 'free'
    });
    hud.clearLog();
    app.sim.on('message', m => hud.push(m.text, m.kind));
    app.sim.on('*', handleSimEvent);
    app.atc = new ATC(app.sim, app.airport, runwayEnd, { gate: app.gate });
    app.atc.clearance();

    app.sim.on('touchdown', d => {
      audio.thump(Math.min(1, Math.abs(d.vs) / 5));
      const strength = Math.min(1, d.smoke ?? Math.abs(d.vs) / 4);
      // 접지 순간의 짧은 충격 흔들림 (약 0.18~0.3) — 비행 내내 떨리던 흔들림 대체
      view.impact(clamp(0.18 + strength * 0.12, 0.18, 0.3));
      if (app.world && app.aircraft) {
        const grp = app.aircraft.group;
        const hdg = app.runwayEnd.heading + (app.sim.state.psi || 0) / D;
        for (const s of [-1, 1]) {
          const wp = new THREE.Vector3(s * app.spec.gearX, 0, app.spec.gearZ).applyMatrix4(grp.matrixWorld);
          app.world.spawnTireSmoke(wp.x, wp.z, strength * 0.85);
          // 착지 지점 타이어 스키드 마크를 활주로에 남깁니다 (속도·충격에 비례)
          app.world.addSkidMark(wp.x, wp.z, hdg, strength, 16 + Math.min(22, (d.V || 60) * 0.28));
        }
        app.lastSkidT = performance.now();
        if (strength > 0.5) audio.tireSqueal(strength);
      }
      hud.push(`접지! ${Math.round(-d.vs * 196.85)} fpm · ${Math.round(d.V * 1.944)} kt${d.hard ? ' · 경고: 경착륙' : ''}`, d.hard ? 'warn' : 'atc');
    });
    app.sim.on('phase', p => hud.setPhase(phaseLabel(p.phase)));

    $('btn-tow-free').classList.add('hidden');
    $('btn-skip').classList.add('hidden');
    app.matchId = newMatchId();
    app.claimed = false;
    app.lastLanding = null;
    hud.setAirport(app.airport, runwayEnd);
    hud.setGate(app.gate);
    hud.setPhase('최종 접근');
    hud.setView(selection.view === 'chase' ? '외부 시점' : '기장 시점');
    view.setMode(selection.view === 'chase' ? 'chase' : 'cockpit');
    input.setActive(true);
    input.setThrottle(0.3);
    app.sim.setThrottle(0.3);
    placeAircraft();
    if (view.mode === 'chase') {
      const off = new THREE.Vector3(Math.sin(Math.PI) * Math.cos(0.16), Math.sin(0.16), Math.cos(Math.PI) * Math.cos(0.16))
        .multiplyScalar(90).applyQuaternion(app.aircraft.group.quaternion);
      view.smoothPos.copy(app.aircraft.group.position).add(off);
    }
    hud.flash(`${app.airport.name} · 활주로 ${runwayEnd.designator} 착륙 허가. 기어(G)·플랩(F) 준비!`, 'atc');
    $('loading')?.classList.add('done');
  } catch (err) {
    console.error(err);
    window.__landingError?.(err.message || String(err));
  }
}

function phaseLabel(p) {
  return { approach: '최종 접근', rollout: '활주로 롤아웃', stopped: '정지 완료', tow: '토잉 — 게이트 이동', push: '푸시백', takeoff: '이륙 활주', takeoffDone: '이륙 완료', over: '종료' }[p] || p;
}

/* ---------------- 기체 배치 ---------------- */
let lastControls = { pitch: 0, bank: 0, rudder: 0 };
function placeAircraft() {
  if (!app.sim || !app.aircraft || !app.world) return;
  const st = app.sim.snapshot();
  const spec = app.spec;
  const wp = app.world.frame.toWorld(st.x, st.z);
  const grp = app.aircraft.group;
  grp.visible = true;
  grp.rotation.order = 'YXZ';
  grp.position.set(wp.x, st.y + spec.gearH, wp.z);
  // heading 은 도, st.psi 는 라디안입니다. psi 를 도로 착각해 *D 로 묶으면 선회가 0.017배로 줄어듭니다.
  grp.rotation.y = app.runwayEnd.heading * D + st.psi;
  grp.rotation.x = -st.th;
  grp.rotation.z = -st.ph;
  grp.updateMatrixWorld(true);
  const cockpitVisible = view.mode === 'cockpit' && app.mode !== 'menu';
  updateAircraft(app.aircraft, {
    ...st, cockpitVisible, magHdg: app.runwayEnd.displayHeading,
    engineFailBeforeV1: st.engineFailBeforeV1
  }, lastControls, app.lastDt || 0.016, performance.now() / 1000);
  if (app.shadow) {
    app.shadow.position.set(wp.x, 0.35, wp.z);
    app.shadow.rotation.z = -(app.runwayEnd.heading * D + st.psi);
    app.shadow.material.opacity = st.y < 60 ? Math.max(0, 0.7 - st.y / 90) : 0;
  }
  if (app.towTruck) {
    const towing = st.phase === 'tow' || st.phase === 'push';
    app.towTruck.visible = towing;
    if (towing) {
      const nose = new THREE.Vector3(0, spec.gearH - 0.2, spec.length / 2 + 5).applyMatrix4(grp.matrixWorld);
      app.towTruck.position.copy(nose);
      app.towTruck.position.y = 0;
      app.towTruck.rotation.y = grp.rotation.y + (st.phase === 'push' ? Math.PI : 0);
      if (app.towTruck.userData.beacon) app.towTruck.userData.beacon.visible = Math.sin(performance.now() / 180) > 0;
    }
  }
}

/* ---------------- 이벤트 ---------------- */
function handleSimEvent(type, data) {
  switch (type) {
    case 'callout':
      audio.callout(data.key);
      hud.setCalloutKind(data.key === 'goaround' ? 'emergency' : 'atc');
      if (data.key === 'goaround') hud.flash('복행! 복행! 스로틀 TOGA · 기수 올림', 'emergency');
      break;
    case 'goAround':
      audio.beep(980, 0.25, 0.09); view.impact(0.16); hud.flash('복행! 활주로에 항공기가 있습니다 — 스로틀 TOGA, 기수 올림', 'emergency'); break;
    case 'brakeFail':
      // 브레이크가 터지는 순간 짧게 흔들립니다.
      view.impact(0.22);
      audio.beep(320, 0.4, 0.1); break;
    case 'engineFail':
      view.impact(0.26);
      audio.beep(240, 0.5, 0.1); break;
    case 'gust':
      // 강풍 이벤트가 시작되는 순간 기체가 흔들립니다 (이후 상시 흔들림 없음)
      view.impact(0.18); break;
    case 'stopped':
      if (data.touchAndGo) showTouchAndGoResult(data);
      else showLandingResult(data);
      break;
    case 'crash':
      // 지형·건물 충돌 포함 모든 추락: 충격음 + 강한 화면 흔들림 + 경고
      audio.crash(data?.collision ? 1 : 0.55);
      view.impact(data?.collision ? 1.3 : 1.0);
      hud.flash(data?.collision ? `💥 ${data.reason}` : '💥 추락했습니다', 'emergency');
      showCrashResult(data); break;
    case 'towDone':
      // 게이트 정지 → 탑승교·GPU·수하물 장비가 붙는 연출을 먼저 보여주고 결과를 띄웁니다.
      app.world?.showGateSupport();
      hud.push('게이트 정지 — 탑승교와 지상 지원 장비를 연결합니다.', 'atc');
      setTimeout(() => { if (app.mode !== 'menu') showGateResult(); }, 2400);
      break;
    case 'pushDone':
      showHoldResult(); break;
    case 'takeoffSuccess':
      // 자유 비행에서는 이륙 후에도 계속 조종합니다. 정밀 모드는 기존처럼 결과 화면을 띄웁니다.
      if (app.selection.mode === 'free') {
        hud.flash('이륙 성공 · 계속 비행하세요', 'atc');
        hud.push(`이륙 성공 · ${Math.round(data.V * 1.944)} kt · 활주 ${Math.round(data.z - 80)} m`, 'atc');
      } else showTakeoffResult(data);
      break;
    case 'rto':
      showResultOverlay({
        title: '🛑 이륙 중단(RTO) 성공',
        subtitle: data.beforeV1 ? 'V1 이전 고장 — 올바른 판단입니다.' : 'V1 이후였지만 활주로 안에 정지했습니다.',
        rows: [['결과', '이륙 중단', 'good'], ['브레이크 고장', data.brakeFail ? '극복' : '없음']],
        tone: 'ok', actions: [{ act: 'retry', label: '다시 도전', primary: true }, { act: 'menu', label: '메뉴' }],
        reward: ''
      });
      claimReward(0, 'rto');
      break;
    default: break;
  }
}

function showResultOverlay({ title, subtitle, rows, actions, tone = 'ok', reward = '' }) {
  app.mode = 'result';
  input.setActive(false);
  hud.showResult({ title, subtitle, rows, actions, tone, reward });
}

function touchdownRows(t) {
  if (!t) return [];
  const vs = -t.vs;
  const pd = t.pit / D;
  return [
    ['접지 강하율', `${Math.round(vs * 196.85)} fpm`, vs > 3 ? 'warn' : 'good'],
    ['접지 위치', `문턱 뒤 ${Math.round(t.z)} m`],
    ['중심선 편차', `${Math.abs(t.x).toFixed(1)} m`],
    ['접지 피치', `${pd.toFixed(1)}°`],
    ['접지 속도', `${Math.round(t.V * 1.944)} kt`]
  ];
}

function showLandingResult(data) {
  const t = data.touchdown;
  const score = data.score;
  app.lastLanding = data;
  const rows = [['착륙 점수', `${score} / 100`, score >= 75 ? 'good' : score >= 60 ? 'warn' : 'bad'], ...touchdownRows(t),
    ['정지 위치', `${Math.round(data.stop.z)} m`, data.stop.z <= app.runwayEnd.length ? 'good' : 'bad']];
  const freeMode = app.selection.mode === 'free';
  const actions = [];
  if (freeMode) actions.push({ act: 'resume', label: '계속 비행 (재이륙)', primary: true });
  if (score >= 50 && app.gate) actions.push({ act: 'tow', label: '견인 시작 → 게이트', primary: !freeMode });
  actions.push({ act: 'retry', label: '다시 도전' });
  actions.push({ act: 'menu', label: '메뉴' });
  showResultOverlay({
    title: score >= 90 ? '🏆 완벽한 착륙!' : score >= 75 ? '👍 훌륭한 착륙' : score >= 60 ? '🙂 무난한 착륙' : '😅 안전하게 멈춰습니다',
    subtitle: `${app.airport.name} 활주로 ${app.runwayEnd.designator} · 난이도 ${(DIFFICULTIES[app.selection.difficulty] || DIFFICULTIES[1]).name}${freeMode ? ' · 자유 비행' : ''}`,
    rows, actions, tone: score >= 60 ? 'ok' : 'bad',
    reward: app.claimed ? '이번 비행 보상은 이미 지급됐습니다.' : '🪙 보상 확인 중…'
  });
  claimReward(score, 'landed');
}

/** 자유 비행 터치 앤 고: 결과 화면으로 멈추지 않고 콘솔에 기록만 남깁니다. */
function showTouchAndGoResult(data) {
  app.lastLanding = data;
  const score = data.score;
  const t = data.touchdown || {};
  hud.flash(`터치 앤 고 · 착륙 ${score}점 — 계속 비행 중`, 'atc');
  hud.push(`착륙 ${score}점 · 접지 ${Math.round(-(t.vs || 0) * 196.85)} fpm · ${t.gear < 0.9 ? '기어 미전개 ' : ''}${t.z >= 0 && t.z <= app.runwayEnd.length ? '활주로 위' : '활주로 밖'}`, 'atc');
  claimReward(score, 'landed');
}

function showCrashResult(data) {
  const hit = data?.collision;
  const rows = [['결과', '실패', 'bad']];
  if (hit) rows.push(['충돌 대상', hit.kind === 'terrain' ? '산(지형)' : (hit.obstacle?.name || '공항 건물'), 'bad']);
  rows.push(['난이도', (DIFFICULTIES[app.selection.difficulty] || DIFFICULTIES[1]).name]);
  showResultOverlay({
    title: hit ? '💥 충돌 — 게임 오버' : '💥 착륙 실패',
    subtitle: data.reason,
    rows,
    actions: [{ act: 'retry', label: '다시 도전', primary: true }, { act: 'menu', label: '메뉴' }],
    tone: 'bad', reward: 'XP 1을 받습니다.'
  });
  claimReward(0, 'crash');
}

async function claimReward(score, outcome) {
  if (app.claimed) return;
  app.claimed = true;
  const res = await claimLandingReward({
    score, difficulty: app.selection.difficulty, aircraftId: app.selection.aircraftId,
    airport: app.airport?.id || '', runway: app.runwayEnd?.designator || '',
    outcome, matchId: app.matchId, gate: app.gate?.name || null
  });
  const el = document.querySelector('#result-box .result-reward');
  if (!res || !res.ok) {
    const msg = res?.guest ? '로그인하면 코인과 XP를 받을 수 있어요.' : (res?.missing ? '51번 SQL을 Supabase에서 실행하면 코인·XP가 지급됩니다.' : (res?.message || '보상 지급 실패'));
    if (el) el.textContent = msg;
    return;
  }
  if (res.duplicate) { if (el) el.textContent = '이미 지급된 기록입니다.'; return; }
  if (el) el.textContent = `🪙 +${res.granted_coins}코인 · ⭐ +${res.granted_xp}XP  (보유 ${fmt(res.coins)}코인)`;
  hud.flash(`보상: 🪙 +${res.granted_coins} · XP +${res.granted_xp}`, 'atc');
}

function showGateResult() {
  app.mode = 'result';
  input.setActive(false);
  hud.showResult({
    title: '🛬 게이트 도착',
    subtitle: `${app.gate?.terminal || '터미널'} · ${app.gate?.name || '게이트'}`,
    rows: [['착륙 점수', `${app.sim?.score || 0} / 100`], ['다음 단계', '푸시백 후 이륙']],
    actions: [{ act: 'push', label: '푸시백 시작 →', primary: true }, { act: 'takeoff', label: '바로 이륙' }, { act: 'menu', label: '메뉴' }],
    tone: 'ok', reward: app.sim?.state?.gate ? `토잉 완료 · ${app.gate.name}` : ''
  });
}

function showHoldResult() {
  app.mode = 'result';
  input.setActive(false);
  hud.showResult({
    title: '🛫 활주로 대기',
    subtitle: `활주로 ${app.runwayEnd.designator} · 이륙 절차를 시작하세요`,
    rows: [['스로틀', '100% (W)'], ['플랩', '10° (F)'], ['회전', 'VR 약 ' + app.spec.perf.vr + ' kt']],
    actions: [{ act: 'takeoff', label: '이륙 시작', primary: true }, { act: 'menu', label: '메뉴' }],
    tone: 'ok', reward: '이륙 중 엔진 고장 이벤트가 발생할 수 있습니다.'
  });
}

function showTakeoffResult(data) {
  app.mode = 'result';
  input.setActive(false);
  hud.showResult({
    title: '🛫 이륙 성공!',
    subtitle: data.engineOut ? '엔진 고장 상태에서 이륙에 성공했습니다!' : '착륙부터 토잉, 출발까지 완료했습니다.',
    rows: [['착륙 점수', `${app.sim?.score || 0} / 100`, 'good'], ['이륙 속도', `${Math.round(data.V * 1.944)} kt`], ['활주 거리', `${Math.round(data.z - 80)} m`]],
    actions: [{ act: 'retry', label: '한 번 더', primary: true }, { act: 'menu', label: '메뉴' }],
    tone: 'ok', reward: ''
  });
}

/* ---------------- 단계 진행 ---------------- */
/** 자유 비행: 결과 화면을 닫고 그 자리에서 다시 조종을 이어갑니다. */
function resumeFlight() {
  if (!app.sim) return;
  hud.hideResult();
  app.mode = 'playing';
  app.paused = false;
  // 재이륙 준비: 전개된 스포일러와 역추진을 풀어 스로틀만 올리면 다시 뜰 수 있게 합니다.
  if (app.sim.state.spoilerTarget > 0) app.sim.setSpoiler(false);
  if (app.sim.state.reverse) app.sim.setReverse(false);
  input.setActive(true);
  input.setThrottle(app.sim.state.thr || 0);
  hud.setPhase(phaseLabel(app.sim.phase));
  hud.flash('계속 비행 — 스포일러 접음. 스로틀(W)로 재이륙', 'atc');
}

function startTow() {
  if (!app.sim || app.sim.phase !== 'stopped' || app.sim.state.V >= 0.1 || !app.gate) return;
  $('btn-tow-free').classList.add('hidden');
  hud.hideResult();
  app.mode = 'playing';
  const built = buildTaxiPath(app.world.frame, app.sim.state, app.gate, app.airport, app.world.obstacles, app.spec.span / 2 + 8);
  if (!app.towTruck) { app.towTruck = buildTowCar(); scene.add(app.towTruck); }
  app.sim.startTow(built.path, app.gate);
  $('btn-skip').classList.remove('hidden');
  hud.setPhase('토잉 — 게이트로 이동');
  hud.flash(`${taxiName(app.world.frame, app.gate, built.side, app.airport, built.connector)} · ${app.gate?.name || '게이트'}까지 유도합니다.`, 'atc');
  view.setMode('chase');
  hud.setView('외부 시점');
  snapChase();
  input.setActive(false);
  app.sim.say('견인차가 기체를 게이트로 견인합니다.', 'atc');
}

function startPush() {
  if (!app.sim) return;
  hud.hideResult();
  app.mode = 'playing';
  const path = buildPushPath(app.world.frame, app.gate, app.world.obstacles, app.spec.span / 2 + 8);
  if (!app.towTruck) { app.towTruck = buildTowCar(); scene.add(app.towTruck); }
  app.sim.startPush(path, app.gate);
  $('btn-skip').classList.remove('hidden');
  hud.setPhase('푸시백');
  hud.flash('푸시백 후 활주로 시작점으로 이동합니다.', 'atc');
  input.setActive(false);
}

function beginTakeoff() {
  if (!app.sim) return;
  hud.hideResult();
  app.mode = 'playing';
  if (!app.towTruck) { app.towTruck = buildTowCar(); scene.add(app.towTruck); }
  app.sim.beginTakeoff();
  $('btn-tow-free').classList.add('hidden');
  $('btn-skip').classList.add('hidden');
  hud.setPhase('이륙 활주');
  hud.flash('스로틀 100% (W) · 플랩 10° (F) · VR에서 기수 올림', 'atc');
  input.setActive(true);
  input.setThrottle(0);
  app.sim.setThrottle(0);
  view.setMode('chase');
  hud.setView('외부 시점');
  snapChase();
  app.sim.say('이륙 활주를 시작합니다. 스로틀 100%.', 'atc');
}

/* ---------------- 메뉴 복귀 ---------------- */
function goMenu(force = false) {
  if (!force && (app.sim?.phase === 'approach' || app.sim?.phase === 'takeoff') && !confirm('비행을 종료하고 메뉴로 돌아갈까요?')) return;
  hud.hideResult();
  $('pause-overlay').style.display = 'none';
  input.setActive(false);
  clearGame();
  app.mode = 'menu';
  $('btn-tow-free').classList.add('hidden');
  $('btn-skip').classList.add('hidden');
  document.body.classList.add('in-menu');
  menu.show();
  buildPreview(app.selection.aircraftId);
  menu.render();
}

function snapChase() {
  if (!app.aircraft) return;
  const off = new THREE.Vector3(Math.sin(Math.PI) * Math.cos(0.16), Math.sin(0.16), Math.cos(Math.PI) * Math.cos(0.16))
    .multiplyScalar(90).applyQuaternion(app.aircraft.group.quaternion);
  view.smoothPos.copy(app.aircraft.group.position).add(off);
}

/* ---------------- 버튼/키 ---------------- */
/* 옛 press() 의 키 코드 → 화면 버튼과 같은 동작 이름 */
const KEY_ACTIONS = {
  Enter: 'enter', KeyP: 'pause', KeyG: 'gear', KeyF: 'flapDown', KeyV: 'flapUp',
  KeyX: 'spoiler', KeyR: 'reverse', KeyY: 'invert', KeyC: 'camera', KeyK: 'skip',
  KeyM: 'mute', Escape: 'menu'
};

function act(a) {
  a = KEY_ACTIONS[a] || a;
  if (a === 'skip' && app.sim && (app.sim.phase === 'tow' || app.sim.phase === 'push')) {
    const p = app.sim.state.towPath;
    if (p && p.length) {
      const last = p[p.length - 1];
      app.sim.state.x = last.x; app.sim.state.z = last.z;
      app.sim.state.towIndex = p.length;
      app.sim.finishTow();
    }
    return;
  }
  if (a === 'enter') {
    if (app.mode === 'menu') { startGame(menu.selection()); return; }
    const primary = document.querySelector('#result-box [data-result-act]');
    if (primary && $('result-overlay').style.display !== 'none') { primary.click(); return; }
  }
  if (a === 'menu') { goMenu(); return; }
  if (a === 'help') { toggleHelp(); return; }
  if (a === 'camera') { toggleView(); return; }
  if (a === 'pause') { togglePause(); return; }
  if (a === 'mute') { const m = audio.toggle(); $('btn-mute').textContent = m ? '🔇 소리' : '🔊 소리'; return; }
  if (!app.sim || app.mode === 'menu') return;
  const sim = app.sim;
  if (a === 'gear') sim.setGear(sim.state.gearTarget < 0.5);
  // 플랩은 cf49043과 같이 지금 위치에서 한 단씩 (목표값 누적이 아님)
  else if (a === 'flapDown') sim.setFlaps(Math.round(sim.state.flaps) + 1);
  else if (a === 'flapUp') sim.setFlaps(Math.round(sim.state.flaps) - 1);
  else if (a === 'spoiler') sim.setSpoiler(sim.state.spoilerTarget < 0.5);
  else if (a === 'reverse') sim.setReverse(!sim.state.reverse);
  else if (a === 'invert') {
    input.invert = !input.invert;
    hud.flash(`상하 조작 반전: ${input.invert ? 'ON (↑ 기수 올림)' : 'OFF (↓ 기수 올림)'}`, 'atc');
  }
  else if (a === 'restart') startGame(app.selection);
}

function toggleView() {
  if (!app.sim) return;
  const mode = view.toggle();
  if (mode === 'chase') snapChase();
  hud.setView(mode === 'chase' ? '외부 시점' : '기장 시점');
  hud.flash(mode === 'chase' ? '외부 시점 — 플랩·스포일러·기어 애니메이션' : '기장 시점 — 3D 스로틀 레버 · 360° 시점', 'atc');
}

function togglePause() {
  if (!app.sim || app.mode === 'menu') return;
  app.paused = !app.paused;
  app.sim.setPaused(app.paused);
  $('pause-overlay').style.display = app.paused ? 'flex' : 'none';
  $('btn-pause').textContent = app.paused ? '▶ 계속' : '⏸ 일시정지';
  // 터치로 일시정지 버튼을 누를 때, 뒤이어 발생하는 click이 방금 켜진 오버레이에 닿아
  // 곧바로 해제되는 것을 막습니다.
  app.pausedAt = app.paused ? performance.now() : 0;
}

function toggleHelp() {
  const el = $('help-overlay');
  el.style.display = el.style.display === 'flex' ? 'none' : 'flex';
}

$('btn-tow-free').addEventListener('click', startTow);
$('btn-skip').addEventListener('click', () => act('skip'));
$('btn-view').addEventListener('click', toggleView);
$('btn-pause').addEventListener('click', togglePause);
$('btn-mute').addEventListener('click', () => act('mute'));
$('btn-help').addEventListener('click', toggleHelp);
$('help-close').addEventListener('click', toggleHelp);
$('btn-restart').addEventListener('click', () => { if (app.sim) startGame(app.selection); });
$('btn-menu').addEventListener('click', () => goMenu());
$('pause-overlay').addEventListener('pointerdown', () => {
  // 일시정지 버튼을 누를 때 뒤따르는 click이 아니라, 오버레이를 직접 누른 경우에만 재개합니다.
  if (app.paused && performance.now() - (app.pausedAt || 0) > 350) togglePause();
});

$('result-overlay').addEventListener('click', e => {
  const btn = e.target.closest('[data-result-act]');
  if (!btn) return;
  const a = btn.dataset.resultAct;
  if (a === 'retry') startGame(app.selection);
  else if (a === 'menu') goMenu(true);
  else if (a === 'tow') startTow();
  else if (a === 'resume') resumeFlight();
  else if (a === 'push') startPush();
  else if (a === 'takeoff') beginTakeoff();
});

/* ---------------- 루프 ---------------- */
function frame(now) {
  requestAnimationFrame(frame);
  const dt = clamp((now - app.last) / 1000 || 0, 0, 0.05);
  app.last = now;
  app.lastDt = dt;
  if (app.mode === 'menu') {
    preview.t += dt;
    if (preview.model) {
      const state = { gear: 1, flaps: (Math.sin(preview.t * 0.5) > 0.6 ? 3 : 1), spoiler: 0, thr: 0.35, cockpitVisible: false };
      updateAircraft(preview.model, state, { pitch: 0, bank: Math.sin(preview.t * 0.6) * 0.1, rudder: 0 }, dt, now / 1000);
    }
    preview.orbit.update(dt, new THREE.Vector3(0, 6, 0), preview.radius, preview.height);
  } else if (app.sim) {
    if (!app.paused && !flightSettings.open) {
      lastControls = input.read(dt);
      if (app.mode === 'playing' || app.sim.phase === 'approach' || app.sim.phase === 'takeoff' || app.sim.phase === 'rollout') {
        app.sim.update(dt, lastControls);
      }
      app.atc?.update(dt);
      const st = app.sim.snapshot();
      $('btn-tow-free').classList.toggle('hidden', !(app.selection.mode === 'free' && app.mode === 'playing' && st.phase === 'stopped' && st.V < 0.1 && app.gate));
      placeAircraft();
      app.world?.update(dt, now / 1000, st, camera);
      hud.update(st, app.airport, app.runwayEnd);
      view.update(dt, app.aircraft.group, app.spec, st);
      audio.update(st);
      // 롤아웃 내내 바퀴 자국이 이어지도록 일정 간격으로 남깁니다.
      if ((st.phase === 'rollout' || st.phase === 'stopped') && (st.V || 0) > 6) {
        const nowMs = performance.now();
        if (nowMs - (app.lastSkidT || 0) > 150) {
          app.lastSkidT = nowMs;
          const grp = app.aircraft.group;
          const hdg = app.runwayEnd.heading + (st.psi || 0) / D;
          for (const s of [-1, 1]) {
            const wp = new THREE.Vector3(s * app.spec.gearX, 0, app.spec.gearZ).applyMatrix4(grp.matrixWorld);
            app.world?.addSkidMark(wp.x, wp.z, hdg, 0.45 + Math.min(0.45, (st.V || 0) / 90), 11);
          }
        }
      }
    }
  }
  renderer.render(scene, camera);
  tuneQuality(dt, now);
}

addEventListener('resize', () => {
  // 폰을 돌리면 화각(세로/가로)과 픽셀비율을 다시 계산합니다.
  renderer.setPixelRatio(quality.dpr);
  renderer.setSize(innerWidth, innerHeight);
  camera.aspect = innerWidth / innerHeight;
  camera.updateProjectionMatrix();
});
camera.aspect = innerWidth / innerHeight;
camera.updateProjectionMatrix();

/* ---------------- 부팅 ---------------- */
async function boot() {
  document.body.classList.add('in-menu');
  buildPreview(app.selection.aircraftId);
  menu.render();
  try { await loadHangar(); } catch (e) { console.warn('hangar', e); }
  app.ready = true;
  $('loading')?.classList.add('done');
  app.last = performance.now();
  requestAnimationFrame(frame);

  const params = new URLSearchParams(location.search);
  if (params.get('autostart') === '1') {
    const sel = {
      aircraftId: params.get('aircraft') || 'a220',
      airportId: params.get('airport') || 'ICN',
      difficulty: Number(params.get('diff') ?? 1),
      view: params.get('view') === 'chase' ? 'chase' : 'cockpit',
      mode: params.get('mode') === 'train' ? 'train' : 'free'
    };
    menu.aircraftId = sel.aircraftId; menu.airportId = sel.airportId; menu.difficulty = sel.difficulty; menu.view = sel.view; menu.mode = sel.mode;
    menu.render();
    startGame(sel);
  }
}

/* ---------------- 검증용 디버그 API ---------------- */
window.__landing = {
  get ready() { return app.ready; },
  get mode() { return app.mode; },
  get errors() { return window.__landingErrors; },
  get sim() { return app.sim; },
  get cockpit() { return app.aircraft?.cockpit; },
  get camera() { return camera; },
  get THREE() { return THREE; },
  get view() { return view; },
  get aircraftGroup() { return app.aircraft?.group; },
  get scene() { return scene; },
  get app() { return app; },
  get state() { return app.sim?.snapshot() || null; },
  get input() { return input; },
  get world() { return app.world; },
  showSupport() { app.world?.showGateSupport(); return !!app.world?.supportShown; },
  facilities() {
    const w = app.world;
    if (!w) return null;
    const count = o => { let n = 0; w.group?.traverse?.(x => { if (x.isMesh || x.isSprite) n++; }); return n; };
    return {
      meshes: count(), signs: w.signs?.length || 0, staticAircraft: w.staticAircraft?.length || 0,
      taxiLights: w.taxiLights?.count || 0, smoke: w.smoke?.length || 0,
      skidMarks: w.skidMarks?.length || 0, support: !!w.supportShown, skybridge: !!w.skybridge,
      taxiways: (w.taxiPlan ? { right: w.taxiPlan.right, left: w.taxiPlan.left, connectors: w.taxiPlan.names } : null),
      hasLocalizer: !!w.localizer, hasTaxiGroup: !!w.taxiGroup, gate: w.gate?.name || null
    };
  },
  get quality() { return { ...quality }; },
  get look() { return { yaw: view.yaw, pitch: view.pitch, chaseYaw: view.chaseYaw, degrees: view.lookDegrees(), fov: camera.fov, aspect: camera.aspect }; },
  get reverser() {
    const eg = app.aircraft?.parts?.engines?.[0];
    const r = eg?.userData?.reverser;
    return r ? { bucket: r.buckets[0].rotation.z, sleeve: r.sleeve.position.z } : null;
  },
  spawnSmoke(strength = 1) {
    if (!app.world || !app.aircraft) return;
    const grp = app.aircraft.group;
    for (const s of [-1, 1]) {
      const wp = new THREE.Vector3(s * app.spec.gearX, 0, app.spec.gearZ).applyMatrix4(grp.matrixWorld);
      app.world.spawnTireSmoke(wp.x, wp.z, strength);
    }
  },
  airports: AIRPORTS, aircraft: AIRCRAFT,
  start: sel => startGame(sel),
  press: act,
  setView: mode => { view.setMode(mode); if (mode === 'chase') snapChase(); hud.setView(mode === 'chase' ? '외부 시점' : '기장 시점'); },
  menu: () => goMenu(true),
  /** 검증용: 메뉴 프리뷰에 특정 기체를 띄우고 각도/거리를 지정합니다. */
  showcase(id, opts = {}) {
    app.mode = 'menu';
    clearGame();
    document.body.classList.add('in-menu');
    menu.hide();
    app.selection.aircraftId = id;
    preview.radius = opts.radius || (AIRCRAFT_BY_ID[id]?.length > 60 ? 155 : 112);
    preview.height = opts.height || 32;
    buildPreview(id);
    preview.orbit.t = opts.angle ?? 0.9;
    menu.aircraftId = id;
    return preview.radius;
  },
  get preview() { return preview; },
  /** 검증용 오토랜딩: 기어/플랩을 내리고 활공각을 따라 착륙합니다. */
  autoland(maxSteps = 22000) {
    if (!app.sim) return 'no sim';
    const sim = app.sim;
    sim.eventsEnabled = false;
    sim.traffic = null;
    sim.state.gaStarted = false;
    sim.wind = { from: app.runwayEnd.heading, speed: 0, head: 0, cross: 0 };
    sim.state.windX = 0; sim.state.headwind = 0;
    sim.setGear(true); sim.setFlaps(3);
    const s0 = sim.state;
    s0.gear = 1; s0.gearTarget = 1; s0.flaps = 3; s0.flapTarget = 3;
    // 검증을 위해 안정적인 짧은 최종 접근(1.8km)에서 시작합니다.
    if (s0.z < -2000) {
      s0.z = -1800; s0.y = 94; s0.x = 0; s0.psi = 0; s0.ph = 0;
      s0.V = (app.spec.perf.vref + 14) / 1.944;
      s0.gam = -0.052; s0.th = 0.03; s0.thr = 0.35; s0.n1 = 0.35;
    }
    let i = 0;
    while (i++ < maxSteps && sim.phase !== 'stopped' && sim.phase !== 'over') {
      const st = sim.state;
      const Vt = (app.spec.perf.vref + 8) / 1.944;
      const glide = st.z < 0 ? -Math.atan2(st.y, -st.z) : -0.02;
      const targetGam = clamp(glide, -0.1, -0.02);
      const crab = -Math.atan2(st.windX || 0, Math.max(25, st.V));
      const targetPsi = clamp(-st.x * 0.0007 + crab, -0.2, 0.2);
      const e = targetPsi - st.psi;
      const input2 = {
        pitch: clamp((targetGam - st.gam) * 1.8 - st.th * 0.5, -0.5, 0.5),
        bank: clamp(e * 0.7 - st.ph * 0.45 - st.x * 0.0003, -0.3, 0.3),
        rudder: clamp(e * 0.4 - st.psi * 0.2, -0.3, 0.3),
        throttle: clamp(0.42 + (Vt - st.V) * 0.07, 0, 1),
        brake: false
      };
      if (st.y < 12 && st.z > -400) {
        input2.throttle = 0;
        input2.pitch = clamp((0.04 - st.th) * 4, -0.2, 0.5);
      }
      if (sim.phase === 'rollout') {
        input2.throttle = 0; input2.brake = true; input2.pitch = 0;
        sim.setSpoiler(true); if (!st.reverse) sim.setReverse(true);
      }
      sim.update(1 / 60, input2);
    }
    return { phase: sim.phase, score: sim.score, outcome: sim.outcome, steps: i, z: sim.state.z };
  },
  tow() { startTow(); },
  push() { startPush(); },
  takeoff() { beginTakeoff(); },
  takeoffAuto(maxSteps = 20000) {
    if (!app.sim) return 'no sim';
    const sim = app.sim;
    if (sim.phase !== 'takeoff') sim.beginTakeoff();
    let i = 0;
    while (i++ < maxSteps && sim.phase !== 'takeoffDone' && sim.phase !== 'over') {
      const s = sim.state;
      sim.update(1 / 60, {
        throttle: 1,
        pitch: s.V * 1.944 > app.spec.perf.vr - 4 ? 0.55 : 0,
        bank: 0, rudder: 0, brake: false
      });
      if (!s.onGround && s.y > 25) sim.setGear(false);
    }
    return { phase: sim.phase, y: Math.round(sim.state.y), V: Math.round(sim.state.V * 1.944), z: Math.round(sim.state.z) };
  }
};

boot();
