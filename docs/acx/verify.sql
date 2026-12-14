-- 읽기 전용 설치 확인. 운영 데이터 수정 없음.
SELECT symbol,name,price,issued,div_pct,mult,vol FROM public.acx_stocks ORDER BY symbol;
SELECT public._acx_index_value() AS acpi, (SELECT count(*) FROM public.acx_actors WHERE kind='ai') AS ai_count;
SELECT s.symbol,s.issued,coalesce(sum(h.qty),0) AS held,s.issued-coalesce(sum(h.qty),0) AS share_difference FROM public.acx_stocks s LEFT JOIN public.acx_holdings h USING(symbol) GROUP BY s.symbol,s.issued ORDER BY s.symbol;
SELECT count(*) AS invalid_orders FROM public.acx_orders WHERE remaining<0 OR reserved<0 OR (state IN ('filled','cancelled') AND reserved<>0);
SELECT count(*) AS invalid_holdings FROM public.acx_holdings WHERE qty<locked OR locked<0;
SELECT id,cycle,open_min,close_min,tick_minutes,fee_ppm,last_tick,dividend_next FROM public.acx_market;
SELECT has_function_privilege('anon','public.acx_tick()','EXECUTE') AS anon_can_tick, has_function_privilege('anon','public.acx_feed_service(text,numeric,timestamptz,text)','EXECUTE') AS anon_can_feed;
-- 캔들 연속성(77): 새 봉 시가는 직전 봉 종가와 같아야 한다. 결과 0행이 정상.
WITH x AS (SELECT symbol,period,bucket,o,lag(c) OVER (PARTITION BY symbol,period ORDER BY bucket) AS prev_c FROM public.acx_candles)
SELECT period,count(*) AS broken_open FROM x WHERE prev_c IS NOT NULL AND o<>prev_c GROUP BY period ORDER BY period;
-- Expected: 8 initial stocks, 500 AI, all share differences 0, invalid count 0, both privileges false.
