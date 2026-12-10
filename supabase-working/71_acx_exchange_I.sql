-- 71 / ACX 증권시장. 70 적용 이후 신규 실행. 외부 시세 없이도 운영 가능.
BEGIN;
SELECT pg_advisory_xact_lock(691210,1);
DO $$ BEGIN IF to_regclass('public.acx_silver_migration') IS NULL THEN RAISE EXCEPTION '70번 먼저 실행'; END IF; IF to_regclass('public.acx_market') IS NOT NULL THEN RAISE EXCEPTION '71번 이미 적용됨'; END IF; END $$;
CREATE TABLE public.acx_market(id int PRIMARY KEY CHECK(id=1),enabled boolean NOT NULL DEFAULT true,force_mode text NOT NULL DEFAULT 'auto' CHECK(force_mode IN ('auto','open','closed')),cycle int NOT NULL DEFAULT 60 CHECK(cycle BETWEEN 10 AND 1440),open_min int NOT NULL DEFAULT 10,close_min int NOT NULL DEFAULT 60,tick_minutes int NOT NULL DEFAULT 1 CHECK(tick_minutes BETWEEN 1 AND 60),fee_ppm int NOT NULL DEFAULT 1000 CHECK(fee_ppm BETWEEN 0 AND 100000),limit_pct numeric NOT NULL DEFAULT 30 CHECK(limit_pct BETWEEN 1 AND 90),circuit_pct numeric NOT NULL DEFAULT 10 CHECK(circuit_pct BETWEEN 1 AND 90),circuit_minutes int NOT NULL DEFAULT 5 CHECK(circuit_minutes BETWEEN 1 AND 60),circuit_used boolean NOT NULL DEFAULT false,paused_until timestamptz,session_no bigint NOT NULL DEFAULT -1,last_tick bigint NOT NULL DEFAULT -1,index_divisor numeric NOT NULL DEFAULT 3444000,index_prev numeric NOT NULL DEFAULT 1000,ai_min int NOT NULL DEFAULT 5,ai_max int NOT NULL DEFAULT 15,ai_count int NOT NULL DEFAULT 500,mm_size int NOT NULL DEFAULT 150,dividend_days int NOT NULL DEFAULT 7,dividend_next timestamptz NOT NULL DEFAULT ((date_trunc('week',now() AT TIME ZONE 'Asia/Seoul')+interval '7 days') AT TIME ZONE 'Asia/Seoul'),CHECK(open_min>=0 AND close_min>open_min AND close_min<=cycle),CHECK(ai_min BETWEEN 0 AND 100 AND ai_max BETWEEN ai_min AND 100),CHECK(ai_count BETWEEN 0 AND 1000),CHECK(mm_size BETWEEN 1 AND 10000),CHECK(dividend_days BETWEEN 1 AND 365));
INSERT INTO public.acx_market(id) VALUES(1);
CREATE TABLE public.acx_stocks(symbol text PRIMARY KEY CHECK(symbol~'^[A-Z0-9]{1,12}$'),name text NOT NULL,sector text NOT NULL DEFAULT '',description text NOT NULL DEFAULT '',listed boolean NOT NULL DEFAULT true,halted boolean NOT NULL DEFAULT false,issued bigint NOT NULL CHECK(issued>0),price bigint NOT NULL CHECK(price BETWEEN 1 AND 100000000000),prev bigint NOT NULL CHECK(prev BETWEEN 1 AND 100000000000),anchor numeric NOT NULL CHECK(anchor>0),vol numeric NOT NULL CHECK(vol BETWEEN 0 AND 100),mult numeric NOT NULL DEFAULT 0 CHECK(mult BETWEEN 0 AND 20),div_pct numeric NOT NULL DEFAULT 0 CHECK(div_pct BETWEEN 0 AND 100),ext_code text,internal boolean NOT NULL DEFAULT false,perf_pct numeric NOT NULL DEFAULT 50 CHECK(perf_pct BETWEEN 0 AND 1000),zero_pct numeric NOT NULL DEFAULT 10 CHECK(zero_pct BETWEEN 0 AND 1000),perf_cap numeric NOT NULL DEFAULT 50 CHECK(perf_cap BETWEEN 0 AND 95),perf_effect numeric NOT NULL DEFAULT 0,perf_day date,perf_weights jsonb NOT NULL DEFAULT '{}',mood numeric NOT NULL DEFAULT 0,ext_pending numeric NOT NULL DEFAULT 0,ext_price numeric,ext_time timestamptz,ext_source text,clearing_price bigint,created_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.acx_stocks(symbol,name,sector,issued,price,prev,anchor,vol,mult,div_pct,ext_code,internal,perf_weights) VALUES
('HSEX','육망성전자','전자·반도체',100000,10000,10000,10000,8,4,.5,'005930',false,'{}'),
('SKTC','선경기술','반도체',80000,8500,8500,8500,6,3,.3,'000660',false,'{}'),
('CLHD','클래식 홀딩스','지주회사',100000,5000,5000,5000,2,0,1.5,NULL,true,'{"login_users":70,"login_minutes":30}'),
('ADLT','어덜트','기술',90000,7000,7000,7000,4,2,.5,'AAPL',false,'{}'),
('ACBK','아케이드 은행','금융',150000,3000,3000,3000,4,0,2,NULL,true,'{"bank_users":30,"stock_users":30,"bank_trades":25,"updates":15}'),
('DWRT','대우로템','운송',60000,1500,1500,1500,5,0,.8,NULL,true,'{"flight":50,"bus":50}'),
('DOOR','Door','레트로',100000,300,300,300,6,0,0,NULL,true,'{"retro":60,"retro_users":40}'),
('OWRT','구세계유통','유통',80000,800,800,800,3.5,0,1.2,NULL,true,'{"shop_sales":50,"shop_buys":30,"shop_users":20}');
CREATE TABLE public.acx_actors(id uuid PRIMARY KEY,kind text NOT NULL CHECK(kind IN ('human','ai','maker','issuer')),label text NOT NULL,cash bigint NOT NULL DEFAULT 0 CHECK(cash>=0),style text NOT NULL DEFAULT 'normal',fee_carry int NOT NULL DEFAULT 0 CHECK(fee_carry BETWEEN 0 AND 999999),active boolean NOT NULL DEFAULT true,initial_cash bigint NOT NULL DEFAULT 0);
CREATE TABLE public.acx_holdings(actor uuid REFERENCES public.acx_actors(id),symbol text REFERENCES public.acx_stocks(symbol),qty bigint NOT NULL CHECK(qty>=0),locked bigint NOT NULL DEFAULT 0 CHECK(locked>=0 AND locked<=qty),cost numeric NOT NULL DEFAULT 0 CHECK(cost>=0),realized numeric NOT NULL DEFAULT 0,PRIMARY KEY(actor,symbol));
CREATE TABLE public.acx_orders(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,actor uuid NOT NULL REFERENCES public.acx_actors(id),symbol text NOT NULL REFERENCES public.acx_stocks(symbol),side text NOT NULL CHECK(side IN ('buy','sell')),kind text NOT NULL CHECK(kind IN ('market','limit')),price bigint NOT NULL CHECK(price>0),qty bigint NOT NULL CHECK(qty>0),remaining bigint NOT NULL CHECK(remaining>=0 AND remaining<=qty),reserved bigint NOT NULL DEFAULT 0 CHECK(reserved>=0),state text NOT NULL CHECK(state IN ('open','queued','filled','cancelled')),session_no bigint NOT NULL,fee_ppm int NOT NULL,request_id uuid NOT NULL,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),UNIQUE(actor,request_id));
CREATE INDEX acx_book_idx ON public.acx_orders(symbol,side,state,price,id) WHERE state='open';
CREATE INDEX acx_actor_order_idx ON public.acx_orders(actor,id DESC);
CREATE TABLE public.acx_trades(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,symbol text NOT NULL REFERENCES public.acx_stocks(symbol),buy_order bigint REFERENCES public.acx_orders(id),sell_order bigint REFERENCES public.acx_orders(id),buyer uuid NOT NULL,seller uuid NOT NULL,price bigint NOT NULL,qty bigint NOT NULL,buy_fee bigint NOT NULL,sell_fee bigint NOT NULL,created_at timestamptz NOT NULL DEFAULT clock_timestamp());
CREATE INDEX acx_trades_symbol_time ON public.acx_trades(symbol,created_at DESC,id DESC);
CREATE TABLE public.acx_candles(symbol text NOT NULL,period int NOT NULL,bucket timestamptz NOT NULL,o bigint NOT NULL,h bigint NOT NULL,l bigint NOT NULL,c bigint NOT NULL,volume bigint NOT NULL DEFAULT 0,PRIMARY KEY(symbol,period,bucket));
CREATE TABLE public.acx_index(bucket timestamptz PRIMARY KEY,value numeric NOT NULL);
CREATE TABLE public.acx_watch(actor uuid REFERENCES public.acx_actors(id),symbol text REFERENCES public.acx_stocks(symbol),PRIMARY KEY(actor,symbol));
CREATE TABLE public.acx_events(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,targets text[] NOT NULL,title text NOT NULL,body text NOT NULL,impact numeric NOT NULL CHECK(impact BETWEEN -90 AND 90),chance numeric NOT NULL CHECK(chance BETWEEN 0 AND 100),duration int NOT NULL CHECK(duration BETWEEN 1 AND 1440),enabled boolean NOT NULL DEFAULT true,scheduled timestamptz,last_run timestamptz,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.acx_event_runs(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,event_id bigint REFERENCES public.acx_events(id) ON DELETE SET NULL,targets text[] NOT NULL,title text NOT NULL,body text NOT NULL,impact numeric NOT NULL,duration int NOT NULL,remaining int NOT NULL,started timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.acx_audit(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,actor uuid,action text NOT NULL,data jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.acx_external_log(symbol text REFERENCES public.acx_stocks(symbol),observed_at timestamptz,price numeric NOT NULL,source text NOT NULL,PRIMARY KEY(symbol,observed_at));
CREATE TABLE public.acx_activity(profile_id uuid REFERENCES public.game_profiles(id) ON DELETE CASCADE,kind text NOT NULL,bucket timestamptz NOT NULL,PRIMARY KEY(profile_id,kind,bucket));
CREATE INDEX acx_activity_time ON public.acx_activity(bucket,kind);
CREATE TABLE public.acx_metrics(day date,metric text,value numeric NOT NULL CHECK(value>=0),manual boolean NOT NULL DEFAULT false,PRIMARY KEY(day,metric));
CREATE TABLE public.acx_dividends(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,actor uuid NOT NULL,symbol text NOT NULL,paid bigint NOT NULL,period_at timestamptz NOT NULL,UNIQUE(actor,symbol,period_at));
CREATE TABLE public.acx_dividend_carry(actor uuid NOT NULL,symbol text NOT NULL,rem numeric NOT NULL DEFAULT 0,PRIMARY KEY(actor,symbol));
CREATE TABLE public.acx_treasury(id int PRIMARY KEY CHECK(id=1),fees bigint NOT NULL DEFAULT 0);
INSERT INTO public.acx_treasury VALUES(1,0);
-- 고정 UUID: 시장조성자, 종목별 발행사. 실제 계정과 분리.
CREATE FUNCTION public._acx_maker() RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT '00000000-0000-4000-8000-00000000ac01'::uuid $$;
CREATE FUNCTION public._acx_issuer(p_symbol text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5('acx-issuer:'||p_symbol)::uuid $$;
INSERT INTO public.acx_actors(id,kind,label,cash,initial_cash) VALUES(public._acx_maker(),'maker','ACX 시장조성자',300000000,300000000);
INSERT INTO public.acx_actors(id,kind,label,cash,initial_cash) SELECT public._acx_issuer(symbol),'issuer',name||' 발행사',ceil(price*issued*div_pct/100*4)::bigint,ceil(price*issued*div_pct/100*4)::bigint FROM public.acx_stocks;
INSERT INTO public.acx_holdings(actor,symbol,qty,cost) SELECT public._acx_maker(),symbol,issued*30/100,price::numeric*(issued*30/100) FROM public.acx_stocks;
INSERT INTO public.acx_holdings(actor,symbol,qty,cost) SELECT public._acx_issuer(symbol),symbol,issued-issued*30/100,0 FROM public.acx_stocks;
-- AI 초기 자산 범위 안에서 일부 주식 배분. 남는 15%는 발행사 보유.
DO $$ DECLARE i int; idv uuid; budget bigint; q bigint; s record; used bigint; st text; BEGIN
 FOR i IN 1..500 LOOP
  idv:=md5('acx-ai:'||i)::uuid;
  budget:=1000*floor(CASE WHEN i<=250 THEN 10+random()*91 WHEN i<=400 THEN 100+random()*401 WHEN i<=475 THEN 500+random()*1501 WHEN i<=495 THEN 2000+random()*8001 ELSE 10000+random()*20001 END)::bigint;
  st:=CASE WHEN i<=175 THEN 'normal' WHEN i<=275 THEN 'scalp' WHEN i<=350 THEN 'long' WHEN i<=400 THEN 'value' WHEN i<=450 THEN 'trend' WHEN i<=475 THEN 'fear' ELSE 'aggressive' END;
  INSERT INTO public.acx_actors(id,kind,label,cash,style,initial_cash) VALUES(idv,'ai','AI-'||lpad(i::text,3,'0'),budget,st,budget);
  used:=0;
  FOR s IN SELECT * FROM public.acx_stocks ORDER BY random() LIMIT 3 LOOP
   SELECT least(floor(budget*.35/3/s.price)::bigint,greatest(0,h.qty-s.issued*55/100)) INTO q FROM public.acx_holdings h WHERE h.actor=public._acx_issuer(s.symbol) AND h.symbol=s.symbol;
   IF q>0 THEN UPDATE public.acx_holdings SET qty=qty-q WHERE actor=public._acx_issuer(s.symbol) AND symbol=s.symbol; INSERT INTO public.acx_holdings(actor,symbol,qty,cost) VALUES(idv,s.symbol,q,q*s.price); used:=used+q*s.price; END IF;
  END LOOP;
  UPDATE public.acx_actors SET cash=budget-used WHERE id=idv;
 END LOOP;
END $$;
CREATE FUNCTION public._acx_nowmin() RETURNS bigint LANGUAGE sql STABLE AS $$ SELECT floor(extract(epoch FROM statement_timestamp())/60)::bigint $$;
CREATE FUNCTION public._acx_session() RETURNS bigint LANGUAGE sql STABLE AS $$ SELECT (public._acx_nowmin()+540)/cycle FROM public.acx_market WHERE id=1 $$;
CREATE FUNCTION public._acx_open() RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT enabled AND force_mode<>'closed' AND (paused_until IS NULL OR paused_until<=statement_timestamp()) AND (force_mode='open' OR mod(public._acx_nowmin()+540,cycle)>=open_min AND mod(public._acx_nowmin()+540,cycle)<close_min) FROM public.acx_market WHERE id=1 $$;
CREATE FUNCTION public._acx_index_value() RETURNS numeric LANGUAGE sql STABLE AS $$ SELECT coalesce(sum(s.price::numeric*s.issued),0)/m.index_divisor FROM public.acx_market m LEFT JOIN public.acx_stocks s ON s.listed WHERE m.id=1 GROUP BY m.index_divisor $$;
CREATE FUNCTION public._acx_register(p_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ BEGIN
 INSERT INTO public.acx_actors(id,kind,label) SELECT id,'human',nickname FROM public.game_profiles WHERE id=p_id ON CONFLICT(id) DO UPDATE SET label=excluded.label WHERE acx_actors.kind='human';
 IF NOT EXISTS(SELECT 1 FROM public.acx_actors WHERE id=p_id AND kind='human') THEN RAISE EXCEPTION 'ACX_AUTH'; END IF;
END $$;
CREATE FUNCTION public._acx_wallet(p_id uuid) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE k text; v bigint; BEGIN
 SELECT kind,cash INTO k,v FROM public.acx_actors WHERE id=p_id FOR UPDATE;
 IF k='human' THEN PERFORM 1 FROM public.game_profiles WHERE id=p_id FOR UPDATE; PERFORM public._gemu_bank_settle(p_id,(clock_timestamp() AT TIME ZONE 'Asia/Seoul')::date); SELECT (balance*1000)::bigint INTO v FROM public.game_bank_accounts WHERE profile_id=p_id; END IF;
 RETURN coalesce(v,0);
END $$;
CREATE FUNCTION public._acx_delta(p_id uuid,p_delta bigint,p_kind text,p_symbol text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE k text; v bigint; b numeric; BEGIN
 IF p_delta=0 THEN RETURN; END IF; v:=public._acx_wallet(p_id); IF v+p_delta<0 THEN RAISE EXCEPTION 'ACX_NO_FUNDS'; END IF;
 SELECT kind INTO k FROM public.acx_actors WHERE id=p_id;
 IF k='human' THEN UPDATE public.game_bank_accounts SET balance=balance+p_delta/1000.0 WHERE profile_id=p_id RETURNING balance INTO b; INSERT INTO public.game_bank_ledger(profile_id,kind,amount,balance_after,counterparty) VALUES(p_id,p_kind,p_delta/1000.0,b,p_symbol);
 ELSE UPDATE public.acx_actors SET cash=cash+p_delta WHERE id=p_id; END IF;
END $$;
CREATE FUNCTION public._acx_cancel(p_order bigint) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE o public.acx_orders%ROWTYPE; BEGIN
 SELECT * INTO o FROM public.acx_orders WHERE id=p_order FOR UPDATE; IF NOT FOUND OR o.state NOT IN ('open','queued') THEN RETURN; END IF;
 IF o.side='buy' THEN PERFORM public._acx_delta(o.actor,o.reserved,'stock_refund',o.symbol); ELSE UPDATE public.acx_holdings SET locked=locked-o.remaining WHERE actor=o.actor AND symbol=o.symbol; END IF;
 UPDATE public.acx_orders SET state='cancelled',reserved=0 WHERE id=o.id;
END $$;
CREATE FUNCTION public._acx_roll() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE m public.acx_market%ROWTYPE; n bigint; o record; BEGIN
 SELECT * INTO m FROM public.acx_market WHERE id=1 FOR UPDATE; n:=public._acx_session();
 UPDATE public.acx_orders ord SET state='cancelled',reserved=0 WHERE state IN ('open','queued') AND EXISTS(SELECT 1 FROM public.acx_actors act WHERE act.id=ord.actor AND act.kind='human' AND NOT EXISTS(SELECT 1 FROM public.game_profiles gp WHERE gp.id=act.id));
 UPDATE public.acx_holdings hh SET locked=0 WHERE EXISTS(SELECT 1 FROM public.acx_actors act WHERE act.id=hh.actor AND act.kind='human' AND NOT EXISTS(SELECT 1 FROM public.game_profiles gp WHERE gp.id=act.id));
 IF m.session_no<>n THEN
 FOR o IN SELECT id FROM public.acx_orders WHERE state IN ('open','queued') AND session_no<n LOOP PERFORM public._acx_cancel(o.id); END LOOP;
 UPDATE public.acx_stocks SET prev=price WHERE true; UPDATE public.acx_market SET session_no=n,index_prev=public._acx_index_value(),circuit_used=false,paused_until=NULL WHERE id=1;
 END IF;
 IF m.force_mode<>'open' AND mod(public._acx_nowmin()+540,m.cycle)>=m.close_min THEN FOR o IN SELECT id FROM public.acx_orders WHERE state='open' LOOP PERFORM public._acx_cancel(o.id); END LOOP; END IF;
END $$;
CREATE FUNCTION public._acx_bounds(p_symbol text) RETURNS TABLE(lo bigint,hi bigint) LANGUAGE sql STABLE AS $$ SELECT greatest(1,ceil(s.prev*(1-m.limit_pct/100))::bigint),least(100000000000,greatest(1,floor(s.prev*(1+m.limit_pct/100))::bigint)) FROM public.acx_stocks s CROSS JOIN public.acx_market m WHERE s.symbol=p_symbol AND m.id=1 $$;
CREATE FUNCTION public._acx_place(p_actor uuid,p_symbol text,p_side text,p_kind text,p_price bigint,p_qty bigint,p_request uuid,p_queue boolean DEFAULT false) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE s public.acx_stocks%ROWTYPE; m public.acx_market%ROWTYPE; l bigint; h bigint; lim bigint; funds bigint; reserve bigint:=0; n bigint; held bigint; prev_order public.acx_orders%ROWTYPE; sess bigint;
BEGIN
 SELECT * INTO prev_order FROM public.acx_orders WHERE actor=p_actor AND request_id=p_request; IF FOUND THEN IF prev_order.symbol<>p_symbol OR prev_order.side<>p_side OR prev_order.kind<>p_kind OR prev_order.qty<>p_qty OR (p_kind='limit' AND prev_order.price<>p_price) THEN RAISE EXCEPTION 'ACX_REQUEST_MISMATCH'; END IF; RETURN prev_order.id; END IF;
 SELECT * INTO s FROM public.acx_stocks WHERE symbol=p_symbol; SELECT * INTO m FROM public.acx_market WHERE id=1;
 IF NOT FOUND OR s.symbol IS NULL OR NOT s.listed OR s.halted OR NOT m.enabled OR m.force_mode='closed' THEN RAISE EXCEPTION 'ACX_HALTED'; END IF;
 IF p_side IS NULL OR p_kind IS NULL OR p_side NOT IN ('buy','sell') OR p_kind NOT IN ('market','limit') OR p_qty IS NULL OR p_qty NOT BETWEEN 1 AND 10000 OR p_request IS NULL THEN RAISE EXCEPTION 'ACX_BAD_ORDER'; END IF;
 IF NOT p_queue AND NOT public._acx_open() THEN RAISE EXCEPTION 'ACX_CLOSED'; END IF;
 SELECT lo,hi INTO l,h FROM public._acx_bounds(p_symbol); lim:=CASE WHEN p_kind='market' AND p_side='buy' THEN h WHEN p_kind='market' THEN l ELSE p_price END;
 IF lim IS NULL OR lim NOT BETWEEN l AND h THEN RAISE EXCEPTION 'ACX_PRICE_LIMIT'; END IF;
 IF (SELECT count(*) FROM public.acx_orders WHERE actor=p_actor AND state IN ('open','queued'))>=30 AND (SELECT kind FROM public.acx_actors WHERE id=p_actor)='human' THEN RAISE EXCEPTION 'ACX_ORDER_LIMIT'; END IF;
 IF p_side='buy' THEN
  funds:=public._acx_wallet(p_actor); reserve:=lim*p_qty+ceil(lim::numeric*p_qty*m.fee_ppm/1000000)::bigint;
  IF p_kind='market' THEN reserve:=least(reserve,funds); END IF;
  IF reserve<=0 OR reserve>funds THEN RAISE EXCEPTION 'ACX_NO_FUNDS'; END IF;
  PERFORM public._acx_delta(p_actor,-reserve,'stock_reserve',p_symbol);
 ELSE SELECT qty-locked INTO held FROM public.acx_holdings WHERE actor=p_actor AND symbol=p_symbol; IF coalesce(held,0)<p_qty THEN RAISE EXCEPTION 'ACX_NO_SHARES'; END IF;
 UPDATE public.acx_holdings SET locked=locked+p_qty WHERE actor=p_actor AND symbol=p_symbol; END IF;
 sess:=public._acx_session(); IF p_queue AND mod(public._acx_nowmin()+540,m.cycle)>=m.close_min THEN sess:=sess+1; END IF;
 INSERT INTO public.acx_orders(actor,symbol,side,kind,price,qty,remaining,reserved,state,session_no,fee_ppm,request_id) VALUES(p_actor,p_symbol,p_side,p_kind,lim,p_qty,p_qty,reserve,CASE WHEN p_queue THEN 'queued' ELSE 'open' END,sess,m.fee_ppm,p_request) RETURNING id INTO n; RETURN n;
END $$;
CREATE FUNCTION public._acx_fee(p_actor uuid,p_gross bigint,p_ppm int) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE u numeric; fee bigint; BEGIN
 SELECT p_gross::numeric*p_ppm+fee_carry INTO u FROM public.acx_actors WHERE id=p_actor FOR UPDATE; fee:=trunc(u/1000000)::bigint; UPDATE public.acx_actors SET fee_carry=mod(u,1000000)::int WHERE id=p_actor; RETURN fee;
END $$;
CREATE FUNCTION public._acx_candle(p_symbol text,p_price bigint,p_qty bigint,p_time timestamptz DEFAULT clock_timestamp()) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE n int; b timestamptz; BEGIN
 FOREACH n IN ARRAY ARRAY[1,5,60,1440,10080] LOOP
 b:=CASE WHEN n=10080 THEN date_trunc('week',p_time AT TIME ZONE 'Asia/Seoul') AT TIME ZONE 'Asia/Seoul' WHEN n=1440 THEN date_trunc('day',p_time AT TIME ZONE 'Asia/Seoul') AT TIME ZONE 'Asia/Seoul' ELSE to_timestamp(floor(extract(epoch FROM p_time)/(n*60))*(n*60)) END;
 INSERT INTO public.acx_candles VALUES(p_symbol,n,b,p_price,p_price,p_price,p_price,p_qty) ON CONFLICT(symbol,period,bucket) DO UPDATE SET h=greatest(acx_candles.h,excluded.h),l=least(acx_candles.l,excluded.l),c=excluded.c,volume=acx_candles.volume+excluded.volume;
 END LOOP;
END $$;
CREATE FUNCTION public._acx_match(p_symbol text,p_max int DEFAULT 80) RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE b public.acx_orders%ROWTYPE; a public.acx_orders%ROWTYPE; pair record; q bigint; px bigint; gross bigint; bf bigint; sf bigint; carry int; soldcost numeric; n int:=0; l bigint; h bigint; mm uuid:=public._acx_maker();
BEGIN
 IF NOT public._acx_open() OR EXISTS(SELECT 1 FROM public.acx_stocks WHERE symbol=p_symbol AND (halted OR NOT listed)) THEN RETURN 0; END IF;
 SELECT lo,hi INTO l,h FROM public._acx_bounds(p_symbol);
 FOR i IN 1..p_max LOOP
  SELECT x.id AS bid,y.id AS ask INTO pair FROM public.acx_orders x JOIN LATERAL(SELECT z.id,z.price FROM public.acx_orders z WHERE z.symbol=p_symbol AND z.side='sell' AND z.state='open' AND z.actor<>x.actor AND z.price<=x.price ORDER BY z.price,z.id LIMIT 1)y ON true WHERE x.symbol=p_symbol AND x.side='buy' AND x.state='open' ORDER BY x.price DESC,x.id LIMIT 1;
  IF NOT FOUND THEN EXIT; END IF; SELECT * INTO b FROM public.acx_orders WHERE id=pair.bid FOR UPDATE; SELECT * INTO a FROM public.acx_orders WHERE id=pair.ask FOR UPDATE;
  px:=CASE WHEN b.id<a.id THEN b.price ELSE a.price END;
  -- 시장가 주문의 보호가격은 실제 체결가로 사용하지 않는다.
  IF b.kind='market' AND a.kind='limit' THEN px:=a.price; ELSIF a.kind='market' AND b.kind='limit' THEN px:=b.price; ELSIF a.kind='market' AND b.kind='market' THEN SELECT price INTO px FROM public.acx_stocks WHERE symbol=p_symbol; END IF;
  IF px NOT BETWEEN l AND h THEN IF b.price>h OR b.price<l THEN PERFORM public._acx_cancel(b.id); ELSE PERFORM public._acx_cancel(a.id); END IF; CONTINUE; END IF;
  q:=least(b.remaining,a.remaining); SELECT fee_carry INTO carry FROM public.acx_actors WHERE id=b.actor;
  q:=least(q,floor((b.reserved::numeric*1000000+999999-carry)/(px::numeric*(1000000+b.fee_ppm)))::bigint);
  IF q<=0 THEN PERFORM public._acx_cancel(b.id); CONTINUE; END IF;
  gross:=px*q; bf:=public._acx_fee(b.actor,gross,b.fee_ppm); sf:=public._acx_fee(a.actor,gross,a.fee_ppm);
  UPDATE public.acx_treasury SET fees=fees+bf+sf WHERE id=1;
  SELECT cost*q/qty INTO soldcost FROM public.acx_holdings WHERE actor=a.actor AND symbol=p_symbol;
  UPDATE public.acx_holdings SET qty=qty-q,locked=locked-q,cost=greatest(0,cost-soldcost),realized=realized+gross-sf-soldcost WHERE actor=a.actor AND symbol=p_symbol;
  INSERT INTO public.acx_holdings(actor,symbol,qty,cost) VALUES(b.actor,p_symbol,q,gross+bf) ON CONFLICT(actor,symbol) DO UPDATE SET qty=acx_holdings.qty+excluded.qty,cost=acx_holdings.cost+excluded.cost;
  PERFORM public._acx_delta(a.actor,gross-sf,'stock_sale',p_symbol);
  UPDATE public.acx_orders SET remaining=remaining-q,reserved=reserved-gross-bf WHERE id=b.id RETURNING * INTO b;
  UPDATE public.acx_orders SET remaining=remaining-q WHERE id=a.id RETURNING * INTO a;
  IF b.remaining=0 THEN PERFORM public._acx_delta(b.actor,b.reserved,'stock_refund',p_symbol); UPDATE public.acx_orders SET state='filled',reserved=0 WHERE id=b.id; END IF;
  IF a.remaining=0 THEN UPDATE public.acx_orders SET state='filled' WHERE id=a.id; END IF;
  INSERT INTO public.acx_trades(symbol,buy_order,sell_order,buyer,seller,price,qty,buy_fee,sell_fee) VALUES(p_symbol,b.id,a.id,b.actor,a.actor,px,q,bf,sf);
  UPDATE public.acx_stocks SET price=px WHERE symbol=p_symbol; PERFORM public._acx_candle(p_symbol,px,q); n:=n+1;
  UPDATE public.acx_market SET paused_until=clock_timestamp()+make_interval(mins=>circuit_minutes),circuit_used=true WHERE id=1 AND NOT circuit_used AND public._acx_index_value()<=index_prev*(1-circuit_pct/100);
  IF NOT public._acx_open() THEN EXIT; END IF;
 END LOOP; RETURN n;
END $$;
CREATE FUNCTION public.acx_order(p_token text,p_symbol text,p_side text,p_kind text,p_price bigint,p_qty bigint,p_request uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE v uuid:=public._gemu_bank_user(p_token); n bigint; queued boolean; o public.acx_orders%ROWTYPE; BEGIN
 PERFORM pg_advisory_xact_lock(691210,1); PERFORM public._acx_roll(); PERFORM public._acx_register(v);
 queued:=NOT public._acx_open(); n:=public._acx_place(v,p_symbol,p_side,p_kind,p_price,p_qty,p_request,queued);
 IF NOT queued THEN PERFORM public._acx_match(p_symbol); IF p_kind='market' THEN PERFORM public._acx_cancel(n); END IF; END IF;
 SELECT * INTO o FROM public.acx_orders WHERE id=n; RETURN to_jsonb(o);
END $$;
CREATE FUNCTION public.acx_cancel(p_token text,p_order bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE v uuid:=public._gemu_bank_user(p_token); BEGIN PERFORM pg_advisory_xact_lock(691210,1); IF NOT EXISTS(SELECT 1 FROM public.acx_orders WHERE id=p_order AND actor=v) THEN RAISE EXCEPTION 'ACX_AUTH'; END IF; PERFORM public._acx_cancel(p_order); RETURN '{"ok":true}'; END $$;
ALTER TABLE public.acx_stocks ADD COLUMN ipo_left bigint NOT NULL DEFAULT 0 CHECK(ipo_left>=0);
UPDATE public.acx_stocks SET ipo_left=issued*5/100 WHERE true;
-- 발행사의 초기 공개매수 물량에 한해 실제 체결 수량 감소.
CREATE FUNCTION public._acx_ipo_fill() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ BEGIN
 IF NEW.seller=public._acx_issuer(NEW.symbol) THEN UPDATE public.acx_stocks SET ipo_left=greatest(0,ipo_left-NEW.qty) WHERE symbol=NEW.symbol; END IF; RETURN NEW;
END $$;
CREATE TRIGGER acx_ipo_fill AFTER INSERT ON public.acx_trades FOR EACH ROW EXECUTE FUNCTION public._acx_ipo_fill();
CREATE FUNCTION public.acx_activity_ping(p_token text,p_kind text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE v uuid:=public._gemu_bank_user(p_token); BEGIN
 IF p_kind NOT IN ('login','bank','stock','shop','bus') THEN RAISE EXCEPTION 'ACX_BAD_METRIC'; END IF;
 INSERT INTO public.acx_activity VALUES(v,p_kind,to_timestamp(floor(extract(epoch FROM clock_timestamp())/300)*300)) ON CONFLICT DO NOTHING;
 IF p_kind<>'login' THEN INSERT INTO public.acx_activity VALUES(v,'login',to_timestamp(floor(extract(epoch FROM clock_timestamp())/300)*300)) ON CONFLICT DO NOTHING; END IF;
 RETURN '{"ok":true}';
END $$;
CREATE FUNCTION public._acx_collect(p_day date) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE a timestamptz:=p_day::timestamp AT TIME ZONE 'Asia/Seoul'; b timestamptz:=(p_day+1)::timestamp AT TIME ZONE 'Asia/Seoul'; v numeric; k text;
BEGIN
 -- 활동 지표는 인증된 5분 버킷 단위로 중복 차단. 전일/전전일 수집이 실제로 시작된 후에만 계산.
 IF p_day < (SELECT (done_at AT TIME ZONE 'Asia/Seoul')::date FROM public.acx_silver_migration LIMIT 1) THEN RETURN; END IF;
 FOR k IN SELECT unnest(ARRAY['login_users','login_minutes','bank_users','stock_users','bank_trades','updates','flight','bus','retro','retro_users','shop_sales','shop_buys','shop_users']) LOOP
  v:=NULL;
  CASE k
   WHEN 'login_users' THEN SELECT count(DISTINCT profile_id) INTO v FROM public.acx_activity WHERE kind='login' AND bucket>=a AND bucket<b;
   WHEN 'login_minutes' THEN SELECT count(*)*5 INTO v FROM public.acx_activity WHERE kind='login' AND bucket>=a AND bucket<b;
   WHEN 'bank_users' THEN SELECT count(DISTINCT profile_id) INTO v FROM public.acx_activity WHERE kind='bank' AND bucket>=a AND bucket<b;
   WHEN 'stock_users' THEN SELECT count(DISTINCT profile_id) INTO v FROM public.acx_activity WHERE kind='stock' AND bucket>=a AND bucket<b;
   WHEN 'bank_trades' THEN SELECT count(*) INTO v FROM public.game_bank_ledger WHERE kind IN ('deposit','withdraw','send') AND created_at>=a AND created_at<b;
   WHEN 'updates' THEN IF to_regclass('public.arcade_update_logs_20261209') IS NOT NULL THEN EXECUTE 'SELECT count(*) FROM public.arcade_update_logs_20261209 WHERE release_date=$1' INTO v USING p_day; END IF;
   WHEN 'flight' THEN IF to_regclass('public.landing3d_reward_claims') IS NOT NULL THEN EXECUTE 'SELECT count(*) FROM public.landing3d_reward_claims WHERE created_at>=$1 AND created_at<$2' INTO v USING a,b; END IF;
   WHEN 'bus' THEN SELECT count(*) INTO v FROM public.acx_activity WHERE kind='bus' AND bucket>=a AND bucket<b;
   WHEN 'retro' THEN IF to_regclass('public.game_xp_claims_20261108') IS NOT NULL THEN EXECUTE 'SELECT count(DISTINCT (profile_id,game,match_id)) FROM public.game_xp_claims_20261108 WHERE game IN (''pong'',''pacman'',''tetris'',''rummikub'') AND created_at>=$1 AND created_at<$2' INTO v USING a,b; END IF;
   WHEN 'retro_users' THEN IF to_regclass('public.game_xp_claims_20261108') IS NOT NULL THEN EXECUTE 'SELECT count(DISTINCT profile_id) FROM public.game_xp_claims_20261108 WHERE game IN (''pong'',''pacman'',''tetris'',''rummikub'') AND created_at>=$1 AND created_at<$2' INTO v USING a,b; END IF;
   WHEN 'shop_sales' THEN SELECT coalesce(sum(-amount),0) INTO v FROM public.coin_transactions WHERE amount<0 AND (reason LIKE '%구매%' OR reason LIKE 'chess_skin:%' OR reason LIKE 'card_skin:%' OR reason LIKE 'aircraft:%') AND reason NOT LIKE '카지노 %' AND created_at>=a AND created_at<b;
   WHEN 'shop_buys' THEN SELECT count(*) INTO v FROM public.coin_transactions WHERE amount<0 AND (reason LIKE '%구매%' OR reason LIKE 'chess_skin:%' OR reason LIKE 'card_skin:%' OR reason LIKE 'aircraft:%') AND reason NOT LIKE '카지노 %' AND created_at>=a AND created_at<b;
   WHEN 'shop_users' THEN SELECT count(DISTINCT profile_id) INTO v FROM public.acx_activity WHERE kind='shop' AND bucket>=a AND bucket<b;
  END CASE;
  IF v IS NOT NULL THEN INSERT INTO public.acx_metrics(day,metric,value) VALUES(p_day,k,v) ON CONFLICT(day,metric) DO UPDATE SET value=excluded.value WHERE NOT acx_metrics.manual; END IF;
 END LOOP;
END $$;
CREATE FUNCTION public._acx_performance(p_day date) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE s record; w record; a numeric; b numeric; e numeric; total numeric; weights numeric; BEGIN
 PERFORM public._acx_collect(p_day-2); PERFORM public._acx_collect(p_day-1);
 FOR s IN SELECT * FROM public.acx_stocks WHERE internal AND perf_day IS DISTINCT FROM p_day LOOP
  total:=0; weights:=0;
  FOR w IN SELECT key,(value::text)::numeric AS weight FROM jsonb_each(s.perf_weights) LOOP
   SELECT value INTO a FROM public.acx_metrics WHERE day=p_day-2 AND metric=w.key; SELECT value INTO b FROM public.acx_metrics WHERE day=p_day-1 AND metric=w.key;
   IF a IS NULL OR b IS NULL THEN CONTINUE; END IF;
   e:=CASE WHEN a=0 OR b=0 THEN (b-a)*s.zero_pct ELSE (b-a)/a*s.perf_pct END;
   total:=total+greatest(-s.perf_cap,least(s.perf_cap,e))*w.weight; weights:=weights+w.weight;
  END LOOP;
  UPDATE public.acx_stocks SET perf_effect=CASE WHEN weights>0 THEN greatest(-s.perf_cap,least(s.perf_cap,total/weights)) ELSE 0 END,perf_day=p_day WHERE symbol=s.symbol;
 END LOOP;
END $$;
CREATE FUNCTION public._acx_event_start(p_id bigint) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE e public.acx_events%ROWTYPE; BEGIN
 SELECT * INTO e FROM public.acx_events WHERE id=p_id FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'ACX_EVENT_NOT_FOUND'; END IF;
 INSERT INTO public.acx_event_runs(event_id,targets,title,body,impact,duration,remaining) VALUES(e.id,e.targets,e.title,e.body,e.impact,e.duration,e.duration);
 UPDATE public.acx_events SET last_run=clock_timestamp(),scheduled=NULL WHERE id=e.id;
END $$;
CREATE FUNCTION public._acx_feed(p_symbol text,p_price numeric,p_observed timestamptz,p_source text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE s public.acx_stocks%ROWTYPE; BEGIN
 SELECT * INTO s FROM public.acx_stocks WHERE symbol=p_symbol FOR UPDATE;
 IF NOT FOUND OR s.ext_code IS NULL OR p_price IS NULL OR p_price<=0 OR p_observed IS NULL OR p_observed>clock_timestamp()+interval '5 minutes' OR length(p_source)>120 THEN RAISE EXCEPTION 'ACX_BAD_FEED'; END IF;
 IF s.ext_time IS NOT NULL AND p_observed<=s.ext_time THEN RETURN false; END IF;
 INSERT INTO public.acx_external_log VALUES(p_symbol,p_observed,p_price,p_source) ON CONFLICT DO NOTHING; IF NOT FOUND THEN RETURN false; END IF;
 UPDATE public.acx_stocks SET ext_pending=greatest(-1,least(1,ext_pending+CASE WHEN ext_price IS NULL THEN 0 ELSE ln(p_price/ext_price)*mult END)),ext_price=p_price,ext_time=p_observed,ext_source=p_source WHERE symbol=p_symbol; RETURN true;
END $$;
CREATE FUNCTION public.acx_feed_service(p_symbol text,p_price numeric,p_observed timestamptz,p_source text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ BEGIN PERFORM pg_advisory_xact_lock(691210,1); RETURN public._acx_feed(p_symbol,p_price,p_observed,p_source); END $$;
-- 배당은 준비금 한도 내 비례 지급. 예약 주문에 잠긴 주식도 보유분에 포함.
CREATE FUNCTION public._acx_dividend() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE m public.acx_market%ROWTYPE; s record; h record; budget bigint; total numeric; ratio numeric; due numeric; pay bigint; carry numeric; issuer uuid; BEGIN
 SELECT * INTO m FROM public.acx_market WHERE id=1 FOR UPDATE; IF statement_timestamp()<m.dividend_next THEN RETURN; END IF;
 FOR s IN SELECT * FROM public.acx_stocks WHERE listed AND div_pct>0 LOOP
  issuer:=public._acx_issuer(s.symbol); budget:=public._acx_wallet(issuer);
  SELECT coalesce(sum(qty*s.price*s.div_pct/100),0) INTO total FROM public.acx_holdings WHERE symbol=s.symbol AND actor<>issuer AND qty>0 AND EXISTS(SELECT 1 FROM public.acx_actors ac WHERE ac.id=actor AND (ac.kind<>'human' OR EXISTS(SELECT 1 FROM public.game_profiles gp WHERE gp.id=ac.id)));
  IF total<=0 OR budget<=0 THEN CONTINUE; END IF; ratio:=least(1,budget/total);
  FOR h IN SELECT * FROM public.acx_holdings WHERE symbol=s.symbol AND actor<>issuer AND qty>0 AND EXISTS(SELECT 1 FROM public.acx_actors ac WHERE ac.id=actor AND (ac.kind<>'human' OR EXISTS(SELECT 1 FROM public.game_profiles gp WHERE gp.id=ac.id))) ORDER BY actor LOOP
   SELECT rem INTO carry FROM public.acx_dividend_carry WHERE actor=h.actor AND symbol=s.symbol; due:=h.qty*s.price*s.div_pct/100*ratio+coalesce(carry,0); pay:=least(budget,trunc(due)::bigint);
   INSERT INTO public.acx_dividend_carry VALUES(h.actor,s.symbol,due-trunc(due)) ON CONFLICT(actor,symbol) DO UPDATE SET rem=excluded.rem;
   IF pay>0 THEN INSERT INTO public.acx_dividends(actor,symbol,paid,period_at) VALUES(h.actor,s.symbol,pay,m.dividend_next) ON CONFLICT DO NOTHING; IF FOUND THEN PERFORM public._acx_delta(issuer,-pay,'stock_dividend',s.symbol); PERFORM public._acx_delta(h.actor,pay,'stock_dividend',s.symbol); budget:=budget-pay; END IF; END IF;
  END LOOP;
 END LOOP;
 -- 장애로 여러 주를 놓친 경우 당시 보유량을 추정 지급하지 않는다.
 UPDATE public.acx_market SET dividend_next=m.dividend_next+make_interval(days=>m.dividend_days*(1+floor(extract(epoch FROM (statement_timestamp()-m.dividend_next))/(86400*m.dividend_days))::int)) WHERE id=1;
END $$;
CREATE FUNCTION public._acx_auto_order(p_actor uuid,p_symbol text,p_side text,p_kind text,p_price bigint,p_qty bigint) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE n bigint; maxq bigint; f bigint; l bigint; h bigint; BEGIN
 SELECT lo,hi INTO l,h FROM public._acx_bounds(p_symbol); p_price:=greatest(l,least(h,p_price));
 IF p_side='sell' THEN SELECT qty-locked INTO maxq FROM public.acx_holdings WHERE actor=p_actor AND symbol=p_symbol;
 ELSE f:=public._acx_wallet(p_actor); maxq:=floor(f::numeric/(CASE WHEN p_kind='market' THEN h ELSE p_price END*1.11))::bigint; END IF;
 p_qty:=least(p_qty,coalesce(maxq,0),10000); IF p_qty<=0 THEN RETURN NULL; END IF;
 n:=public._acx_place(p_actor,p_symbol,p_side,p_kind,p_price,p_qty,gen_random_uuid(),false); RETURN n;
EXCEPTION WHEN raise_exception THEN RETURN NULL;
END $$;
CREATE FUNCTION public.acx_tick() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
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
END $$;
CREATE FUNCTION public.acx_view(p_token text,p_symbol text DEFAULT 'HSEX',p_period int DEFAULT 1) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE v uuid:=public._gemu_bank_user(p_token); m public.acx_market%ROWTYPE; funds bigint; own jsonb; book jsonb; ch jsonb; st jsonb; n jsonb; selected jsonb;
BEGIN
 IF p_period NOT IN (1,5,60,1440,10080) THEN RAISE EXCEPTION 'ACX_BAD_PERIOD'; END IF;
 PERFORM pg_advisory_xact_lock(691210,1); PERFORM public._acx_roll(); PERFORM public._acx_register(v); funds:=public._acx_wallet(v); SELECT * INTO m FROM public.acx_market WHERE id=1;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.symbol),'[]') INTO st FROM (SELECT s.symbol,s.name,s.sector,s.description,s.price,s.prev,s.issued,s.div_pct,s.halted,s.listed,b.lo,b.hi,coalesce((SELECT sum(qty) FROM public.acx_trades WHERE symbol=s.symbol AND created_at>=to_timestamp(floor(extract(epoch FROM statement_timestamp())/3600)*3600)),0) volume,EXISTS(SELECT 1 FROM public.acx_watch WHERE actor=v AND symbol=s.symbol) watched FROM public.acx_stocks s CROSS JOIN LATERAL public._acx_bounds(s.symbol) b WHERE s.listed OR EXISTS(SELECT 1 FROM public.acx_holdings WHERE actor=v AND symbol=s.symbol AND qty>0)) x;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.bucket),'[]') INTO ch FROM (SELECT * FROM public.acx_candles WHERE symbol=p_symbol AND period=p_period ORDER BY bucket DESC LIMIT 240) x;
 SELECT jsonb_build_object('buy',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.price DESC) FROM (SELECT price,sum(remaining) qty FROM public.acx_orders WHERE symbol=p_symbol AND side='buy' AND state='open' GROUP BY price ORDER BY price DESC LIMIT 10)x),'[]'),'sell',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.price) FROM (SELECT price,sum(remaining) qty FROM public.acx_orders WHERE symbol=p_symbol AND side='sell' AND state='open' GROUP BY price ORDER BY price LIMIT 10)x),'[]')) INTO book;
 SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') INTO own FROM (SELECT h.symbol,s.name,h.qty,h.locked,h.cost,h.realized,s.price,h.qty*s.price AS value FROM public.acx_holdings h JOIN public.acx_stocks s USING(symbol) WHERE h.actor=v AND (h.qty>0 OR h.realized<>0) ORDER BY h.symbol)x;
 RETURN jsonb_build_object('ok',true,'open',public._acx_open(),'market',to_jsonb(m)-'index_divisor','now',clock_timestamp(),'index',public._acx_index_value(),'stocks',st,'cash',funds,'reserved',coalesce((SELECT sum(reserved) FROM public.acx_orders WHERE actor=v AND state IN ('open','queued')),0),'holdings',own,'candles',ch,'book',book,
 'orders',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id DESC) FROM (SELECT * FROM public.acx_orders WHERE actor=v ORDER BY id DESC LIMIT 100)x),'[]'),
 'trades',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id DESC) FROM (SELECT t.id,t.symbol,t.price,t.qty,t.buy_fee,t.sell_fee,t.created_at,CASE WHEN buyer=v THEN 'buy' ELSE 'sell' END AS side FROM public.acx_trades t WHERE buyer=v OR seller=v ORDER BY id DESC LIMIT 100)x),'[]'),
 'news',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.started DESC) FROM (SELECT id,targets,title,body,started FROM public.acx_event_runs ORDER BY started DESC LIMIT 100)x),'[]'),
 'dividends',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.period_at DESC) FROM (SELECT symbol,paid,period_at FROM public.acx_dividends WHERE actor=v ORDER BY period_at DESC LIMIT 100)x),'[]'),
 'index_history',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.bucket) FROM (SELECT * FROM public.acx_index ORDER BY bucket DESC LIMIT 120)x),'[]'));
