-- 74 / acx_tick 정리(cleanup) 블록의 bucket 모호성 오류 수정.
-- 71번 적용 후 매시 :10(개장 분)마다 cron acx_tick이
--   ERROR: column reference "bucket" is ambiguous (PL/pgSQL 변수 bucket vs acx_candles/acx_index/acx_activity.bucket)
-- 로 실패하여 개장 분의 tick 전체가 롤백되던 문제. 테이블 별칭(x_c/x_i/x_a)으로 컬럼을 한정한다.
-- 01~69번 SQL은 건드리지 않는다. 함수 정의만 교체.
BEGIN;
SELECT pg_advisory_xact_lock(691210,1);
CREATE OR REPLACE FUNCTION public.acx_tick() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE m public.acx_market%ROWTYPE; s record; a record; o record; ev record; n bigint; bucket bigint; day date; newref numeric; drift numeric; ep numeric; human_flow numeric; ai_flow numeric; noise numeric; moodv numeric; l bigint; h bigint; q bigint; sidev text; kindv text; px bigint; nactors int; trades int:=0; sym text; curtime timestamptz:=statement_timestamp(); maker uuid:=public._acx_maker(); old_tick bigint;
BEGIN
 IF NOT pg_try_advisory_xact_lock(691210,1) THEN RETURN '{"busy":true}'; END IF;
 PERFORM public._acx_roll(); SELECT * INTO m FROM public.acx_market WHERE id=1 FOR UPDATE; bucket:=public._acx_nowmin()/m.tick_minutes; old_tick:=m.last_tick;
 IF bucket<=old_tick THEN RETURN '{"duplicate":true}'; END IF;
 UPDATE public.acx_market SET last_tick=bucket WHERE id=1;
 day:=(curtime AT TIME ZONE 'Asia/Seoul')::date;
 IF EXISTS(SELECT 1 FROM public.acx_stocks WHERE internal AND perf_day IS DISTINCT FROM day) THEN PERFORM public._acx_performance(day); END IF;
 PERFORM public._acx_dividend();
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
END $$;;;

REVOKE ALL ON FUNCTION public.acx_tick() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.acx_tick() TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
