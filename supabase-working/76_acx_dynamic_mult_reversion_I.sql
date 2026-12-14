-- 76 / ACX 외부 연동 변동 가산치 + 5분 살살 평균회귀(가산치 복원).
-- 75번까지 적용된 DB에서 실행. 01~75번 파일은 건드리지 않는다.
--
-- 지금까지: 외부 시세가 변하면 ext_pending -> anchor 로 mult 배 만큼 밀어주기만 하고,
--   회원/AI 수요로 게임 주가가 움직인 뒤 원래 연동 목표가로 돌아오는 힘이 없었다.
-- 이번 추가:
--   1) 종목별 기준점(ext_base_game/ext_base_price)과 연동 목표가(ext_target)를 둔다.
--      목표가 = 기준 게임가 * (현재 외부가 / 기준 외부가) ^ 기본 가산치(mult)
--   2) 현재 가산치(ext_mult_eff) = 기본 가산치 * (현재가 / 목표가)
--      예: 기본 400%, 현재가가 목표가의 99.67% -> 398.7%
--   3) acx_ext_reversion(): 목표가와 anchor의 차이의 12%만큼(1회 최대 0.8%)만
--      anchor를 목표가 쪽으로 민다. 가격은 기존처럼 체결로만 바뀌고 완만하게 따라간다.
--   4) acx_tick 안에서 1,6,11..분마다 한 번 호출 — 외부 장이 닫혀 ext_price가 안 변해도
--      5분마다 돌고, 별도 크론과 같은 시각에 겹치지 않는다. (수동: public.acx_ext_reversion())
BEGIN;
SELECT pg_advisory_xact_lock(691210,1);

ALTER TABLE public.acx_stocks
 ADD COLUMN IF NOT EXISTS ext_base_game bigint,
 ADD COLUMN IF NOT EXISTS ext_base_price numeric,
 ADD COLUMN IF NOT EXISTS ext_target numeric,
 ADD COLUMN IF NOT EXISTS ext_mult_eff numeric,
 ADD COLUMN IF NOT EXISTS ext_dev_pct numeric,
 ADD COLUMN IF NOT EXISTS ext_rev_at timestamptz;

-- 기준점 초기화: 지금 시점의 게임가/외부시세를 기준 비율로 삼는다.
-- (상장 당시 값으로 되돌리면 인위적인 급등·급락이 생기므로 현재 상태에서 시작한다.)
UPDATE public.acx_stocks SET ext_base_game=price, ext_base_price=ext_price
 WHERE ext_code IS NOT NULL AND mult>0 AND ext_price IS NOT NULL AND ext_base_price IS NULL;

CREATE TABLE IF NOT EXISTS public.acx_ext_reversion_log(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 at timestamptz NOT NULL DEFAULT clock_timestamp(),
 symbol text NOT NULL REFERENCES public.acx_stocks(symbol),
 target numeric NOT NULL,
 price bigint NOT NULL,
 mult_base numeric NOT NULL,
 mult_eff numeric NOT NULL,
 dev_pct numeric NOT NULL,
 gap_pct numeric NOT NULL,
 step_pct numeric NOT NULL,
 anchor_before numeric NOT NULL,
 anchor_after numeric NOT NULL);
CREATE INDEX IF NOT EXISTS acx_ext_reversion_log_time ON public.acx_ext_reversion_log(at DESC,id DESC);
ALTER TABLE public.acx_ext_reversion_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.acx_ext_reversion_log FROM PUBLIC,anon,authenticated;

-- 연동 목표가. 기준점이 없거나 외부 시세가 없으면 NULL.
CREATE OR REPLACE FUNCTION public._acx_ext_target(p_symbol text) RETURNS numeric
LANGUAGE sql STABLE SET search_path=pg_catalog,public AS $$
 SELECT round(greatest(1,least(100000000000,s.ext_base_game::numeric*power(s.ext_price/s.ext_base_price,s.mult))),2)
 FROM public.acx_stocks s
 WHERE s.symbol=p_symbol AND s.ext_code IS NOT NULL AND s.mult>0
   AND s.ext_price IS NOT NULL AND s.ext_base_price IS NOT NULL AND s.ext_base_price>0 AND s.ext_base_game IS NOT NULL
$$;