END $$;
CREATE FUNCTION public.acx_watch_set(p_token text,p_symbol text,p_enabled boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE v uuid:=public._gemu_bank_user(p_token); BEGIN PERFORM pg_advisory_xact_lock(691210,1); PERFORM public._acx_register(v); IF p_enabled THEN INSERT INTO public.acx_watch VALUES(v,p_symbol) ON CONFLICT DO NOTHING; ELSE DELETE FROM public.acx_watch WHERE actor=v AND symbol=p_symbol; END IF; RETURN '{"ok":true}'; END $$;
CREATE FUNCTION public._acx_admin_check(p_token text) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$ DECLARE v uuid:=public._gemu_bank_user(p_token); BEGIN IF NOT EXISTS(SELECT 1 FROM public.game_profiles WHERE id=v AND is_developer IS TRUE) THEN RAISE EXCEPTION 'ACX_DEV_ONLY'; END IF; RETURN v; END $$;
CREATE FUNCTION public.acx_admin(p_token text,p_action text,p_data jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE v uuid:=public._acx_admin_check(p_token); s public.acx_stocks%ROWTYPE; m public.acx_market%ROWTYPE; sym text:=upper(p_data->>'symbol'); eid bigint; i int; q bigint; x bigint; y bigint; r record; oldindex numeric; p bigint; issuedv bigint; newname text; cashv bigint; aid uuid; n int; keys text[]; ratio numeric;
BEGIN
 PERFORM pg_advisory_xact_lock(691210,1); PERFORM public._acx_roll();
 IF p_action='read' THEN RETURN jsonb_build_object('market',(SELECT to_jsonb(mm) FROM public.acx_market mm WHERE mm.id=1),'stocks',(SELECT jsonb_agg(to_jsonb(ss) ORDER BY ss.symbol) FROM public.acx_stocks ss),'events',coalesce((SELECT jsonb_agg(to_jsonb(e) ORDER BY id DESC) FROM public.acx_events e),'[]'),'metrics',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY day DESC,metric) FROM (SELECT * FROM public.acx_metrics ORDER BY day DESC LIMIT 100) z),'[]'),'audit',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY id DESC) FROM (SELECT * FROM public.acx_audit ORDER BY id DESC LIMIT 50)z),'[]'),'trades',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY id DESC) FROM (SELECT t.*,b.label buyer_name,a.label seller_name FROM public.acx_trades t JOIN public.acx_actors b ON b.id=t.buyer JOIN public.acx_actors a ON a.id=t.seller ORDER BY t.id DESC LIMIT 100)z),'[]'),'orders',coalesce((SELECT jsonb_agg(to_jsonb(z) ORDER BY id DESC) FROM (SELECT o.*,a.label FROM public.acx_orders o JOIN public.acx_actors a ON a.id=o.actor ORDER BY o.id DESC LIMIT 100)z),'[]'),'ai',(SELECT jsonb_build_object('count',count(*),'active',count(*) FILTER(WHERE active),'cash',sum(cash)) FROM public.acx_actors WHERE kind='ai'),'maker_cash',(SELECT cash FROM public.acx_actors WHERE id=public._acx_maker()),'fees',(SELECT fees FROM public.acx_treasury WHERE id=1),'index',public._acx_index_value(),'feed',coalesce((SELECT jsonb_agg(to_jsonb(z)) FROM (SELECT * FROM public.acx_external_log ORDER BY observed_at DESC LIMIT 30)z),'[]')); END IF;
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
END $$;
-- RLS + RPC 권한만 허용. 내부 함수 및 시세 갱신은 브라우저 호출 금지.
DO $$ DECLARE r record; BEGIN
 FOR r IN SELECT tablename FROM pg_tables WHERE schemaname='public' AND tablename LIKE 'acx\_%' ESCAPE '\' AND tablename NOT IN ('acx_cash_fraction','acx_silver_migration') LOOP
 EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',r.tablename); EXECUTE format('REVOKE ALL ON TABLE public.%I FROM PUBLIC,anon,authenticated',r.tablename); END LOOP;
 FOR r IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND (p.proname LIKE '\_acx\_%' ESCAPE '\' OR p.proname LIKE 'acx\_%' ESCAPE '\') LOOP EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated',r.signature); END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION public.acx_view(text,text,int),public.acx_order(text,text,text,text,bigint,bigint,uuid),public.acx_cancel(text,bigint),public.acx_watch_set(text,text,boolean),public.acx_activity_ping(text,text),public.acx_admin(text,text,jsonb) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.acx_feed_service(text,numeric,timestamptz,text),public.acx_tick() TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