-- 5분 살살 회귀. p_gain=괴리 중 1회에 반영할 비율, p_cap=1회 최대 변동(로그 비율), p_dry=모의 실행.
CREATE OR REPLACE FUNCTION public.acx_ext_reversion(p_gain numeric DEFAULT .12, p_cap numeric DEFAULT .008, p_dry boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE s record; tgt numeric; dev numeric; eff numeric; gap numeric; step numeric; na numeric; l bigint; h bigint; n int:=0; rows jsonb:='[]';
BEGIN
 PERFORM pg_advisory_xact_lock(691210,1); -- acx_tick과 같은 잠금. 겹치면 기다렸다가 실행한다.
 IF p_gain IS NULL OR p_gain<=0 OR p_gain>=1 OR p_cap IS NULL OR p_cap<=0 OR p_cap>.05 THEN RAISE EXCEPTION 'ACX_BAD_REVERSION'; END IF;
 FOR s IN SELECT * FROM public.acx_stocks WHERE ext_code IS NOT NULL AND mult>0 AND listed AND ext_price IS NOT NULL AND ext_base_price IS NOT NULL AND ext_base_price>0 AND ext_base_game IS NOT NULL LOOP
  tgt:=public._acx_ext_target(s.symbol); IF tgt IS NULL THEN CONTINUE; END IF;
  dev:=(s.price/tgt-1)*100;                                  -- 목표가 대비 현재가 괴리(%)
  eff:=least(40,greatest(0,s.mult*(s.price/tgt)));            -- 현재(변동) 가산치
  gap:=ln(tgt/greatest(1,s.anchor));                          -- 지금 기준가가 목표가보다 얼마나 떨어져 있는가
  step:=greatest(-p_cap,least(p_cap,gap*p_gain));             -- 살살: 괴리의 일부만, 1회 최대 캡
  IF abs(gap)<.00005 THEN step:=0; END IF;
  SELECT lo,hi INTO l,h FROM public._acx_bounds(s.symbol);
  na:=greatest(coalesce(l,1),least(coalesce(h,100000000000),s.anchor*exp(step)));
  IF NOT p_dry THEN
   UPDATE public.acx_stocks SET anchor=na,ext_target=tgt,ext_mult_eff=eff,ext_dev_pct=dev,ext_rev_at=clock_timestamp() WHERE symbol=s.symbol;
   INSERT INTO public.acx_ext_reversion_log(symbol,target,price,mult_base,mult_eff,dev_pct,gap_pct,step_pct,anchor_before,anchor_after)
    VALUES(s.symbol,tgt,s.price,s.mult,eff,dev,gap*100,step*100,s.anchor,na);
  END IF;
  rows:=rows||jsonb_build_object('symbol',s.symbol,'price',s.price,'target',tgt,'mult_base',s.mult,'mult_eff',eff,'dev_pct',round(dev,4),'gap_pct',round(gap*100,4),'step_pct',round(step*100,4),'anchor_before',round(s.anchor,4),'anchor_after',round(na,4));
  n:=n+1;
 END LOOP;
 IF NOT p_dry THEN DELETE FROM public.acx_ext_reversion_log WHERE at<clock_timestamp()-interval '7 days'; END IF;
 RETURN jsonb_build_object('ok',true,'applied',NOT p_dry,'stocks',n,'gain',p_gain,'cap',p_cap,'rows',rows);
END $$;

-- 외부 시세 첫 수신 때 기준점을 잡는다(연동을 나중에 붙인 종목 대응).
CREATE OR REPLACE FUNCTION public._acx_feed(p_symbol text,p_price numeric,p_observed timestamptz,p_source text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE s public.acx_stocks%ROWTYPE; BEGIN
 SELECT * INTO s FROM public.acx_stocks WHERE symbol=p_symbol FOR UPDATE;
 IF NOT FOUND OR s.ext_code IS NULL OR p_price IS NULL OR p_price<=0 OR p_observed IS NULL OR p_observed>clock_timestamp()+interval '5 minutes' OR length(p_source)>120 THEN RAISE EXCEPTION 'ACX_BAD_FEED'; END IF;
 IF s.ext_time IS NOT NULL AND p_observed<=s.ext_time THEN RETURN false; END IF;
 INSERT INTO public.acx_external_log VALUES(p_symbol,p_observed,p_price,p_source) ON CONFLICT DO NOTHING; IF NOT FOUND THEN RETURN false; END IF;
 UPDATE public.acx_stocks SET ext_pending=greatest(-1,least(1,ext_pending+CASE WHEN ext_price IS NULL THEN 0 ELSE ln(p_price/ext_price)*mult END)),ext_base_game=coalesce(ext_base_game,s.price),ext_base_price=coalesce(ext_base_price,p_price),ext_price=p_price,ext_time=p_observed,ext_source=p_source WHERE symbol=p_symbol; RETURN true;
END $$;

CREATE OR REPLACE FUNCTION public.acx_tick()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE m public.acx_market%ROWTYPE; s record; a record; o record; ev record; n bigint; bucket bigint; day date; newref numeric; drift numeric; ep numeric; human_flow numeric; ai_flow numeric; noise numeric; moodv numeric; l bigint; h bigint; q bigint; sidev text; kindv text; px bigint; nactors int; trades int:=0; sym text; curtime timestamptz:=statement_timestamp(); maker uuid:=public._acx_maker(); old_tick bigint;
BEGIN
 IF NOT pg_try_advisory_xact_lock(691210,1) THEN RETURN '{"busy":true}'; END IF;
 PERFORM public._acx_roll(); SELECT * INTO m FROM public.acx_market WHERE id=1 FOR UPDATE; bucket:=public._acx_nowmin()/m.tick_minutes; old_tick:=m.last_tick;
 IF bucket<=old_tick THEN RETURN '{"duplicate":true}'; END IF;
 UPDATE public.acx_market SET last_tick=bucket WHERE id=1;
 day:=(curtime AT TIME ZONE 'Asia/Seoul')::date;
 IF EXISTS(SELECT 1 FROM public.acx_stocks WHERE internal AND perf_day IS DISTINCT FROM day) THEN PERFORM public._acx_performance(day); END IF;
 PERFORM public._acx_dividend();
 IF mod(public._acx_nowmin(),5)=1 THEN PERFORM public.acx_ext_reversion(); END IF; -- 5분마다 가산치 살살 회귀(휴장 중에도)
 IF NOT public._acx_open() THEN RETURN '{"closed":true}'; END IF;
 -- 취소/개장 경계 및 예약 시장가 주문의 유효 가격 확인.
 FOR o IN SELECT id,symbol,price,kind,side FROM public.acx_orders WHERE state='queued' AND session_no<=public._acx_session() ORDER BY id LOOP
  SELECT lo,hi INTO l,h FROM public._acx_bounds(o.symbol);
  IF EXISTS(SELECT 1 FROM public.acx_stocks WHERE symbol=o.symbol AND (halted OR NOT listed)) OR (o.kind='limit' AND o.price NOT BETWEEN l AND h) THEN PERFORM public._acx_cancel(o.id);
  ELSE UPDATE public.acx_orders SET state='open',price=CASE WHEN o.kind='market' AND o.side='buy' THEN h WHEN o.kind='market' THEN l ELSE o.price END WHERE id=o.id; END IF;
 END LOOP;
 -- AI 주문은 매분 새로 판단. 회원 주문은 폐장 또는 취소 시까지 유지.
 FOR o IN SELECT ord.id FROM public.acx_orders ord JOIN public.acx_actors act ON act.id=ord.actor WHERE ord.state='open' AND act.kind<>'human' LOOP PERFORM public._acx_cancel(o.id); END LOOP;
 FOR ev IN SELECT * FROM public.acx_events WHERE enabled AND ((scheduled IS NOT NULL AND scheduled<=curtime) OR (mod(public._acx_nowmin()+540,m.cycle)=m.open_min AND scheduled IS NULL AND (last_run IS NULL OR last_run<=curtime-interval '24 hours') AND random()*100<chance)) LOOP PERFORM public._acx_event_start(ev.id); END LOOP;
 FOR s IN SELECT * FROM public.acx_stocks WHERE listed AND NOT halted LOOP
  SELECT lo,hi INTO l,h FROM public._acx_bounds(s.symbol);
  -- 최근 체결의 인간/AI 방향, 실적/외부 추세와 상관 난수로 시장조성 호가의 기준가격 형성.
  SELECT coalesce(sum(CASE WHEN ba.kind='human' AND sa.kind<>'human' THEN t.qty WHEN sa.kind='human' AND ba.kind<>'human' THEN -t.qty ELSE 0 END),0)::numeric,coalesce(sum(CASE WHEN ba.kind='ai' AND sa.kind<>'ai' THEN t.qty WHEN sa.kind='ai' AND ba.kind<>'ai' THEN -t.qty ELSE 0 END),0)::numeric INTO human_flow,ai_flow FROM public.acx_trades t JOIN public.acx_actors ba ON ba.id=t.buyer JOIN public.acx_actors sa ON sa.id=t.seller WHERE t.symbol=s.symbol AND t.created_at>=curtime-make_interval(mins=>m.tick_minutes);
  SELECT coalesce(sum(ln(greatest(.1,1+impact/100))/duration),0) INTO ep FROM public.acx_event_runs WHERE remaining>0 AND ('*'=ANY(targets) OR s.symbol=ANY(targets));
  drift:=CASE WHEN s.internal THEN ln(1+s.perf_effect/100)/(24.0*greatest(1,m.close_min-m.open_min)) ELSE s.ext_pending/5 END;
  noise:=sqrt(-2*ln(greatest(random(),.0000001)))*cos(2*pi()*random())*s.vol/100/sqrt(greatest(1,m.close_min-m.open_min));
  moodv:=s.mood*.90+noise*.06;
  newref:=s.anchor*exp(greatest(-.15,least(.15,.40*drift*m.tick_minutes + .25*tanh(ai_flow/200)*s.vol/500 + .25*tanh(human_flow/50)*s.vol/500 + .10*(noise*10 + moodv*10) + ep*m.tick_minutes)));
  newref:=greatest(l,least(h,newref)); -- 실적은 추세일 뿐, 가격은 실제 주문 체결로만 변경
  UPDATE public.acx_stocks SET anchor=newref,mood=moodv,ext_pending=ext_pending*.8 WHERE symbol=s.symbol;
  PERFORM public._acx_auto_order(maker,s.symbol,'buy','limit',greatest(l,round(newref*.996)::bigint),m.mm_size);
  PERFORM public._acx_auto_order(maker,s.symbol,'sell','limit',least(h,greatest(l,round(newref*1.004)::bigint)),m.mm_size);
  IF s.ipo_left>0 THEN PERFORM public._acx_auto_order(public._acx_issuer(s.symbol),s.symbol,'sell','limit',least(h,greatest(l,round(newref*1.01)::bigint)),least(s.ipo_left,m.mm_size)); END IF;
 END LOOP;
 nactors:=floor(m.ai_count*(m.ai_min+random()*(m.ai_max-m.ai_min))/100)::int;
 FOR a IN SELECT * FROM public.acx_actors WHERE kind='ai' AND active ORDER BY random() LIMIT nactors LOOP
  EXIT WHEN NOT public._acx_open();
  SELECT * INTO s FROM public.acx_stocks WHERE listed AND NOT halted ORDER BY random() LIMIT 1; IF NOT FOUND THEN EXIT; END IF;
  drift:=(s.anchor/s.price-1)*3;
  IF a.style='trend' THEN drift:=drift+(s.price::numeric/s.prev-1)*2; ELSIF a.style='value' THEN drift:=drift-(s.price::numeric/s.prev-1)*2; ELSIF a.style='fear' THEN drift:=drift+least(0,s.price::numeric/s.prev-1)*4; END IF;
  sidev:=CASE WHEN random()<greatest(.1,least(.9,.5+drift)) THEN 'buy' ELSE 'sell' END;
  IF sidev='sell' AND NOT EXISTS(SELECT 1 FROM public.acx_holdings WHERE actor=a.id AND symbol=s.symbol AND qty>locked) THEN sidev:='buy'; END IF;
  kindv:=CASE WHEN random()<CASE a.style WHEN 'scalp' THEN .65 WHEN 'long' THEN .15 ELSE .4 END THEN 'market' ELSE 'limit' END;
  q:=greatest(1,least(500,floor((a.initial_cash::numeric/s.price)*(.01+random()*.04))::bigint));
  px:=round(s.anchor*(1+(random()-.5)*.018))::bigint;
  n:=public._acx_auto_order(a.id,s.symbol,sidev,kindv,px,q);
  IF n IS NOT NULL THEN trades:=trades+public._acx_match(s.symbol,15); IF kindv='market' THEN PERFORM public._acx_cancel(n); END IF; END IF;
 END LOOP;
 FOR s IN SELECT * FROM public.acx_stocks WHERE listed AND NOT halted LOOP
  EXIT WHEN NOT public._acx_open(); trades:=trades+public._acx_match(s.symbol); END LOOP;
 FOR o IN SELECT id FROM public.acx_orders WHERE state='open' AND kind='market' LOOP PERFORM public._acx_cancel(o.id); END LOOP;
 UPDATE public.acx_event_runs SET remaining=greatest(0,remaining-m.tick_minutes) WHERE remaining>0;
 -- 거래가 없는 분은 직전 체결가로 0 거래량 캔들을 유지.
 FOR s IN SELECT symbol,price FROM public.acx_stocks WHERE listed LOOP PERFORM public._acx_candle(s.symbol,s.price,0,curtime); END LOOP;
 INSERT INTO public.acx_index(bucket,value) VALUES(date_trunc('minute',curtime),public._acx_index_value()) ON CONFLICT ON CONSTRAINT acx_index_pkey DO UPDATE SET value=excluded.value;
 IF mod(public._acx_nowmin(),60)=10 THEN DELETE FROM public.acx_candles x_c WHERE x_c.period=1 AND x_c.bucket<curtime-interval '30 days'; DELETE FROM public.acx_candles x_c WHERE x_c.period=5 AND x_c.bucket<curtime-interval '180 days'; DELETE FROM public.acx_index x_i WHERE x_i.bucket<curtime-interval '90 days'; DELETE FROM public.acx_activity x_a WHERE x_a.bucket<curtime-interval '90 days'; END IF;
 RETURN jsonb_build_object('ok',true,'trades',trades,'index',public._acx_index_value());
END $function$;

CREATE OR REPLACE FUNCTION public.acx_admin(p_token text, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v uuid:=public._acx_admin_check(p_token); s public.acx_stocks%ROWTYPE; m public.acx_market%ROWTYPE; sym text:=upper(p_data->>'symbol'); eid bigint; i int; q bigint; x bigint; y bigint; r record; oldindex numeric; p bigint; issuedv bigint; newname text; cashv bigint; aid uuid; n int; keys text[]; ratio numeric;
BEGIN
 PERFORM pg_advisory_xact_lock(691210,1); PERFORM public._acx_roll();
 IF p_action='read' THEN RETURN jsonb_build_object('market',(SELECT to_jsonb(mm) FROM public.acx_market mm WHERE mm.id=1),'stocks',(SELECT jsonb_agg(to_jsonb(ss) ORDER BY ss.symbol) FROM public.acx_stocks ss),'events',coalesce((SELECT jsonb_agg(to_jsonb(e) ORDER BY id DESC) FROM public.acx_events e),'[]'),'metrics',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY day DESC,metric) FROM (SELECT * FROM public.acx_metrics ORDER BY day DESC LIMIT 100) z),'[]'),'audit',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY id DESC) FROM (SELECT * FROM public.acx_audit ORDER BY id DESC LIMIT 50)z),'[]'),'trades',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY id DESC) FROM (SELECT t.*,b.label buyer_name,a.label seller_name FROM public.acx_trades t JOIN public.acx_actors b ON b.id=t.buyer JOIN public.acx_actors a ON a.id=t.seller ORDER BY t.id DESC LIMIT 100)z),'[]'),'orders',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY id DESC) FROM (SELECT o.*,a.label FROM public.acx_orders o JOIN public.acx_actors a ON a.id=o.actor ORDER BY o.id DESC LIMIT 100)z),'[]'),'ai',(SELECT jsonb_build_object('count',count(*),'active',count(*) FILTER(WHERE active),'cash',sum(cash)) FROM public.acx_actors WHERE kind='ai'),'maker_cash',(SELECT cash FROM public.acx_actors WHERE id=public._acx_maker()),'fees',(SELECT fees FROM public.acx_treasury WHERE id=1),'index',public._acx_index_value(),'feed',coalesce((SELECT jsonb_agg(to_jsonb(z)) FROM (SELECT * FROM public.acx_external_log ORDER BY observed_at DESC LIMIT 30)z),'[]'),'reversion',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY z.id DESC) FROM (SELECT id,at,symbol,target,price,mult_base,mult_eff,dev_pct,gap_pct,step_pct,anchor_before,anchor_after FROM public.acx_ext_reversion_log ORDER BY id DESC LIMIT 60)z),'[]')); END IF;
 SELECT * INTO s FROM public.acx_stocks WHERE symbol=sym; SELECT * INTO m FROM public.acx_market WHERE id=1;
 IF p_action='market' THEN
  IF p_data?'cycle' OR p_data?'open_min' OR p_data?'close_min' OR p_data?'limit_pct' OR p_data?'fee_ppm' OR p_data->>'force_mode'='closed' OR p_data->>'enabled'='false' THEN FOR r IN SELECT id FROM public.acx_orders WHERE state IN ('open','queued') LOOP PERFORM public._acx_cancel(r.id); END LOOP; END IF;
  UPDATE public.acx_market SET enabled=coalesce((p_data->>'enabled')::boolean,enabled),force_mode=coalesce(p_data->>'force_mode',force_mode),cycle=coalesce((p_data->>'cycle')::int,cycle),open_min=coalesce((p_data->>'open_min')::int,open_min),close_min=coalesce((p_data->>'close_min')::int,close_min),tick_minutes=coalesce((p_data->>'tick_minutes')::int,tick_minutes),fee_ppm=coalesce((p_data->>'fee_ppm')::int,fee_ppm),limit_pct=coalesce((p_data->>'limit_pct')::numeric,limit_pct),circuit_pct=coalesce((p_data->>'circuit_pct')::numeric,circuit_pct),circuit_minutes=coalesce((p_data->>'circuit_minutes')::int,circuit_minutes),ai_min=coalesce((p_data->>'ai_min')::int,ai_min),ai_max=coalesce((p_data->>'ai_max')::int,ai_max),mm_size=coalesce((p_data->>'mm_size')::int,mm_size),dividend_days=coalesce((p_data->>'dividend_days')::int,dividend_days),paused_until=CASE WHEN p_data->>'resume'='true' THEN NULL ELSE paused_until END,last_tick=CASE WHEN p_data?'tick_minutes' THEN -1 ELSE last_tick END WHERE id=1;
 ELSIF p_action='stock' THEN
  IF s.symbol IS NULL THEN RAISE EXCEPTION 'ACX_BAD_SYMBOL'; END IF;
  IF p_data->>'halted'='true' OR p_data?'price' THEN FOR r IN SELECT id FROM public.acx_orders WHERE symbol=sym AND state IN ('open','queued') LOOP PERFORM public._acx_cancel(r.id); END LOOP; END IF;
  IF p_data?'price' THEN p:=(p_data->>'price')::bigint; IF p NOT BETWEEN 1 AND 100000000000 THEN RAISE EXCEPTION 'ACX_BAD_PRICE'; END IF; END IF;
  IF p_data?'perf_weights' THEN IF jsonb_typeof(p_data->'perf_weights')<>'object' OR EXISTS(SELECT 1 FROM jsonb_each_text(p_data->'perf_weights') w WHERE w.key NOT IN ('login_users','login_minutes','bank_users','stock_users','bank_trades','updates','flight','bus','retro','retro_users','shop_sales','shop_buys','shop_users') OR w.value::numeric NOT BETWEEN 0 AND 100) THEN RAISE EXCEPTION 'ACX_BAD_METRIC'; END IF; END IF;
  UPDATE public.acx_stocks SET name=coalesce(p_data->>'name',name),sector=coalesce(p_data->>'sector',sector),description=coalesce(p_data->>'description',description),halted=coalesce((p_data->>'halted')::boolean,halted),vol=coalesce((p_data->>'vol')::numeric,vol),mult=coalesce((p_data->>'mult')::numeric,mult),div_pct=coalesce((p_data->>'div_pct')::numeric,div_pct),perf_pct=coalesce((p_data->>'perf_pct')::numeric,perf_pct),zero_pct=coalesce((p_data->>'zero_pct')::numeric,zero_pct),perf_cap=coalesce((p_data->>'perf_cap')::numeric,perf_cap),perf_weights=coalesce(p_data->'perf_weights',perf_weights),price=coalesce(p,price),prev=CASE WHEN p IS NOT NULL THEN p ELSE prev END,anchor=coalesce(p,anchor),ext_code=CASE WHEN p_data?'ext_code' THEN nullif(p_data->>'ext_code','') ELSE ext_code END WHERE symbol=sym;
  IF p IS NOT NULL THEN PERFORM public._acx_candle(sym,p,0); END IF;
 ELSIF p_action='ext_rebase' THEN
  IF s.symbol IS NULL OR s.ext_code IS NULL OR s.ext_price IS NULL THEN RAISE EXCEPTION 'ACX_BAD_SYMBOL'; END IF;
  UPDATE public.acx_stocks SET ext_base_game=price,ext_base_price=ext_price,ext_target=price::numeric,ext_mult_eff=mult,ext_dev_pct=0 WHERE symbol=sym;
 ELSIF p_action='ext_reversion' THEN
  RETURN public.acx_ext_reversion(coalesce((p_data->>'gain')::numeric,.12),coalesce((p_data->>'cap')::numeric,.008),coalesce((p_data->>'dry')::boolean,false));
 ELSIF p_action='event_save' THEN
  keys:=ARRAY(SELECT jsonb_array_elements_text(p_data->'targets')); IF cardinality(keys)=0 OR EXISTS(SELECT 1 FROM unnest(keys) k WHERE k<>'*' AND NOT EXISTS(SELECT 1 FROM public.acx_stocks WHERE symbol=k)) THEN RAISE EXCEPTION 'ACX_BAD_SYMBOL'; END IF;
  IF length(coalesce(p_data->>'title','')) NOT BETWEEN 1 AND 200 OR length(coalesce(p_data->>'body',''))>10000 THEN RAISE EXCEPTION 'ACX_BAD_EVENT'; END IF;
  IF p_data?'id' THEN UPDATE public.acx_events SET targets=keys,title=p_data->>'title',body=coalesce(p_data->>'body',''),impact=(p_data->>'impact')::numeric,chance=(p_data->>'chance')::numeric,duration=(p_data->>'duration')::int,enabled=coalesce((p_data->>'enabled')::boolean,true),scheduled=(p_data->>'scheduled')::timestamptz WHERE id=(p_data->>'id')::bigint; IF NOT FOUND THEN RAISE EXCEPTION 'ACX_EVENT_NOT_FOUND'; END IF;
  ELSE INSERT INTO public.acx_events(targets,title,body,impact,chance,duration,enabled,scheduled) VALUES(keys,p_data->>'title',coalesce(p_data->>'body',''),(p_data->>'impact')::numeric,(p_data->>'chance')::numeric,(p_data->>'duration')::int,coalesce((p_data->>'enabled')::boolean,true),(p_data->>'scheduled')::timestamptz); END IF;
 ELSIF p_action='event_run' THEN PERFORM public._acx_event_start((p_data->>'id')::bigint);
 ELSIF p_action='event_delete' THEN DELETE FROM public.acx_events WHERE id=(p_data->>'id')::bigint;
 ELSIF p_action='feed' THEN PERFORM public._acx_feed(sym,(p_data->>'price')::numeric,(p_data->>'observed_at')::timestamptz,'developer manual');
 ELSIF p_action='metric' THEN
  IF p_data->>'metric' NOT IN ('login_users','login_minutes','bank_users','stock_users','bank_trades','updates','flight','bus','retro','retro_users','shop_sales','shop_buys','shop_users') THEN RAISE EXCEPTION 'ACX_BAD_METRIC'; END IF;
  INSERT INTO public.acx_metrics VALUES((p_data->>'day')::date,p_data->>'metric',(p_data->>'value')::numeric,true) ON CONFLICT(day,metric) DO UPDATE SET value=excluded.value,manual=true;
  UPDATE public.acx_stocks SET perf_day=NULL WHERE internal;
 ELSIF p_action='ai' THEN
  n:=coalesce((p_data->>'count')::int,m.ai_count); IF n IS NULL OR n NOT BETWEEN 0 AND 1000 THEN RAISE EXCEPTION 'ACX_BAD_AI'; END IF;
  FOR i IN 1..n LOOP aid:=md5('acx-ai:'||i)::uuid; cashv:=coalesce((p_data->>'new_cash_silver')::bigint,100000); IF cashv NOT BETWEEN 0 AND 30000000 THEN RAISE EXCEPTION 'ACX_BAD_AI'; END IF;
   INSERT INTO public.acx_actors(id,kind,label,cash,initial_cash,style) VALUES(aid,'ai','AI-'||lpad(i::text,3,'0'),cashv,cashv,coalesce(p_data->>'style','normal')) ON CONFLICT(id) DO UPDATE SET active=true;
  END LOOP;
  UPDATE public.acx_actors SET active=false WHERE kind='ai' AND substring(label from 4)::int>n;
  IF p_data?'actor' THEN UPDATE public.acx_actors SET style=coalesce(p_data->>'style',style),active=coalesce((p_data->>'active')::boolean,active) WHERE kind='ai' AND id=(p_data->>'actor')::uuid; END IF;
  UPDATE public.acx_market SET ai_count=n WHERE id=1;
 ELSIF p_action='fund' THEN
  aid:=CASE WHEN sym IS NULL OR sym='' THEN public._acx_maker() ELSE public._acx_issuer(sym) END; cashv:=(p_data->>'silver')::bigint;
  IF cashv NOT BETWEEN 0 AND 1000000000 THEN RAISE EXCEPTION 'ACX_BAD_FUND'; END IF; UPDATE public.acx_actors SET cash=cash+cashv WHERE id=aid AND kind IN ('issuer','maker'); IF NOT FOUND THEN RAISE EXCEPTION 'ACX_BAD_SYMBOL'; END IF;
 ELSIF p_action='list' THEN
  p:=(p_data->>'price')::bigint; issuedv:=(p_data->>'issued')::bigint; newname:=p_data->>'name'; IF p NOT BETWEEN 1 AND 1000000000 OR issuedv NOT BETWEEN 1 AND 1000000000 OR length(newname) NOT BETWEEN 1 AND 80 THEN RAISE EXCEPTION 'ACX_BAD_LIST'; END IF;
  oldindex:=public._acx_index_value(); INSERT INTO public.acx_stocks(symbol,name,price,prev,anchor,issued,vol,ipo_left,sector,div_pct,ext_code,mult) VALUES(sym,newname,p,p,p,issuedv,coalesce((p_data->>'vol')::numeric,4),issuedv*5/100,coalesce(p_data->>'sector',''),coalesce((p_data->>'div_pct')::numeric,0),nullif(p_data->>'ext_code',''),coalesce((p_data->>'mult')::numeric,0));
  aid:=public._acx_issuer(sym); INSERT INTO public.acx_actors(id,kind,label) VALUES(aid,'issuer',newname||' 발행사'); INSERT INTO public.acx_holdings(actor,symbol,qty) VALUES(aid,sym,issuedv-issuedv*30/100); INSERT INTO public.acx_holdings(actor,symbol,qty,cost) VALUES(public._acx_maker(),sym,issuedv*30/100,p::numeric*(issuedv*30/100));
  UPDATE public.acx_market SET index_divisor=greatest(.000001,(SELECT sum(price::numeric*issued) FROM public.acx_stocks WHERE listed)/greatest(oldindex,1)) WHERE id=1;
 ELSIF p_action IN ('split','issue','delist') THEN
  IF s.symbol IS NULL OR NOT s.listed THEN RAISE EXCEPTION 'ACX_BAD_SYMBOL'; END IF;
  oldindex:=public._acx_index_value(); FOR r IN SELECT id FROM public.acx_orders WHERE symbol=sym AND state IN ('open','queued') LOOP PERFORM public._acx_cancel(r.id); END LOOP;
  IF p_action='split' THEN
   x:=(p_data->>'numerator')::bigint;y:=(p_data->>'denominator')::bigint; IF x NOT BETWEEN 1 AND 100 OR y NOT BETWEEN 1 AND 100 OR s.price::numeric*y/x<1 OR EXISTS(SELECT 1 FROM public.acx_holdings WHERE symbol=sym AND mod(qty*x,y)<>0) OR mod(s.issued*x,y)<>0 THEN RAISE EXCEPTION 'ACX_SPLIT_FRACTION'; END IF;
   UPDATE public.acx_holdings SET qty=qty*x/y WHERE symbol=sym;
   UPDATE public.acx_stocks SET issued=issued*x/y,ipo_left=ipo_left*x/y,price=greatest(1,round(price::numeric*y/x)::bigint),prev=greatest(1,round(prev::numeric*y/x)::bigint),anchor=greatest(1,anchor*y/x) WHERE symbol=sym;
  ELSIF p_action='issue' THEN q:=(p_data->>'qty')::bigint; IF q NOT BETWEEN 1 AND 1000000000 THEN RAISE EXCEPTION 'ACX_BAD_ORDER'; END IF; UPDATE public.acx_stocks SET issued=issued+q WHERE symbol=sym; UPDATE public.acx_holdings SET qty=qty+q WHERE actor=public._acx_issuer(sym) AND symbol=sym;
  ELSE
   p:=(p_data->>'price')::bigint; IF p IS NULL OR p<0 OR NOT s.halted OR NOT EXISTS(SELECT 1 FROM public.acx_event_runs WHERE sym=ANY(targets) AND title LIKE '%상장폐지%' AND started<clock_timestamp()-interval '1 hour') THEN RAISE EXCEPTION 'ACX_DELIST_NOTICE_REQUIRED'; END IF;
   aid:=public._acx_issuer(sym); SELECT coalesce(sum(qty*p),0) INTO cashv FROM public.acx_holdings WHERE symbol=sym AND actor<>aid; IF public._acx_wallet(aid)<cashv THEN RAISE EXCEPTION 'ACX_NO_FUNDS'; END IF;
   FOR r IN SELECT * FROM public.acx_holdings WHERE symbol=sym AND actor<>aid AND qty>0 LOOP PERFORM public._acx_delta(aid,-r.qty*p,'stock_liquidation',sym); PERFORM public._acx_delta(r.actor,r.qty*p,'stock_liquidation',sym); UPDATE public.acx_holdings SET realized=realized+r.qty*p-cost,qty=0,locked=0,cost=0 WHERE actor=r.actor AND symbol=sym; END LOOP;
   UPDATE public.acx_stocks SET listed=false,halted=true,clearing_price=p WHERE symbol=sym; UPDATE public.acx_holdings SET qty=s.issued WHERE actor=aid AND symbol=sym;
  END IF;
  UPDATE public.acx_market SET index_divisor=greatest(.000001,coalesce((SELECT sum(price::numeric*issued) FROM public.acx_stocks WHERE listed),0)/greatest(oldindex,1)) WHERE id=1;
 ELSE RAISE EXCEPTION 'ACX_BAD_ACTION'; END IF;
 INSERT INTO public.acx_audit(actor,action,data) VALUES(v,p_action,p_data); RETURN '{"ok":true}';
END $function$;

CREATE OR REPLACE FUNCTION public.acx_view(p_token text, p_symbol text DEFAULT 'HSEX'::text, p_period integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v uuid:=public._gemu_bank_user(p_token); m public.acx_market%ROWTYPE; funds bigint; own jsonb; book jsonb; ch jsonb; st jsonb; n jsonb; selected jsonb;
BEGIN
 IF p_period NOT IN (1,5,60,1440,10080) THEN RAISE EXCEPTION 'ACX_BAD_PERIOD'; END IF;
 PERFORM pg_advisory_xact_lock(691210,1); PERFORM public._acx_roll(); PERFORM public._acx_register(v); funds:=public._acx_wallet(v); SELECT * INTO m FROM public.acx_market WHERE id=1;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.symbol),'[]') INTO st FROM (SELECT s.symbol,s.name,s.sector,s.description,s.price,s.prev,s.issued,s.div_pct,s.halted,s.listed,s.mult,s.ext_code,s.ext_target,s.ext_mult_eff,s.ext_dev_pct,s.ext_rev_at,b.lo,b.hi,coalesce((SELECT sum(qty) FROM public.acx_trades WHERE symbol=s.symbol AND created_at>=to_timestamp(floor(extract(epoch FROM statement_timestamp())/3600)*3600)),0) volume,EXISTS(SELECT 1 FROM public.acx_watch WHERE actor=v AND symbol=s.symbol) watched FROM public.acx_stocks s CROSS JOIN LATERAL public._acx_bounds(s.symbol) b WHERE s.listed OR EXISTS(SELECT 1 FROM public.acx_holdings WHERE actor=v AND symbol=s.symbol AND qty>0)) x;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.bucket),'[]') INTO ch FROM (SELECT * FROM public.acx_candles WHERE symbol=p_symbol AND period=p_period ORDER BY bucket DESC LIMIT 240) x;
 SELECT jsonb_build_object('buy',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.price DESC) FROM (SELECT price,sum(remaining) qty FROM public.acx_orders WHERE symbol=p_symbol AND side='buy' AND state='open' GROUP BY price ORDER BY price DESC LIMIT 10)x),'[]'),'sell',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.price) FROM (SELECT price,sum(remaining) qty FROM public.acx_orders WHERE symbol=p_symbol AND side='sell' AND state='open' GROUP BY price ORDER BY price LIMIT 10)x),'[]')) INTO book;
 SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') INTO own FROM (SELECT h.symbol,s.name,h.qty,h.locked,h.cost,h.realized,s.price,h.qty*s.price AS value FROM public.acx_holdings h JOIN public.acx_stocks s USING(symbol) WHERE h.actor=v AND (h.qty>0 OR h.realized<>0) ORDER BY h.symbol)x;
 RETURN jsonb_build_object('ok',true,'open',public._acx_open(),'market',to_jsonb(m)-'index_divisor','now',clock_timestamp(),'index',public._acx_index_value(),'stocks',st,'cash',funds,'reserved',coalesce((SELECT sum(reserved) FROM public.acx_orders WHERE actor=v AND state IN ('open','queued')),0),'holdings',own,'candles',ch,'book',book,
 'orders',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id DESC) FROM (SELECT * FROM public.acx_orders WHERE actor=v ORDER BY id DESC LIMIT 100)x),'[]'),
 'trades',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id DESC) FROM (SELECT t.id,t.symbol,t.price,t.qty,t.buy_fee,t.sell_fee,t.created_at,CASE WHEN buyer=v THEN 'buy' ELSE 'sell' END AS side FROM public.acx_trades t WHERE buyer=v OR seller=v ORDER BY id DESC LIMIT 100)x),'[]'),
 'news',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.started DESC) FROM (SELECT id,targets,title,body,started FROM public.acx_event_runs ORDER BY started DESC LIMIT 100)x),'[]'),
 'dividends',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.period_at DESC) FROM (SELECT symbol,paid,period_at FROM public.acx_dividends WHERE actor=v ORDER BY period_at DESC LIMIT 100)x),'[]'),
 'index_history',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.bucket) FROM (SELECT * FROM public.acx_index ORDER BY bucket DESC LIMIT 120)x),'[]'));
END $function$;

REVOKE ALL ON FUNCTION public._acx_feed(text,numeric,timestamptz,text),public._acx_ext_target(text),public.acx_ext_reversion(numeric,numeric,boolean),public.acx_tick() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public._acx_feed(text,numeric,timestamptz,text),public.acx_ext_reversion(numeric,numeric,boolean),public.acx_tick() TO service_role;
GRANT EXECUTE ON FUNCTION public.acx_view(text,text,int),public.acx_admin(text,text,jsonb) TO anon,authenticated;

-- 이전 판에서 만든 5분 크론이 있으면 지운다(회귀는 acx_tick 안에서 5분마다 실행).
DO $$ DECLARE jid bigint; BEGIN
 SELECT jobid INTO jid FROM cron.job WHERE jobname='acx-ext-reversion';
 IF jid IS NOT NULL THEN PERFORM cron.unschedule(jid); END IF;
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
